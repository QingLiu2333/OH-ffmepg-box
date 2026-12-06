#include "audio_codec_napi.h"

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "MACDll.h"
#include "oac.h"

namespace {

constexpr uint32_t kOacMagic = 0x4643414F; // "OACF" little-endian
constexpr uint32_t kOacVersion = 1;
constexpr int kOacSampleRate = 48000;
constexpr int kOacFrameSize = 960;

#pragma pack(push, 1)
struct OacFileHeader {
    uint32_t magic;
    uint32_t version;
    uint32_t sampleRate;
    uint32_t channels;
    uint32_t bitrate;
    uint32_t preSkip;
    uint32_t packetCount;
    uint64_t totalSamples;
    uint32_t reserved;
};
#pragma pack(pop)

struct ApeWork {
    napi_env env = nullptr;
    napi_deferred deferred = nullptr;
    napi_async_work work = nullptr;
    std::string pcmPath;
    std::string outPath;
    std::string error;
    int sampleRate = 44100;
    int channels = 2;
    int bitsPerSample = 16;
    int compressionLevel = APE_COMPRESSION_LEVEL_HIGH;
    int64_t totalBytes = 0;
};

struct OacWork {
    napi_env env = nullptr;
    napi_deferred deferred = nullptr;
    napi_async_work work = nullptr;
    std::string pcmPath;
    std::string outPath;
    std::string error;
    int sampleRate = kOacSampleRate;
    int channels = 2;
    int bitrate = 128000;
};

struct OacProbeWork {
    napi_env env = nullptr;
    napi_deferred deferred = nullptr;
    napi_async_work work = nullptr;
    std::string path;
    std::string json;
    std::string error;
};

std::string GetStringArg(napi_env env, napi_value value)
{
    size_t size = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &size) != napi_ok || size == 0) {
        return std::string();
    }
    std::string result(size, '\0');
    size_t copied = 0;
    if (napi_get_value_string_utf8(env, value, &result[0], size + 1, &copied) != napi_ok) {
        return std::string();
    }
    result.resize(copied);
    return result;
}

napi_value CreateString(napi_env env, const char *value)
{
    napi_value result;
    napi_create_string_utf8(env, value, NAPI_AUTO_LENGTH, &result);
    return result;
}

bool GetIntArg(napi_env env, napi_value value, int32_t *out)
{
    return out != nullptr && napi_get_value_int32(env, value, out) == napi_ok;
}

bool GetInt64Arg(napi_env env, napi_value value, int64_t *out)
{
    return out != nullptr && napi_get_value_int64(env, value, out) == napi_ok;
}

void ResolveVoid(napi_env env, napi_deferred deferred)
{
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    napi_resolve_deferred(env, deferred, undefined);
}

void Reject(napi_env env, napi_deferred deferred, const std::string &message)
{
    napi_value msg;
    napi_create_string_utf8(env, message.c_str(), message.size(), &msg);
    napi_reject_deferred(env, deferred, msg);
}

