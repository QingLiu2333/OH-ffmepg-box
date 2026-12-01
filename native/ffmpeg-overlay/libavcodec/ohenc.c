/*
 * This file is part of FFmpeg.
 *
 * Copyright (c) 2025 Zhao Zhili <quinkblack@foxmail.com>
 *
 * FFmpeg is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 2.1 of the License, or (at your option) any later version.
 *
 * FFmpeg is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public
 * License along with FFmpeg; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA
 */

#include "config_components.h"

#include <math.h>
#include <stdbool.h>
#include <multimedia/player_framework/native_avcapability.h>
#include <multimedia/player_framework/native_avcodec_videoencoder.h>
#include <native_window/external_window.h>

#include "libavutil/fifo.h"
#include "libavutil/hwcontext_oh.h"
#include "libavutil/imgutils.h"
#include "libavutil/mem.h"
#include "libavutil/opt.h"
#include "libavutil/thread.h"

#include "avcodec.h"
#include "codec_internal.h"
#include "encode.h"
#include "hwconfig.h"
#include "ohcodec.h"

typedef struct OHCodecEncContext {
    AVClass *avclass;
    OH_AVCodec *enc;

    AVMutex input_mutex;
    AVCond input_cond;
    AVFifo *input_queue;

    AVMutex output_mutex;
    AVCond output_cond;
    AVFifo *output_queue;
    AVFifo *pts_queue;

    AVFrame *frame;
    uint8_t *extradata;
    int extradata_size;

    int encode_status;
    bool eof_sent;

    bool got_stream_info;
    bool has_input_desc;
    bool input_desc_queried;
    bool logged_input;
    int stride;
    int slice_height;
    int input_stride;
    int input_slice;

    OHNativeWindow *native_window;
    char *name;
    int allow_sw;
    int bitrate_mode;
    int cq;
    int surface_mode;
    bool logged_surface_pts;
} OHCodecEncContext;

static const enum AVPixelFormat ohcodec_pix_fmts[] = {
    AV_PIX_FMT_OHCODEC,
    AV_PIX_FMT_NV12,
    AV_PIX_FMT_YUV420P,
    AV_PIX_FMT_X2BGR10LE,
    AV_PIX_FMT_NONE
};


static int oh_encode_create(OHCodecEncContext *s, AVCodecContext *avctx)
{
    const char *name = s->name;

    if (!name) {
        const char *mime = ff_oh_mime(avctx->codec_id, avctx);
        if (!mime)
            return AVERROR_BUG;
        OH_AVCapability *cap = OH_AVCodec_GetCapabilityByCategory(mime, true, HARDWARE);
        if (!cap) {
            if (!s->allow_sw) {
                av_log(avctx, AV_LOG_ERROR, "Failed to get hardware codec %s\n", mime);
                return AVERROR_EXTERNAL;
            }
            av_log(avctx, AV_LOG_WARNING,
                   "Failed to get hardware codec %s, try software backend\n", mime);
            cap = OH_AVCodec_GetCapabilityByCategory(mime, true, SOFTWARE);
            if (!cap) {
                av_log(avctx, AV_LOG_ERROR, "Failed to get software codec %s\n", mime);
                return AVERROR_EXTERNAL;
            }
        }
        name = OH_AVCapability_GetName(cap);
        if (!name)
            return AVERROR_EXTERNAL;
    }

    s->enc = OH_VideoEncoder_CreateByName(name);
    if (!s->enc) {
        av_log(avctx, AV_LOG_ERROR, "Create encoder with name %s failed\n", name);
        return AVERROR_EXTERNAL;
    }
    av_log(avctx, AV_LOG_INFO, "OH encode using %s\n", name);

    return 0;
}

