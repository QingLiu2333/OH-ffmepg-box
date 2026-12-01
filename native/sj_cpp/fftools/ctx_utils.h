//
// Created on 2025/12/22.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".

#ifndef FFMPEG_HARMONY_OS_CTX_UTILS_H
#define FFMPEG_HARMONY_OS_CTX_UTILS_H

#include "interaction/common.h"

EXTERN_C_START
#include <stddef.h>

/** name[16] */
int ctx_set_name(const char *name);

/** name[16] */
int ctx_get_name(char *name, size_t len);

/** 生成一个上下文的名字; name[16]; */
int ctx_generate_name(const char *prefix, char *name, size_t len);

/** 为指定的上下文设置关联数据 */
void ctx_set_userdata(const char *name, void *userdata);

/** 获取关联数据 */
void *ctx_get_userdata(const char *name);

EXTERN_C_END

#endif //FFMPEG_HARMONY_OS_CTX_UTILS_H
