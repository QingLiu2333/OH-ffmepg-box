cmake_minimum_required(VERSION 3.5.0)
project(ohcaps)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if(NOT DEFINED OHOS_ARCH)
    set(OHOS_ARCH "arm64-v8a")
endif()

get_filename_component(PROJECT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../.." ABSOLUTE)
set(THIRD_PARTY "${PROJECT_ROOT}/third_party")

if(OHOS_ARCH STREQUAL "arm64-v8a")
    set(THIRD_PARTY_ABI "arm64-v8a")
elseif(OHOS_ARCH STREQUAL "x86_64")
    set(THIRD_PARTY_ABI "x86_64")
else()
    message(FATAL_ERROR "Unsupported OHOS_ARCH: ${OHOS_ARCH}")
endif()

add_library(ohcaps SHARED napi_init.cpp audio_codec_napi.cpp)

target_compile_definitions(ohcaps PRIVATE PLATFORM_LINUX)
target_compile_options(ohcaps PRIVATE -fexceptions -frtti)
target_include_directories(ohcaps PRIVATE
    "${THIRD_PARTY}/mac/include"
    "${THIRD_PARTY}/oac/include"
)

target_link_libraries(ohcaps PUBLIC
    libace_napi.z.so
    libnative_media_codecbase.so
    libnative_media_core.so
    libnative_media_venc.so
    libnative_media_vdec.so
    "${THIRD_PARTY}/mac/lib/${THIRD_PARTY_ABI}/libMAC.a"
    "${THIRD_PARTY}/oac/lib/${THIRD_PARTY_ABI}/liboac.a"
    m
    pthread
)