static int oh_encode_set_format(OHCodecEncContext *s, AVCodecContext *avctx)
{
    int ret;

    OH_AVFormat *format = OH_AVFormat_Create();
    if (!format)
        return AVERROR(ENOMEM);

    bool b = OH_AVFormat_SetIntValue(format, OH_MD_KEY_WIDTH, avctx->width);
    b = b && OH_AVFormat_SetIntValue(format, OH_MD_KEY_HEIGHT, avctx->height);
    if (!b) {
        av_log(avctx, AV_LOG_ERROR, "Set width/height (%dx%d) failed\n",
               avctx->width, avctx->height);
        ret = AVERROR_EXTERNAL;
        goto out;
    }
    if (avctx->framerate.num && avctx->framerate.den)
        OH_AVFormat_SetDoubleValue(format, OH_MD_KEY_FRAME_RATE,
                                   av_q2d(avctx->framerate));
    bool use_surface = s->surface_mode || avctx->pix_fmt == AV_PIX_FMT_OHCODEC;
    int pix = use_surface ? AV_PIXEL_FORMAT_SURFACE_FORMAT :
              ff_oh_pix_from_ff_pix(avctx->pix_fmt);
    if (!pix) {
        ret = AVERROR_BUG;
        goto out;
    }
    b = OH_AVFormat_SetIntValue(format, OH_MD_KEY_PIXEL_FORMAT, pix);
    if (!b) {
        av_log(avctx, AV_LOG_ERROR, "Set pixel format to %d failed\n", pix);
        ret = AVERROR_EXTERNAL;
        goto out;
    }

    bool main10 = avctx->pix_fmt == AV_PIX_FMT_X2BGR10LE ||
        (avctx->codec_id == AV_CODEC_ID_HEVC &&
         avctx->profile == AV_PROFILE_HEVC_MAIN_10);
    if (main10) {
        if (avctx->codec_id != AV_CODEC_ID_HEVC) {
            av_log(avctx, AV_LOG_ERROR, "10-bit hardware encoding is HEVC only\n");
            ret = AVERROR(EINVAL);
            goto out;
        }
        OH_AVFormat_SetIntValue(format, OH_MD_KEY_PROFILE, HEVC_PROFILE_MAIN_10);
        int pri = avctx->color_primaries > 0 ? avctx->color_primaries : 9;
        int trc = avctx->color_trc > 0 ? avctx->color_trc : 16;
        int spc = avctx->colorspace > 0 ? avctx->colorspace : 9;
        OH_AVFormat_SetIntValue(format, OH_MD_KEY_COLOR_PRIMARIES, pri);
        OH_AVFormat_SetIntValue(format, OH_MD_KEY_TRANSFER_CHARACTERISTICS, trc);
        OH_AVFormat_SetIntValue(format, OH_MD_KEY_MATRIX_COEFFICIENTS, spc);
        OH_AVFormat_SetIntValue(format, OH_MD_KEY_RANGE_FLAG,
                                avctx->color_range == AVCOL_RANGE_JPEG ? 1 : 0);
        av_log(avctx, AV_LOG_INFO,
               "HEVC main10 encode pix_fmt=%s pri=%d trc=%d spc=%d\n",
               av_get_pix_fmt_name(avctx->pix_fmt), pri, trc, spc);
    }

    if (s->cq >= 0) {
        const char *mime = ff_oh_mime(avctx->codec_id, avctx);
        OH_AVCapability *cap = mime
            ? OH_AVCodec_GetCapabilityByCategory(mime, true, HARDWARE) : NULL;
        int64_t max_rate = 100000000;
        if (cap) {
            OH_AVRange br = {0};
            if (OH_AVCapability_GetEncoderBitrateRange(cap, &br) == AV_ERR_OK &&
                br.maxVal > 0)
                max_rate = br.maxVal;
        }
        double fps = 30.0;
        if (avctx->framerate.num > 0 && avctx->framerate.den > 0)
            fps = av_q2d(avctx->framerate);
        double base_bpp = avctx->codec_id == AV_CODEC_ID_H264 ? 0.10 : 0.07;
        double factor = pow(2.0, (28.0 - s->cq) / 6.0);
        int64_t bitrate = (int64_t)(avctx->width * (int64_t)avctx->height * fps *
                                    base_bpp * factor);
        if (bitrate < 100000)
            bitrate = 100000;
        if (bitrate > max_rate)
            bitrate = max_rate;
        b = OH_AVFormat_SetIntValue(format,
                OH_MD_KEY_VIDEO_ENCODE_BITRATE_MODE, BITRATE_MODE_VBR);
        b = b && OH_AVFormat_SetLongValue(format, OH_MD_KEY_BITRATE, bitrate);
        av_log(avctx, AV_LOG_DEBUG, "hardware VBR bitrate=%lld max=%lld\n",
               (long long)bitrate, (long long)max_rate);
        if (!b) {
            av_log(avctx, AV_LOG_ERROR, "Set hardware quality mode failed\n");
            ret = AVERROR_EXTERNAL;
            goto out;
        }
    } else {
        if (s->bitrate_mode != -1) {
            b = OH_AVFormat_SetIntValue(format, OH_MD_KEY_VIDEO_ENCODE_BITRATE_MODE, s->bitrate_mode);
            if (!b) {
                av_log(avctx, AV_LOG_ERROR, "Set bitrate mode to %d failed\n",
                       s->bitrate_mode);
                ret = AVERROR_EXTERNAL;
                goto out;
            }
        }
        OH_AVFormat_SetLongValue(format, OH_MD_KEY_BITRATE, avctx->bit_rate);
    }

    if (avctx->gop_size > 0) {
        if (avctx->framerate.num > 0 && avctx->framerate.den > 0) {
            // In milliseconds
            int gop = av_rescale_q(avctx->gop_size,
                                   av_make_q(avctx->framerate.den,
                                             avctx->framerate.num),
                                   av_make_q(1, 1000));
            OH_AVFormat_SetIntValue(format, OH_MD_KEY_I_FRAME_INTERVAL, gop);
        } else {
            av_log(avctx, AV_LOG_WARNING, "Skip setting gop without framerate\n");
        }
    } else if (!avctx->gop_size) {
        // All frames are key frame
        OH_AVFormat_SetIntValue(format, OH_MD_KEY_I_FRAME_INTERVAL, 0);
    } else if (avctx->gop_size == -1) {
        // Infinite gop
        OH_AVFormat_SetIntValue(format, OH_MD_KEY_I_FRAME_INTERVAL, -1);
    }

    OH_AVErrCode err = OH_VideoEncoder_Configure(s->enc, format);
    if (err != AV_ERR_OK) {
        ret = ff_oh_err_to_ff_err(err);
        av_log(avctx, AV_LOG_ERROR, "Encoder configure failed, %d, %s\n",
               err, av_err2str(ret));
        goto out;
    }

    if (use_surface) {
        if (avctx->pix_fmt == AV_PIX_FMT_OHCODEC && avctx->hw_device_ctx) {
            av_log(avctx, AV_LOG_ERROR,
                   "ohcodec can only export native window via hw device, "
                   "doesn't support import hw device\n");
            ret = AVERROR(EINVAL);
            goto out;
        }

        err = OH_VideoEncoder_GetSurface(s->enc, &s->native_window);
        if (err != AV_ERR_OK) {
            ret = ff_oh_err_to_ff_err(err);
            av_log(avctx, AV_LOG_ERROR, "Get surface failed, %d, %s\n",
                   err, av_err2str(ret));
            goto out;
        }
        ff_oh_set_surface_window(s->native_window);
        av_log(avctx, AV_LOG_INFO, "OH encode surface window %p\n",
               s->native_window);

        if (avctx->pix_fmt == AV_PIX_FMT_OHCODEC) {
            ret = av_hwdevice_ctx_create(&avctx->hw_device_ctx,
                                         AV_HWDEVICE_TYPE_OHCODEC, NULL, NULL, 0);
            if (ret < 0)
                goto out;

            AVOHCodecDeviceContext *dev = ((AVHWDeviceContext *)avctx->hw_device_ctx->data)->hwctx;
            dev->native_window = s->native_window;
        }
    }

    return 0;
out:
    OH_AVFormat_Destroy(format);
    return ret;
}