void ExecuteApe(napi_env env, void *data)
{
    (void)env;
    ApeWork *work = static_cast<ApeWork *>(data);
    try {
        if (work->channels <= 0 || work->sampleRate <= 0 ||
            (work->bitsPerSample != 8 && work->bitsPerSample != 16 && work->bitsPerSample != 24)) {
            work->error = "APE 参数无效";
            return;
        }
        const int blockAlign = work->channels * work->bitsPerSample / 8;
        if (blockAlign <= 0) {
            work->error = "APE blockAlign 无效";
            return;
        }

        int createError = 0;
        APE_COMPRESS_HANDLE handle = c_APECompress_Create(&createError);
        if (handle == nullptr) {
            work->error = "无法创建 APE 编码器: " + std::to_string(createError);
            return;
        }

        APE::WAVEFORMATEX format;
        format.wFormatTag = 1;
        format.nChannels = static_cast<uint16_t>(work->channels);
        format.nSamplesPerSec = static_cast<uint32_t>(work->sampleRate);
        format.wBitsPerSample = static_cast<uint16_t>(work->bitsPerSample);
        format.nBlockAlign = static_cast<uint16_t>(blockAlign);
        format.nAvgBytesPerSec = static_cast<uint32_t>(work->sampleRate * blockAlign);
        format.cbSize = 0;

        const APE::int64 maxBytes = work->totalBytes > 0
            ? static_cast<APE::int64>(work->totalBytes) : APE_MAX_AUDIO_BYTES_UNKNOWN;
        c_APECompress_SetNumberOfThreads(handle, 4);
        const int result = c_APECompress_Start(handle, work->outPath.c_str(), &format, maxBytes,
            work->compressionLevel, nullptr, APE_CREATE_WAV_HEADER_ON_DECOMPRESSION);
        if (result != 0) {
            work->error = "APE 编码器启动失败: " + std::to_string(result);
            c_APECompress_Destroy(handle);
            return;
        }

        FILE *input = fopen(work->pcmPath.c_str(), "rb");
        if (input == nullptr) {
            work->error = "无法打开 PCM 输入文件";
            c_APECompress_Destroy(handle);
            return;
        }

        const size_t chunkSize = (4u * 1024u * 1024u) / static_cast<size_t>(blockAlign) *
            static_cast<size_t>(blockAlign);
        std::vector<unsigned char> buffer(chunkSize);
        int encodeError = 0;
        while (true) {
            const size_t read = fread(buffer.data(), 1, buffer.size(), input);
            if (read == 0) {
                break;
            }
            if (read % static_cast<size_t>(blockAlign) != 0) {
                encodeError = -1;
                work->error = "PCM 数据未按块对齐";
                break;
            }
            const int added = c_APECompress_AddData(handle, buffer.data(), static_cast<int>(read));
            if (added != 0) {
                encodeError = added;
                work->error = "APE 写入音频数据失败: " + std::to_string(added);
                break;
            }
        }
        fclose(input);

        if (encodeError == 0) {
            const int finish = c_APECompress_Finish(handle, nullptr, 0, 0);
            if (finish != 0) {
                work->error = "APE 编码收尾失败: " + std::to_string(finish);
            }
        }
        c_APECompress_Destroy(handle);
    } catch (...) {
        work->error = "APE 编码发生未知异常";
    }
}

void CompleteApe(napi_env env, napi_status status, void *data)
{
    ApeWork *work = static_cast<ApeWork *>(data);
    if (status != napi_ok || !work->error.empty()) {
        Reject(env, work->deferred, work->error.empty() ? "APE 编码失败" : work->error);
    } else {
        ResolveVoid(env, work->deferred);
    }
    if (work->work != nullptr) {
        napi_delete_async_work(env, work->work);
    }
    delete work;
}

void ExecuteOac(napi_env env, void *data)
{
    (void)env;
    OacWork *work = static_cast<OacWork *>(data);
    try {
        if (work->channels < 1 || work->channels > 2 || work->bitrate <= 0) {
            work->error = "OAC 参数无效";
            return;
        }

        int createError = OAC_OK;
        OacEncoder *encoder = oac_encoder_create(kOacSampleRate, work->channels,
            OAC_FORMAT_STANDARD, OAC_APPLICATION_AUDIO, &createError);
        if (encoder == nullptr || createError != OAC_OK) {
            work->error = "无法创建 OAC 编码器: " + std::to_string(createError);
            return;
        }
        oac_encoder_ctl(encoder, OAC_SET_BITRATE(work->bitrate));
        oac_encoder_ctl(encoder, OAC_SET_COMPLEXITY(10));
        oac_encoder_ctl(encoder, OAC_SET_VBR(1));
        oac_encoder_ctl(encoder, OAC_SET_SIGNAL(OAC_SIGNAL_MUSIC));
        int preSkip = 0;
        oac_encoder_ctl(encoder, OAC_GET_LOOKAHEAD(&preSkip));

        FILE *input = fopen(work->pcmPath.c_str(), "rb");
        if (input == nullptr) {
            oac_encoder_destroy(encoder);
            work->error = "无法打开 PCM 输入文件";
            return;
        }
        FILE *output = fopen(work->outPath.c_str(), "wb");
        if (output == nullptr) {
            fclose(input);
            oac_encoder_destroy(encoder);
            work->error = "无法创建 OAC 输出文件";
            return;
        }

        OacFileHeader header;
        memset(&header, 0, sizeof(header));
        header.magic = kOacMagic;
        header.version = kOacVersion;
        header.sampleRate = kOacSampleRate;
        header.channels = static_cast<uint32_t>(work->channels);
        header.bitrate = static_cast<uint32_t>(work->bitrate);
        header.preSkip = static_cast<uint32_t>(preSkip);
        fwrite(&header, 1, sizeof(header), output);

        const int frameBytes = kOacFrameSize * work->channels * static_cast<int>(sizeof(oac_int16));
        std::vector<oac_int16> pcm(static_cast<size_t>(kOacFrameSize) * work->channels);
        std::vector<unsigned char> packet(4000);
        uint32_t packetCount = 0;
        uint64_t totalSamples = 0;
        int failCode = OAC_OK;

        while (true) {
            const size_t read = fread(pcm.data(), 1, static_cast<size_t>(frameBytes), input);
            if (read == 0) {
                break;
            }
            if (read < static_cast<size_t>(frameBytes)) {
                memset(reinterpret_cast<unsigned char *>(pcm.data()) + read, 0,
                    static_cast<size_t>(frameBytes) - read);
            }
            const oac_int32 length = oac_encode(encoder, pcm.data(), kOacFrameSize,
                packet.data(), static_cast<oac_int32>(packet.size()));
            if (length < 0) {
                failCode = length;
                work->error = "OAC 编码失败: " + std::to_string(length);
                break;
            }
            uint32_t finalRange = 0;
            oac_encoder_ctl(encoder, OAC_GET_FINAL_RANGE(&finalRange));
            fwrite(&length, sizeof(uint32_t), 1, output);
            fwrite(&finalRange, sizeof(uint32_t), 1, output);
            fwrite(packet.data(), 1, static_cast<size_t>(length), output);
            packetCount++;
            totalSamples += static_cast<uint64_t>(kOacFrameSize);
        }
        fclose(input);

        if (failCode == OAC_OK) {
            header.packetCount = packetCount;
            header.totalSamples = totalSamples;
            fseek(output, 0, SEEK_SET);
            fwrite(&header, 1, sizeof(header), output);
        }
        fclose(output);
        oac_encoder_destroy(encoder);
        if (packetCount == 0 && work->error.empty()) {
            work->error = "OAC 没有编码出任何音频帧";
        }
    } catch (...) {
        work->error = "OAC 编码发生未知异常";
    }
}

