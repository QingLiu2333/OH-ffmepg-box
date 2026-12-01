//
// Created on 2025/12/2.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".

#ifndef FFMPEG_HARMONY_OS_CTX_FFPROBE_H
#define FFMPEG_HARMONY_OS_CTX_FFPROBE_H

#include "ffprobe.h"

void ctx_init_ffprobe(const char *name);
FFprobeUserdata *ctx_get_ffprobe_userdata(void);
CommonUserdata *ctx_get_ffprobe_common_context(void);
void ctx_destroy_ffprobe_userdata(const char *name);

#endif //FFMPEG_HARMONY_OS_CTX_FFPROBE_H