static void oh_encode_on_err(OH_AVCodec *codec, int32_t err, void *userdata)
{
    AVCodecContext *avctx = userdata;
    OHCodecEncContext *s = avctx->priv_data;

    // Careful on the lock order.
    // Always lock input first.
    ff_mutex_lock(&s->input_mutex);
    ff_mutex_lock(&s->output_mutex);
    s->encode_status = ff_oh_err_to_ff_err(err);
    ff_mutex_unlock(&s->output_mutex);
    ff_mutex_unlock(&s->input_mutex);

    ff_cond_signal(&s->output_cond);
    ff_cond_signal(&s->input_cond);
}

static void oh_encode_on_stream_changed(OH_AVCodec *codec, OH_AVFormat *format,
                                        void *userdata)
{
    AVCodecContext *avctx = userdata;
    OHCodecEncContext *s = avctx->priv_data;

    if (!OH_AVFormat_GetIntValue(format, OH_MD_KEY_VIDEO_STRIDE, &s->stride))
        s->stride = avctx->width;
    if (!OH_AVFormat_GetIntValue(format, OH_MD_KEY_VIDEO_SLICE_HEIGHT, &s->slice_height))
        s->slice_height = avctx->height;

    s->got_stream_info = true;
}

static void oh_encode_on_need_input(OH_AVCodec *codec, uint32_t index,
                                    OH_AVBuffer *buffer, void *userdata)
{
    AVCodecContext *avctx = userdata;
    OHCodecEncContext *s = avctx->priv_data;
    OHBufferQueueItem item = {
        index, buffer,
    };

    ff_mutex_lock(&s->input_mutex);
    int ret = av_fifo_write(s->input_queue, &item, 1);
    if (ret >= 0)
        ff_cond_signal(&s->input_cond);
    ff_mutex_unlock(&s->input_mutex);

    if (ret < 0)
        oh_encode_on_err(codec, AV_ERR_NO_MEMORY, userdata);
}

static void oh_encode_on_output(OH_AVCodec *codec, uint32_t index,
                                OH_AVBuffer *buffer, void *userdata)
{
    AVCodecContext *avctx = userdata;
    OHCodecEncContext *s = avctx->priv_data;
    OHBufferQueueItem item = {
        index, buffer,
    };

    ff_mutex_lock(&s->output_mutex);
    int ret = av_fifo_write(s->output_queue, &item, 1);
    if (ret >= 0)
        ff_cond_signal(&s->output_cond);
    ff_mutex_unlock(&s->output_mutex);

    if (ret < 0)
        oh_encode_on_err(codec, AV_ERR_NO_MEMORY, userdata);
}

