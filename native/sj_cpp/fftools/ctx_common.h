//
// Created on 2025/11/28.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".

#ifndef FFMPEG_HARMONY_OS_CTX_COMMON_H
#define FFMPEG_HARMONY_OS_CTX_COMMON_H

#include "fftools/cmdutils.h"

extern CommonUserdata *ctx_get_common_userdata(void);

#endif //FFMPEG_HARMONY_OS_CTX_COMMON_H
