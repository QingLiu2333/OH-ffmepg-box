#include "fftools/ctx_utils.h"
#include <cstdarg>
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
// Created on 2024/11/12.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".

#include "output_callback.h"
#include "ff_ctx.hpp"

EXTERN_C_START
void
invoke_output_callback(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vinvoke_output_callback(fmt, ap);
    va_end(ap);
}

void 
vinvoke_output_callback(const char *fmt, va_list ap) {
    char name[16];
    size_t len = sizeof(name);
    if ( ctx_get_name(name, len) != 0 ) {
        return;
    }
    
    va_list ap_copy;
    va_copy(ap_copy, ap);
    char stack_buf[512];
    int msg_len = vsnprintf(stack_buf, sizeof(stack_buf), fmt, ap_copy);
    va_end(ap_copy);
    
    if (msg_len < 0) {
        return;
    }
    
    if (msg_len < sizeof(stack_buf)) {
        ff_invoke_output_callback(name, stack_buf);
        return;
    }
    
    char *msg = (char *)malloc(msg_len + 1);
    if (!msg) {
        return;
    }
    
    va_copy(ap_copy, ap);
    int written = vsnprintf(msg, msg_len + 1, fmt, ap_copy);
    va_end(ap_copy);
    
    if (written >= 0) {
        ff_invoke_output_callback(name, msg);
    }
    
    free(msg);
}

EXTERN_C_END