static int oh_encode_start(OHCodecEncContext *s, AVCodecContext *avctx)
{
    int ret;
    OH_AVErrCode err;
    OH_AVCodecCallback cb = {
        .onError = oh_encode_on_err,
        .onStreamChanged = oh_encode_on_stream_changed,
        .onNeedInputBuffer = oh_encode_on_need_input,
        .onNewOutputBuffer = oh_encode_on_output,
    };

    err = OH_VideoEncoder_RegisterCallback(s->enc, cb, avctx);
    if (err != AV_ERR_OK) {
        ret = ff_oh_err_to_ff_err(err);
        av_log(avctx, AV_LOG_ERROR, "Register callback failed, %d, %s\n",
               err, av_err2str(ret));
        return ret;
    }
    err = OH_VideoEncoder_Prepare(s->enc);
    if (err != AV_ERR_OK) {
        ret = ff_oh_err_to_ff_err(err);
        av_log(avctx, AV_LOG_ERROR, "Prepare failed, %d, %s\n",
               err, av_err2str(ret));
        return ret;
    }
    err = OH_VideoEncoder_Start(s->enc);
    if (err != AV_ERR_OK) {
        ret = ff_oh_err_to_ff_err(err);
        av_log(avctx, AV_LOG_ERROR, "Start failed, %d, %s\n",
               err, av_err2str(ret));
        return ret;
    }

    return 0;
}

static av_cold int oh_encode_init(AVCodecContext *avctx)
{
    OHCodecEncContext *s = avctx->priv_data;

    ff_oh_set_surface_window(NULL);

    // Initialize these fields first, so oh_decode_close can destroy them safely
    ff_mutex_init(&s->input_mutex, NULL);
    ff_cond_init(&s->input_cond, NULL);
    ff_mutex_init(&s->output_mutex, NULL);
    ff_cond_init(&s->output_cond, NULL);

    int ret = oh_encode_create(s, avctx);
    if (ret < 0)
        return ret;
    ret = oh_encode_set_format(s, avctx);
    if (ret < 0)
        return ret;

    size_t fifo_size = 16;
    s->input_queue = av_fifo_alloc2(fifo_size, sizeof(OHBufferQueueItem),
                                    AV_FIFO_FLAG_AUTO_GROW);
    s->output_queue = av_fifo_alloc2(fifo_size, sizeof(OHBufferQueueItem),
                                     AV_FIFO_FLAG_AUTO_GROW);
    s->pts_queue = av_fifo_alloc2(fifo_size, sizeof(int64_t),
                                  AV_FIFO_FLAG_AUTO_GROW);
    s->frame = av_frame_alloc();
    if (!s->input_queue || !s->output_queue || !s->pts_queue || !s->frame)
        return AVERROR(ENOMEM);

    ret = oh_encode_start(s, avctx);
    if (ret < 0)
        return ret;

    return 0;
}

static av_cold int oh_encode_close(AVCodecContext *avctx)
{
    OHCodecEncContext *s = avctx->priv_data;

    if (s->enc) {
        if (s->native_window) {
            if (s->surface_mode) {
                ff_oh_set_surface_window(NULL);
            } else {
                OH_NativeWindow_DestroyNativeWindow(s->native_window);
            }
            s->native_window = NULL;
        }
        OH_VideoEncoder_Stop(s->enc);
        OH_AVErrCode err = OH_VideoEncoder_Destroy(s->enc);
        if (err == AV_ERR_OK)
            av_log(avctx, AV_LOG_DEBUG, "Destroy encoder success\n");
        else
            av_log(avctx, AV_LOG_ERROR, "Destroy decoder failed, %d, %s\n",
                   err, av_err2str(ff_oh_err_to_ff_err(err)));
        s->enc = NULL;
    }

    av_freep(&s->extradata);
    av_frame_free(&s->frame);

    ff_mutex_destroy(&s->input_mutex);
    ff_cond_destroy(&s->input_cond);
    av_fifo_freep2(&s->input_queue);

    ff_mutex_destroy(&s->output_mutex);
    ff_cond_destroy(&s->output_cond);
    av_fifo_freep2(&s->output_queue);
    av_fifo_freep2(&s->pts_queue);

    return 0;
}

