//
// Created on 2025/12/2.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".


#include "ctx_ffmpeg.h"
#include "ctx_utils.h"
#include "ctx_fftools.h"

void ctx_init_ffmpeg(const char *name) {
    FFmpegUserdata *ctx = ctx_get_userdata(name);
    if ( ctx ) {
        return;
    }
    
    ctx = (FFmpegUserdata *)malloc(sizeof(FFmpegUserdata));
    ctx_set_userdata(name, ctx);
    ffmpeg_init_userdata(ctx);
}

FFmpegUserdata *ctx_get_ffmpeg_userdata(void) {
    char name[16];
    size_t len = sizeof(name);
    if ( ctx_get_name(name, len) != 0 ) {
        return NULL;
    }
    
    if ( !ctx_is_ffmpeg(name) ) {
        return NULL;
    }
    
    return (FFmpegUserdata *)ctx_get_userdata(name);   
}

CommonUserdata *ctx_get_ffmpeg_common_userdata(void) {
    FFmpegUserdata *ctx = ctx_get_ffmpeg_userdata();
    if ( !ctx ) {
        return NULL;
    }
    return &ctx->common;
}

void ctx_destroy_ffmpeg_userdata(const char *name) {
    FFmpegUserdata *ctx = (FFmpegUserdata *)ctx_get_userdata(name);
    if ( !ctx ) {
        return;
    }
    
    ctx_set_userdata(name, NULL);
    free(ctx);
}