void CompleteOac(napi_env env, napi_status status, void *data)
{
    OacWork *work = static_cast<OacWork *>(data);
    if (status != napi_ok || !work->error.empty()) {
        Reject(env, work->deferred, work->error.empty() ? "OAC 编码失败" : work->error);
    } else {
        ResolveVoid(env, work->deferred);
    }
    if (work->work != nullptr) {
        napi_delete_async_work(env, work->work);
    }
    delete work;
}

void ExecuteOacProbe(napi_env env, void *data)
{
    (void)env;
    OacProbeWork *work = static_cast<OacProbeWork *>(data);
    try {
        FILE *input = fopen(work->path.c_str(), "rb");
        if (input == nullptr) {
            work->error = "无法打开 OAC 文件";
            return;
        }
        OacFileHeader header;
        if (fread(&header, 1, sizeof(header), input) != sizeof(header) ||
            header.magic != kOacMagic || header.version != kOacVersion ||
            header.channels < 1 || header.channels > 2) {
            fclose(input);
            work->error = "OAC 文件头无效";
            return;
        }
        int createError = OAC_OK;
        OacDecoder *decoder = oac_decoder_create(static_cast<int>(header.sampleRate),
            static_cast<int>(header.channels), OAC_FORMAT_STANDARD, &createError);
        if (decoder == nullptr || createError != OAC_OK) {
            fclose(input);
            work->error = "无法创建 OAC 解码器: " + std::to_string(createError);
            return;
        }
        std::vector<oac_int16> pcm(static_cast<size_t>(5760) * header.channels);
        uint64_t decodedSamples = 0;
        uint32_t packets = 0;
        while (true) {
            uint32_t length = 0;
            uint32_t range = 0;
            if (fread(&length, sizeof(length), 1, input) != 1) {
                break;
            }
            if (fread(&range, sizeof(range), 1, input) != 1 || length == 0 || length > (1u << 20)) {
                work->error = "OAC 文件包长度无效";
                break;
            }
            std::vector<unsigned char> packet(length);
            if (fread(packet.data(), 1, length, input) != length) {
                work->error = "OAC 文件包数据不完整";
                break;
            }
            const int samples = oac_decode(decoder, packet.data(), static_cast<oac_int32>(length),
                pcm.data(), 5760, 0);
            if (samples < 0) {
                work->error = "OAC 解码失败: " + std::to_string(samples);
                break;
            }
            decodedSamples += static_cast<uint64_t>(samples);
            packets++;
        }
        fclose(input);
        oac_decoder_destroy(decoder);
        if (work->error.empty()) {
            char json[256];
            const uint64_t durationMs = header.sampleRate > 0
                ? decodedSamples * 1000 / header.sampleRate : 0;
            snprintf(json, sizeof(json),
                "{\"valid\":true,\"sampleRate\":%u,\"channels\":%u,\"bitrate\":%u,"
                "\"preSkip\":%u,\"packets\":%u,\"samples\":%llu,\"durationMs\":%llu}",
                header.sampleRate, header.channels, header.bitrate, header.preSkip,
                packets, static_cast<unsigned long long>(decodedSamples),
                static_cast<unsigned long long>(durationMs));
            work->json = json;
        }
    } catch (...) {
        work->error = "OAC 检测发生未知异常";
    }
}