static int oh_encode_output_packet(AVCodecContext *avctx, AVPacket *pkt,
                                  OHBufferQueueItem *output)
{
    OHCodecEncContext *s = avctx->priv_data;
    uint8_t *p;
    OH_AVCodecBufferAttr attr;
    int ret;

    OH_AVErrCode err = OH_AVBuffer_GetBufferAttr(output->buffer, &attr);
    if (err != AV_ERR_OK) {
        ret = ff_oh_err_to_ff_err(err);
        goto out;
    }
    if (attr.flags & AVCODEC_BUFFER_FLAGS_EOS) {
        av_log(avctx, AV_LOG_DEBUG, "Buffer flag eos\n");
        ret = AVERROR_EOF;
        goto out;
    }

    p = OH_AVBuffer_GetAddr(output->buffer);
    if (!p) {
        av_log(avctx, AV_LOG_ERROR, "Failed to get output buffer addr\n");
        ret = AVERROR_EXTERNAL;
        goto out;
    }
    if (attr.flags & AVCODEC_BUFFER_FLAGS_CODEC_DATA) {
        av_freep(&s->extradata);
        s->extradata = av_malloc(attr.size + AV_INPUT_BUFFER_PADDING_SIZE);
        if (!s->extradata) {
            ret = AVERROR(ENOMEM);
            goto out;
        }
        memset(s->extradata + attr.size, 0, AV_INPUT_BUFFER_PADDING_SIZE);
        memcpy(s->extradata, p + attr.offset, attr.size);
        s->extradata_size = attr.size;
        ret = 0;
        goto out;
    }

    int64_t extradata_size = s->extradata_size;
    s->extradata_size = 0;

    if (extradata_size && (avctx->flags & AV_CODEC_FLAG_GLOBAL_HEADER)) {
        ret = av_packet_add_side_data(pkt, AV_PKT_DATA_NEW_EXTRADATA,
                                      s->extradata, extradata_size);
        if (ret < 0)
            goto out;
        s->extradata = NULL;
        extradata_size = 0;
    }

    ret = ff_get_encode_buffer(avctx, pkt, attr.size + extradata_size, 0);
    if (ret < 0)
        goto out;

    if (extradata_size)
        memcpy(pkt->data, s->extradata, extradata_size);

    memcpy(pkt->data + extradata_size, p + attr.offset, attr.size);
    if (s->native_window) {
        pkt->pts = av_rescale_q(attr.pts, AV_TIME_BASE_Q, avctx->time_base);
        pkt->dts = pkt->pts;
        if (!s->logged_surface_pts) {
            av_log(avctx, AV_LOG_INFO,
                   "OH encode surface packet attr_pts=%lld pts=%lld\n",
                   (long long)attr.pts, (long long)pkt->pts);
            s->logged_surface_pts = true;
        }
    } else {
        int64_t input_pts = AV_NOPTS_VALUE;
        if (s->pts_queue)
            av_fifo_read(s->pts_queue, &input_pts, 1);
        if (input_pts != AV_NOPTS_VALUE) {
            pkt->pts = input_pts;
            pkt->dts = pkt->pts;
        } else {
            pkt->pts = av_rescale_q(attr.pts, AV_TIME_BASE_Q, avctx->time_base);
            pkt->dts = pkt->pts;
        }
    }
    pkt->time_base = avctx->time_base;
    if (attr.flags & AVCODEC_BUFFER_FLAGS_SYNC_FRAME)
        pkt->flags |= AV_PKT_FLAG_KEY;
    ret = 0;
out:
    OH_VideoEncoder_FreeOutputBuffer(s->enc, output->index);
    return ret;
}

static int oh_encode_send_hw_frame(AVCodecContext *avctx)
{
    OHCodecEncContext *s = avctx->priv_data;

    if (s->eof_sent)
        return 0;

    if (s->frame->buf[0]) {
        int64_t frame_pts = s->frame->pts;
        if (av_fifo_write(s->pts_queue, &frame_pts, 1) < 0) {
            av_log(avctx, AV_LOG_ERROR, "Failed to queue hardware frame pts\n");
            return AVERROR(ENOMEM);
        }
        av_frame_unref(s->frame);
        return 0;
    }

    OH_AVErrCode err = OH_VideoEncoder_NotifyEndOfStream(s->enc);
    s->eof_sent = true;
    return ff_oh_err_to_ff_err(err);
}

static int oh_encode_infer_layout(AVCodecContext *avctx, int capacity,
                                  int width, int height, enum AVPixelFormat format,
                                  int *stride, int *slice_height, int *data_size)
{
    static const int aligns[] = {1, 2, 4, 8, 16, 32, 64, 128, 256};
    int bytes_num = 0, bytes_den = 0;

    if (format == AV_PIX_FMT_X2BGR10LE) {
        bytes_num = 4;
        bytes_den = 1;
    } else if (format == AV_PIX_FMT_NV12 || format == AV_PIX_FMT_NV21 ||
               format == AV_PIX_FMT_YUV420P) {
        bytes_num = 3;
        bytes_den = 2;
    } else {
        return AVERROR(EINVAL);
    }

    int best_stride = 0, best_slice = 0;
    int64_t best_diff = INT64_MAX, best_size = 0;
    for (size_t ai = 0; ai < FF_ARRAY_ELEMS(aligns); ai++) {
        int cand_stride = FFALIGN(width, aligns[ai]);
        for (size_t hi = 0; hi < FF_ARRAY_ELEMS(aligns); hi++) {
            int cand_slice = FFALIGN(height, aligns[hi]);
            int64_t need = (int64_t)cand_stride * cand_slice * bytes_num / bytes_den;
            if (need > capacity)
                continue;
            int64_t diff = capacity - need;
            if (diff < best_diff) {
                best_diff = diff;
                best_stride = cand_stride;
                best_slice = cand_slice;
                best_size = need;
            }
            if (diff == 0)
                break;
        }
        if (best_diff == 0)
            break;
    }

    if (!best_stride)
        return AVERROR(EAGAIN);

    av_log(avctx, AV_LOG_DEBUG,
           "input layout %dx%d stride=%d slice=%d size=%lld cap=%d\n",
           width, height, best_stride, best_slice,
           (long long)best_size, capacity);
    *stride = best_stride;
    *slice_height = best_slice;
    *data_size = (int)best_size;
    return 0;
}

