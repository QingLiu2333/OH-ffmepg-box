//
// Created on 2025/11/28.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".

#include "ctx_common.h"
#include "ctx_ffmpeg.h"
#include "ctx_ffprobe.h"
#include "fftools/ctx_fftools.h"
#include "fftools/ctx_utils.h"

CommonUserdata *ctx_get_common_userdata(void) {
    char name[16];
    size_t len = sizeof(name);
    if ( ctx_get_name(name, len) != 0 ) {
        return NULL;
    }
    
    if ( ctx_is_ffmpeg(name) ) {
        return ctx_get_ffmpeg_common_userdata();
    }
    else if ( ctx_is_ffprobe(name) ) {
        return ctx_get_ffprobe_common_context();
    }
    
    return NULL; 
}

void show_help_default(const char *opt, const char *arg) {
    char name[16];
    size_t len = sizeof(name);
    if ( ctx_get_name(name, len) != 0 ) {
        return;
    }
    
    if ( ctx_is_ffmpeg(name) ) {
        ffmpeg_show_help_default(opt, arg);
    }
    else if ( ctx_is_ffprobe(name) ) {
        ffprobe_show_help_default(opt, arg);
    }
}