//
// Created on 2025/12/2.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".


#include "ctx_ffprobe.h"
#include "ctx_utils.h"
#include "ctx_fftools.h"

void ctx_init_ffprobe(const char *name) {
    FFprobeUserdata *ctx = ctx_get_userdata(name);
    if ( ctx ) {
        return;
    }
    
    ctx = (FFprobeUserdata *)malloc(sizeof(FFprobeUserdata));
    ctx_set_userdata(name, ctx);
    ffprobe_init_userdata(ctx);
}

FFprobeUserdata *ctx_get_ffprobe_userdata(void) {
    char name[16];
    size_t len = sizeof(name);
    if ( ctx_get_name(name, len) != 0 ) {
        return NULL;
    }
    
    if ( !ctx_is_ffprobe(name) ) {
        return NULL;
    }
    
    return (FFprobeUserdata *)ctx_get_userdata(name);   
}

CommonUserdata *ctx_get_ffprobe_common_context(void) {
    FFprobeUserdata *ctx = ctx_get_ffprobe_userdata();
    if ( ctx ) {
        return &ctx->common;
    }
    return NULL;
}

void ctx_destroy_ffprobe_userdata(const char *name) {
    FFprobeUserdata *ctx = (FFprobeUserdata *)ctx_get_userdata(name);
    if ( !ctx ) {
        return;
    }
    
    ctx_set_userdata(name, NULL);
    free(ctx);
}