static void oh_encode_query_input_desc(AVCodecContext *avctx)
{
    OHCodecEncContext *s = avctx->priv_data;
    int v = 0;

    if (s->input_desc_queried)
        return;
    s->input_desc_queried = true;

    OH_AVFormat *format = OH_VideoEncoder_GetInputDescription(s->enc);
    if (!format) {
        av_log(avctx, AV_LOG_WARNING, "GetInputDescription returned NULL\n");
        return;
    }
    if (OH_AVFormat_GetIntValue(format, OH_MD_KEY_VIDEO_STRIDE, &v) && v > 0) {
        s->input_stride = v;
        s->has_input_desc = true;
    }
    if (OH_AVFormat_GetIntValue(format, OH_MD_KEY_VIDEO_SLICE_HEIGHT, &v) && v > 0)
        s->input_slice = v;
    if (!s->input_slice)
        s->input_slice = avctx->height;
    OH_AVFormat_Destroy(format);

    av_log(avctx, AV_LOG_INFO,
           "OH encode input desc: coded=%dx%d stride=%d slice=%d ok=%d\n",
           avctx->width, avctx->height, s->input_stride, s->input_slice,
           s->has_input_desc);
}

static int oh_encode_send_sw_frame(AVCodecContext *avctx, OHBufferQueueItem *input)
{
    OHCodecEncContext *s = avctx->priv_data;
    AVFrame *frame = s->frame;
    OH_AVErrCode err;
    int ret;

    if (!s->got_stream_info) {
        // This shouldn't happen, add a warning message.
        av_log(avctx, AV_LOG_WARNING,
               "decoder didn't notify stream info, try get format explicitly\n");

        OH_AVFormat *format = OH_VideoEncoder_GetOutputDescription(s->enc);
        if (!format) {
            av_log(avctx, AV_LOG_ERROR, "GetOutputDescription failed\n");
            return AVERROR_EXTERNAL;
        }

        oh_encode_on_stream_changed(s->enc, format, avctx);
        OH_AVFormat_Destroy(format);
        if (!s->got_stream_info)
            return AVERROR_EXTERNAL;
    }

    if (!frame->buf[0] && !s->eof_sent) {
        OH_AVCodecBufferAttr attr = {
            .flags = AVCODEC_BUFFER_FLAGS_EOS,
        };
        err = OH_AVBuffer_SetBufferAttr(input->buffer, &attr);
        if (err != AV_ERR_OK)
            return ff_oh_err_to_ff_err(err);
        err = OH_VideoEncoder_PushInputBuffer(s->enc, input->index);
        if (err != AV_ERR_OK)
            return ff_oh_err_to_ff_err(err);
        s->eof_sent = true;
        return 0;
    }

    uint8_t *p = OH_AVBuffer_GetAddr(input->buffer);
    int32_t n = OH_AVBuffer_GetCapacity(input->buffer);
    if (!p || n <= 0) {
        av_log(avctx, AV_LOG_ERROR,
               "Failed to get buffer addr (%p) or capacity (%d)\n",
               p, n);
        return AVERROR_EXTERNAL;
    }

    oh_encode_query_input_desc(avctx);

    if (s->has_input_desc &&
        (s->input_stride < frame->width || s->input_slice < frame->height)) {
        av_log(avctx, AV_LOG_WARNING,
               "input desc too small: %dx%d for frame %dx%d, fallback\n",
               s->input_stride, s->input_slice, frame->width, frame->height);
        s->has_input_desc = false;
    }

    int dst_stride = s->has_input_desc ? s->input_stride : s->stride;
    int dst_slice = s->has_input_desc ? s->input_slice : s->slice_height;
    int dst_size = n;
    if (s->has_input_desc) {
        int bpp_num = frame->format == AV_PIX_FMT_X2BGR10LE ? 4 : 3;
        int bpp_den = frame->format == AV_PIX_FMT_X2BGR10LE ? 1 : 2;
        dst_size = dst_stride * dst_slice * bpp_num / bpp_den;
        if (dst_size > n) {
            av_log(avctx, AV_LOG_WARNING,
                   "input desc %dx%d needs %d > cap %d, infer instead\n",
                   dst_stride, dst_slice, dst_size, n);
            s->has_input_desc = false;
        }
    }
    if (!s->has_input_desc) {
        int iret = oh_encode_infer_layout(avctx, n, frame->width, frame->height,
                                          frame->format, &dst_stride, &dst_slice,
                                          &dst_size);
        if (iret < 0)
            av_log(avctx, AV_LOG_WARNING,
                   "layout infer failed, fallback stride=%d slice=%d cap=%d\n",
                   dst_stride, dst_slice, n);
    }

    if (!s->logged_input) {
        av_log(avctx, AV_LOG_INFO,
               "OH encode input #1: %dx%d fmt=%s frame_linesize=%d,%d,%d "
               "frame_height=%d stride=%d slice=%d size=%d cap=%d desc=%d\n",
               frame->width, frame->height,
               av_get_pix_fmt_name(frame->format),
               frame->linesize[0], frame->linesize[1], frame->linesize[2],
               frame->height, dst_stride, dst_slice, dst_size, n,
               s->has_input_desc);
        s->logged_input = true;
    }

    uint8_t *dst[4] = {0};
    int dst_linesizes[4] = {0};
    ret = av_image_fill_linesizes(dst_linesizes, frame->format, dst_stride);
    if (ret < 0)
        return ret;
    ret = av_image_fill_pointers(dst, frame->format, dst_slice, p,
                                 dst_linesizes);
    if (ret < 0)
        return ret;

    av_image_copy2(dst, dst_linesizes, frame->data, frame->linesize,
                   frame->format, frame->width, frame->height);
    OH_AVCodecBufferAttr attr = {
        .size = dst_size,
        .offset = 0,
        .pts = av_rescale_q(s->frame->pts, avctx->time_base,
                            AV_TIME_BASE_Q),
        .flags = (s->frame->flags & AV_FRAME_FLAG_KEY)
                 ? AVCODEC_BUFFER_FLAGS_SYNC_FRAME : 0,
    };

    err = OH_AVBuffer_SetBufferAttr(input->buffer, &attr);
    if (err != AV_ERR_OK) {
        ret = ff_oh_err_to_ff_err(err);
        return ret;
    }
    err = OH_VideoEncoder_PushInputBuffer(s->enc, input->index);
    if (err != AV_ERR_OK) {
        ret = ff_oh_err_to_ff_err(err);
        av_log(avctx, AV_LOG_ERROR, "Push input buffer failed, %d, %s\n",
               err, av_err2str(ret));
        return ret;
    }
    int64_t frame_pts = s->frame->pts;
    if (av_fifo_write(s->pts_queue, &frame_pts, 1) < 0) {
        av_log(avctx, AV_LOG_ERROR, "Failed to queue frame pts\n");
        return AVERROR(ENOMEM);
    }
    av_frame_unref(s->frame);

    return 0;
}

