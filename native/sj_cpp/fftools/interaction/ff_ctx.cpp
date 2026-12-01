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
 * */
//
// Created on 2025/2/15.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".

#include "ff_ctx.hpp"
#include <mutex>
#include <unordered_map>


namespace FFAV {

class CallbackManager {
public:
    void *getRefs(std::string key) {
        std::lock_guard<std::mutex> _lock(_mtx);
        auto it = _map.find(key);
        if (it != _map.end()) {
            return it->second;
        }
        return nullptr;
    }
    
    void setRefs(std::string key, void *refs) {
        std::lock_guard<std::mutex> _lock(_mtx);
        // set
        if ( refs ) {
            _map[key] = refs;
            return;
        }
        
        // remove
        auto it = _map.find(key);
        if (it != _map.end()) {
            _map.erase(it);
        }
    }
    
private:
    std::mutex _mtx;
    std::unordered_map<std::string, void *> _map;
};

CallbackManager g_callback_mgr;
}


EXTERN_C_START
#include <unistd.h>  // for sleep (UNIX systems)

typedef struct {
    atomic_int pendingCallbacks;
    napi_threadsafe_function log_callback_ref;
    napi_threadsafe_function progress_callback_ref;
    napi_threadsafe_function output_callback_ref;
} CallbackRefs;

void 
ff_set_callback_refs(
    const char *name,
    napi_threadsafe_function log_callback_ref,
    napi_threadsafe_function progress_callback_ref,
    napi_threadsafe_function output_callback_ref
) {
    CallbackRefs *refs = (CallbackRefs *)malloc(sizeof(CallbackRefs));
    atomic_store(&refs->pendingCallbacks, 0);
    refs->log_callback_ref = log_callback_ref;
    refs->progress_callback_ref = progress_callback_ref;
    refs->output_callback_ref = output_callback_ref;
    FFAV::g_callback_mgr.setRefs(name, refs);
}

void 
ff_invoke_log_callback(const char *name, int level, const char *message, int print_prefix) {
    CallbackRefs *refs = (CallbackRefs *)FFAV::g_callback_mgr.getRefs(name);
    if ( !refs ) {
        return;
    }
    
    if ( refs->log_callback_ref ) {
        atomic_fetch_add(&refs->pendingCallbacks, 1);
        napi_call_threadsafe_function(refs->log_callback_ref, new FFCallbackUserdata { name, &refs->pendingCallbacks, message, print_prefix, 0 }, napi_tsfn_blocking);
    }
}

void 
ff_invoke_log_callback_exit(const char *name) {
    CallbackRefs *refs = (CallbackRefs *)FFAV::g_callback_mgr.getRefs(name);
    if ( !refs ) {
        return;
    }
    
    if ( refs->log_callback_ref ) {
        atomic_fetch_add(&refs->pendingCallbacks, 1);
        napi_call_threadsafe_function(refs->log_callback_ref, new FFCallbackUserdata { name, &refs->pendingCallbacks, "", 1, 1 }, napi_tsfn_blocking);
    }
}

void 
ff_invoke_progress_callback(const char *name, const char *message) {
    CallbackRefs *refs = (CallbackRefs *)FFAV::g_callback_mgr.getRefs(name);
    if ( !refs ) {
        return;
    }
    
    if ( refs->progress_callback_ref ) {
        atomic_fetch_add(&refs->pendingCallbacks, 1);
        napi_call_threadsafe_function(refs->progress_callback_ref, new FFCallbackUserdata { name, &refs->pendingCallbacks, message, 0, 0 }, napi_tsfn_blocking);
    }
}

void 
ff_invoke_output_callback(const char *name, const char *message) {
    CallbackRefs *refs = (CallbackRefs *)FFAV::g_callback_mgr.getRefs(name);
    if ( !refs ) {
        return;
    }
    
    if ( refs->output_callback_ref ) {
        atomic_fetch_add(&refs->pendingCallbacks, 1);
        napi_call_threadsafe_function(refs->output_callback_ref, new FFCallbackUserdata { name, &refs->pendingCallbacks, message, 0, 0 }, napi_tsfn_blocking);
    }
}

void 
ff_wait_callbacks(const char *name) {
    CallbackRefs *refs = (CallbackRefs *)FFAV::g_callback_mgr.getRefs(name);
    if ( !refs ) {
        return;
    }
    
    while (atomic_load(&refs->pendingCallbacks) > 0) {
        usleep(10 * 1000);  // 让出 CPU (10ms)
    }
}

void 
ff_clear_callbacks_refs(const char *name) {
    CallbackRefs *refs = (CallbackRefs *)FFAV::g_callback_mgr.getRefs(name);
    if ( !refs ) {
        return;
    }
    FFAV::g_callback_mgr.setRefs(name, nullptr);
    free(refs);
}
EXTERN_C_END
