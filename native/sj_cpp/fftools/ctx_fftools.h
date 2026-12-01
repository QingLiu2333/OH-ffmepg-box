//
// Created on 2025/12/22.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".

#ifndef FFMPEG_HARMONY_OS_CTX_FFTOOLS_H
#define FFMPEG_HARMONY_OS_CTX_FFTOOLS_H

#include <stddef.h>

int ctx_generate_ffmpeg_name(char *name, size_t len);
int ctx_generate_ffprobe_name(char *name, size_t len);

/** true 返回 1; false 返回 0; */
int ctx_is_ffmpeg(const char *name);
int ctx_is_ffprobe(const char *name);

#endif //FFMPEG_HARMONY_OS_CTX_FFTOOLS_H