static int oh_encode_receive(AVCodecContext *avctx, AVPacket *pkt)
{
    OHCodecEncContext *s = avctx->priv_data;

    while (1) {
        OHBufferQueueItem buffer = {0};
        int ret;

        // Try get output
        ff_mutex_lock(&s->output_mutex);
        while (!s->encode_status) {
            if (av_fifo_read(s->output_queue, &buffer, 1) >= 0)
                break;
            // Only wait after send EOF
            if (s->eof_sent && !s->encode_status)
                ff_cond_wait(&s->output_cond, &s->output_mutex);
            else
                break;
        }

        ret = s->encode_status;
        ff_mutex_unlock(&s->output_mutex);

        // Got a packet
        if (buffer.buffer)
            return oh_encode_output_packet(avctx, pkt, &buffer);
        if (ret < 0)
            return ret;

        if (!s->frame->buf[0]) {
            /* fetch new frame or eof */
            ret = ff_encode_get_frame(avctx, s->frame);
            if (ret < 0 && ret != AVERROR_EOF)
                return ret;
        }

        if (s->native_window) {
            ret = oh_encode_send_hw_frame(avctx);
            if (ret < 0)
                return ret;
            continue;
        }

        // Wait input buffer
        ff_mutex_lock(&s->input_mutex);
        while (!s->encode_status) {
            if (av_fifo_read(s->input_queue, &buffer, 1) >= 0)
                break;
            ff_cond_wait(&s->input_cond, &s->input_mutex);
        }

        ret = s->encode_status;
        ff_mutex_unlock(&s->input_mutex);

        if (ret < 0)
            return ret;

        ret = oh_encode_send_sw_frame(avctx, &buffer);
        if (ret < 0)
            return ret;
    }

    return AVERROR(EAGAIN);
}

