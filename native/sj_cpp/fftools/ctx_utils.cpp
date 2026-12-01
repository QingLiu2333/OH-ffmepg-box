//
// Created on 2025/12/22.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".

#include "ctx_utils.h"
#include <mutex>
#include <unordered_map>

namespace FFAV {

class CtxUserDataManager {
public:
    void* getUserdata(std::string key) {
        std::lock_guard<std::mutex> _lock(_mtx);
        auto it = _map.find(key);
        if (it != _map.end()) {
            return it->second;
        }
        return nullptr;
    }

    void setUserdata(std::string key, void *ctx) {
        std::lock_guard<std::mutex> _lock(_mtx);
        // set
        if ( ctx ) {
            _map[key] = ctx;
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
    std::unordered_map<std::string, void*> _map;
};

CtxUserDataManager g_ctx_userdata_mgr;
};

EXTERN_C_START
#include <stdio.h>
#include <pthread.h>
#include <stdatomic.h>

int ctx_set_name(const char *name) {
    return pthread_setname_np(pthread_self(), name);
}

int ctx_get_name(char *name, size_t len) {
    return pthread_getname_np(pthread_self(), name, len);
}

static atomic_int g_common_userdata_key = 0;
static inline int ctx_generate_unique_key(void) {
    return atomic_fetch_add(&g_common_userdata_key, 1);
}

int ctx_generate_name(const char *prefix, char *name, size_t len) {
    int unique_key = ctx_generate_unique_key();
    snprintf(name, len, "%s%08x", prefix, unique_key);
    return 0;
}

/** 为指定的上下文设置关联数据 */
void ctx_set_userdata(const char *name, void *userdata) {
    FFAV::g_ctx_userdata_mgr.setUserdata(name, userdata);
}

/** 获取关联数据 */
void *ctx_get_userdata(const char *name) {
    return FFAV::g_ctx_userdata_mgr.getUserdata(name);
}
EXTERN_C_END