void CompleteOacProbe(napi_env env, napi_status status, void *data)
{
    OacProbeWork *work = static_cast<OacProbeWork *>(data);
    if (status != napi_ok || !work->error.empty()) {
        Reject(env, work->deferred, work->error.empty() ? "OAC 检测失败" : work->error);
    } else {
        napi_value result;
        napi_create_string_utf8(env, work->json.c_str(), work->json.size(), &result);
        napi_resolve_deferred(env, work->deferred, result);
    }
    if (work->work != nullptr) {
        napi_delete_async_work(env, work->work);
    }
    delete work;
}

napi_value EncodeApe(napi_env env, napi_callback_info info)
{
    size_t argc = 7;
    napi_value args[7] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 7) {
        napi_throw_type_error(env, nullptr, "encodeApe 参数不足");
        return nullptr;
    }
    ApeWork *work = new ApeWork();
    work->env = env;
    work->pcmPath = GetStringArg(env, args[0]);
    work->outPath = GetStringArg(env, args[1]);
    int32_t sampleRate = 0;
    int32_t channels = 0;
    int32_t bits = 0;
    int32_t level = 0;
    if (!GetIntArg(env, args[2], &sampleRate) || !GetIntArg(env, args[3], &channels) ||
        !GetIntArg(env, args[4], &bits) || !GetIntArg(env, args[5], &level) ||
        !GetInt64Arg(env, args[6], &work->totalBytes) ||
        work->pcmPath.empty() || work->outPath.empty()) {
        delete work;
        napi_throw_type_error(env, nullptr, "encodeApe 参数类型错误");
        return nullptr;
    }
    work->sampleRate = sampleRate;
    work->channels = channels;
    work->bitsPerSample = bits;
    work->compressionLevel = level;
    napi_value promise;
    napi_create_promise(env, &work->deferred, &promise);
    napi_create_async_work(env, nullptr, CreateString(env, "apeEncode"),
        ExecuteApe, CompleteApe, work, &work->work);
    napi_queue_async_work(env, work->work);
    return promise;
}

napi_value EncodeOac(napi_env env, napi_callback_info info)
{
    size_t argc = 5;
    napi_value args[5] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 5) {
        napi_throw_type_error(env, nullptr, "encodeOac 参数不足");
        return nullptr;
    }
    OacWork *work = new OacWork();
    work->env = env;
    work->pcmPath = GetStringArg(env, args[0]);
    work->outPath = GetStringArg(env, args[1]);
    int32_t channels = 0;
    int32_t bitrate = 0;
    if (!GetIntArg(env, args[2], &channels) || !GetIntArg(env, args[3], &bitrate) ||
        work->pcmPath.empty() || work->outPath.empty()) {
        delete work;
        napi_throw_type_error(env, nullptr, "encodeOac 参数类型错误");
        return nullptr;
    }
    work->channels = channels;
    work->bitrate = bitrate;
    (void)args[4];
    napi_value promise;
    napi_create_promise(env, &work->deferred, &promise);
    napi_create_async_work(env, nullptr, CreateString(env, "oacEncode"),
        ExecuteOac, CompleteOac, work, &work->work);
    napi_queue_async_work(env, work->work);
    return promise;
}

napi_value ProbeOac(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "probeOac 参数不足");
        return nullptr;
    }
    OacProbeWork *work = new OacProbeWork();
    work->env = env;
    work->path = GetStringArg(env, args[0]);
    if (work->path.empty()) {
        delete work;
        napi_throw_type_error(env, nullptr, "probeOac 路径无效");
        return nullptr;
    }
    napi_value promise;
    napi_create_promise(env, &work->deferred, &promise);
    napi_create_async_work(env, nullptr, CreateString(env, "oacProbe"),
        ExecuteOacProbe, CompleteOacProbe, work, &work->work);
    napi_queue_async_work(env, work->work);
    return promise;
}

} // namespace

void RegisterAudioCodecFunctions(napi_env env, napi_value exports)
{
    napi_property_descriptor desc[] = {
        {"encodeApe", nullptr, EncodeApe, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"encodeOac", nullptr, EncodeOac, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"probeOac", nullptr, ProbeOac, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
}