static void oh_encode_flush(AVCodecContext *avctx)
{
    OHCodecEncContext *s = avctx->priv_data;

    OH_VideoEncoder_Flush(s->enc);

    ff_mutex_lock(&s->input_mutex);
    ff_mutex_lock(&s->output_mutex);
    av_fifo_reset2(s->input_queue);
    av_fifo_reset2(s->output_queue);
    av_fifo_reset2(s->pts_queue);
    s->encode_status = 0;
    s->eof_sent = false;
    ff_mutex_unlock(&s->output_mutex);
    ff_mutex_unlock(&s->input_mutex);

    OH_VideoEncoder_Start(s->enc);
}

static const AVCodecHWConfigInternal *const oh_hw_configs[] = {
    &(const AVCodecHWConfigInternal) {
        .public = {
            .pix_fmt = AV_PIX_FMT_OHCODEC,
            .methods = AV_CODEC_HW_CONFIG_METHOD_AD_HOC,
        },
        .hwaccel = NULL,
    },
    NULL
};

static const FFCodecDefault ohcodec_defaults[] = {
    {"g", "-2"},
    {NULL},
};

#define OFFSET(x) offsetof(OHCodecEncContext, x)
#define VE AV_OPT_FLAG_VIDEO_PARAM | AV_OPT_FLAG_ENCODING_PARAM
static const AVOption ohcodec_venc_options[] = {
    {"codec_name", "Select codec by name",
        OFFSET(name), AV_OPT_TYPE_STRING, .flags = VE},
    {"allow_sw", "Allow software encoding",
        OFFSET(allow_sw), AV_OPT_TYPE_BOOL, {.i64 = 0}, 0, 1, VE},
    {"bitrate_mode", "Bitrate control method",
        OFFSET(bitrate_mode), AV_OPT_TYPE_INT, {.i64 = -1}, -1, INT_MAX, VE, .unit = "bitrate_mode"},
        {"cbr", "Constant bitrate mode",
            0, AV_OPT_TYPE_CONST, {.i64 = BITRATE_MODE_CBR}, 0, 0, VE, .unit = "bitrate_mode"},
        {"vbr", "Variable bitrate mode",
            0, AV_OPT_TYPE_CONST, {.i64 = BITRATE_MODE_VBR}, 0, 0, VE, .unit = "bitrate_mode"},
    {"cq", "Constant quality (0-51, lower is better)",
        OFFSET(cq), AV_OPT_TYPE_INT, {.i64 = -1}, -1, 51, VE},
    {"oh_surface_enc", "Encode from a shared OHNativeWindow surface",
        OFFSET(surface_mode), AV_OPT_TYPE_BOOL, {.i64 = 0}, 0, 1, VE},
    {NULL},
};

#define DECLARE_OHCODEC_CLASS(name)                 \
static const AVClass name ## _oh_enc_class = {      \
    .class_name = #name "_ohcodec",                 \
    .item_name  = av_default_item_name,             \
    .option     = ohcodec_venc_options,             \
    .version    = LIBAVUTIL_VERSION_INT,            \
};                                                  \

#define DECLARE_OHCODEC_ENCODER(short_name, long_name, codec_id)        \
DECLARE_OHCODEC_CLASS(short_name)                                       \
const FFCodec ff_ ## short_name ## _oh_encoder = {                      \
    .p.name           = #short_name "_ohcodec",                         \
    CODEC_LONG_NAME(long_name " OpenHarmony Codec"),                    \
    .p.type           = AVMEDIA_TYPE_VIDEO,                             \
    .p.id             = codec_id,                                       \
    .p.capabilities   = AV_CODEC_CAP_DR1 | AV_CODEC_CAP_DELAY |         \
                        AV_CODEC_CAP_HARDWARE |                         \
                        AV_CODEC_CAP_ENCODER_FLUSH,                     \
    .priv_data_size   = sizeof(OHCodecEncContext),                      \
    CODEC_PIXFMTS_ARRAY(ohcodec_pix_fmts),                              \
    .color_ranges     = AVCOL_RANGE_MPEG | AVCOL_RANGE_JPEG,            \
    .defaults         = ohcodec_defaults,                               \
    .init             = oh_encode_init,                                 \
    FF_CODEC_RECEIVE_PACKET_CB(oh_encode_receive),                      \
    .close            = oh_encode_close,                                \
    .flush            = oh_encode_flush,                                \
    .p.priv_class     = &short_name ## _oh_enc_class,                   \
    .caps_internal    = FF_CODEC_CAP_INIT_CLEANUP,                      \
    .p.wrapper_name   = "ohcodec",                                      \
    .hw_configs       = oh_hw_configs,                                  \
};                                                                      \

#if CONFIG_H264_OH_ENCODER
DECLARE_OHCODEC_ENCODER(h264, "H.264", AV_CODEC_ID_H264)
#endif  // CONFIG_H264_OH_ENCODER

#if CONFIG_HEVC_OH_ENCODER
DECLARE_OHCODEC_ENCODER(hevc, "H.265", AV_CODEC_ID_HEVC)
#endif  // CONFIG_HEVC_OH_ENCODER
