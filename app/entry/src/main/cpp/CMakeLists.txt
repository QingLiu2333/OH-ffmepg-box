cmake_minimum_required(VERSION 3.5.0)
project(ohcaps)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_library(ohcaps SHARED napi_init.cpp)

target_link_libraries(ohcaps PUBLIC
    libace_napi.z.so
    libnative_media_codecbase.so
    libnative_media_core.so
    libnative_media_venc.so
    libnative_media_vdec.so
)
