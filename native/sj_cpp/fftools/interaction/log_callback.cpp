#include "fftools/ctx_utils.h"
#include <cstddef>
#ifdef ENABLE_GPL
/**
    This file is part of @sj/ffmpeg.
    
    @sj/ffmpeg is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.
    
    @sj/ffmpeg is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
    GNU General Public License for more details.
    
    You should have received a copy of the GNU General Public License
    along with @sj/ffmpeg. If not, see <http://www.gnu.org/licenses/>.
 */
#else
/**
    This file is part of @sj/ffmpeg-audio.
    
    @sj/ffmpeg-audio is free software: you can redistribute it and/or modify
    it under the terms of the GNU Lesser General Public License as published by
    the Free Software Foundation, either version 2.1 of the License, or
    (at your option) any later version.
    
    @sj/ffmpeg-audio is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
    GNU Lesser General Public License for more details.
    
    You should have received a copy of the GNU Lesser General Public License
    along with @sj/ffmpeg-audio. If not, see <http://www.gnu.org/licenses/>.
 */
#endif
//
// Created on 2024/11/7.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".

#include "log_callback.h"
#include "ff_ctx.hpp"

EXTERN_C_START
#include <stdlib.h>

//_Thread_local char *msg_buf = NULL;
//
//void
//invoke_log_callback(int level, const char *msg) {
//    char name[16];
//    if ( ctx_get_name(name, sizeof(name)) != 0 ) {
//        return;
//    }
//    
//    size_t len = strlen(msg);
//    if ( len == 0 ) {
//        return;
//    }
//    
//    char last_c = msg[len - 1];
//    int ends_with_newline = last_c == '\n' || last_c == '\r';
//    if ( msg_buf != nullptr ) {
//        size_t old_len = strlen(msg_buf);
//        char *new_buf = (char *)malloc(old_len + len + 1);
//        memcpy(new_buf, msg_buf, old_len);
//        memcpy(new_buf + old_len, msg, len + 1);
//        free(msg_buf);
//        msg_buf = new_buf;
//    }
//    else if ( ends_with_newline == 0 ) {
//        msg_buf = strdup(msg);
//    }
//    
//    if ( ends_with_newline ) {
//        const char *out = msg_buf ?: msg;
//        ff_invoke_log_callback(name, level, out);
//        if ( msg_buf ) {
//            free(msg_buf);
//            msg_buf = NULL;
//        }
//    }
//}
//
//_Thread_local char msg_buf[1024];
//
//static inline int min(int a, int b) {
//    return a < b ? a : b;
//}
//
//void
//invoke_log_callback(int level, const char *msg, int print_prefix) {
//    char name[16];
//    if ( ctx_get_name(name, sizeof(name)) != 0 ) {
//        return;
//    }
//    
//    size_t msg_len = strlen(msg);
//    if ( msg_len == 0 ) {
//        return;
//    }
//    
//    // 将 msg 追加到 msg_buf 中
//    // 限制长度不能超过 msg_buf 的容量
//    if ( print_prefix == 0 || msg_buf[0] != '\0' ) {
//        size_t buf_len = strlen(msg_buf);
//        size_t appended_len = min(buf_len + msg_len, 1024 - 1) - buf_len;
//        if ( appended_len > 0 ) {
//            memcpy(msg_buf + buf_len, msg, appended_len);
//            msg_buf[buf_len + appended_len] = '\0';
//        }
//    }
//    
//    if ( print_prefix == 1 ) {
//        const char *out = msg_buf[0] != '\0' ? msg_buf : msg;
//        ff_invoke_log_callback(name, level, out);
//        if ( msg_buf[0] != '\0' ) {
//            msg_buf[0] = '\0';
//        }
//    }
//}

void
invoke_log_callback(int level, const char *msg, int print_prefix) {
    char name[16];
    if ( ctx_get_name(name, sizeof(name)) != 0 ) {
        return;
    }

    ff_invoke_log_callback(name, level, msg, print_prefix);
}
EXTERN_C_END
