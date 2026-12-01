//
// Created on 2025/12/2.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".

#ifndef FFMPEG_HARMONY_OS_CTX_FFMPEG_H
#define FFMPEG_HARMONY_OS_CTX_FFMPEG_H

#include "ffmpeg.h"

void ctx_init_ffmpeg(const char *name);
FFmpegUserdata *ctx_get_ffmpeg_userdata(void);
CommonUserdata *ctx_get_ffmpeg_common_userdata(void);
void ctx_destroy_ffmpeg_userdata(const char *name);

#endif //FFMPEG_HARMONY_OS_CTX_FFMPEG_H
