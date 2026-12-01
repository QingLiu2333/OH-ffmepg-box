//
// Created on 2025/12/22.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".

#include "ctx_fftools.h"
#include "ctx_utils.h"
#include <stdio.h>
#include <string.h>

static const char *ctx_name_prefix_ffmpeg = "m";
static const char *ctx_name_prefix_ffprobe = "f";

int ctx_generate_ffmpeg_name(char *name, size_t len) {
    return ctx_generate_name(ctx_name_prefix_ffmpeg, name, len);
}

int ctx_generate_ffprobe_name(char *name, size_t len) {
    return ctx_generate_name(ctx_name_prefix_ffprobe, name, len);
}

/** true 返回 1; false 返回 0; */
int ctx_is_ffmpeg(const char *name) {
    return strncmp(name, ctx_name_prefix_ffmpeg, strlen(ctx_name_prefix_ffmpeg)) == 0 ? 1 : 0;
}

int ctx_is_ffprobe(const char *name) {
    return strncmp(name, ctx_name_prefix_ffprobe, strlen(ctx_name_prefix_ffprobe)) == 0 ? 1 : 0;
}