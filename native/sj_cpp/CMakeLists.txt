cmake_minimum_required(VERSION 3.5.0)
project(ffmpeg)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

if(OHOS_ARCH STREQUAL "arm64-v8a")
    add_definitions(-DFFAV_ARCH_ARM64_V8a)
elseif(OHOS_ARCH STREQUAL "x86_64")
    add_definitions(-DFFAV_ARCH_X86_64)
endif()

if(CMAKE_BUILD_TYPE STREQUAL "Debug")
    add_definitions(-DFFAV_DEBUG)
endif()

add_definitions(-DFFAV_PLATFORM_OHOS)

file(GLOB FF_SRC_FILES "napi_init.cpp" "fftools/*.c" "fftools/**/*.c" "fftools/*.cpp" "fftools/**/*.cpp" "av/*.cpp" "av/**/*.cpp" "general/*.cpp")
add_library(ffmpeg SHARED ${FF_SRC_FILES})

if(NOT FFMPEG_ROOT AND DEFINED ENV{FFMPEG_ROOT})
    set(FFMPEG_ROOT "$ENV{FFMPEG_ROOT}")
endif()
if(NOT FFMPEG_DEPS_ROOT AND DEFINED ENV{FFMPEG_DEPS_ROOT})
    set(FFMPEG_DEPS_ROOT "$ENV{FFMPEG_DEPS_ROOT}")
endif()
if(NOT FFMPEG_ROOT OR NOT FFMPEG_DEPS_ROOT)
    message(FATAL_ERROR "Set -DFFMPEG_ROOT=<static ffmpeg install root> and -DFFMPEG_DEPS_ROOT=<deps root>")
endif()
set(FFROOT "${FFMPEG_ROOT}/${OHOS_ARCH}")
set(DEPS "${FFMPEG_DEPS_ROOT}/${OHOS_ARCH}")
target_include_directories(ffmpeg PRIVATE ${NATIVERENDER_ROOT_PATH} ${FFROOT}/include)

target_link_libraries(ffmpeg PRIVATE libace_napi.z.so)
target_link_libraries(ffmpeg PRIVATE libohaudio.so)
target_link_libraries(ffmpeg PRIVATE libhilog_ndk.z.so)
target_link_libraries(ffmpeg PRIVATE libnet_connection.so)
target_link_libraries(ffmpeg PRIVATE libz.so)
target_link_libraries(ffmpeg PUBLIC libnative_media_codecbase.so)
target_link_libraries(ffmpeg PUBLIC libnative_media_core.so)
target_link_libraries(ffmpeg PUBLIC libnative_media_venc.so)
target_link_libraries(ffmpeg PUBLIC libnative_media_vdec.so)
target_link_libraries(ffmpeg PUBLIC libnative_media_acodec.so)
target_link_libraries(ffmpeg PUBLIC libnative_window.so)

set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} -fPIC -Wno-int-conversion -Wl,-Bsymbolic")
set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -fPIC -Wno-int-conversion -Wl,-Bsymbolic")

target_link_libraries(ffmpeg PRIVATE
    -Wl,--start-group
    ${FFROOT}/lib/libavcodec.a
    ${FFROOT}/lib/libavdevice.a
    ${FFROOT}/lib/libavfilter.a
    ${FFROOT}/lib/libavformat.a
    ${FFROOT}/lib/libavutil.a
    ${FFROOT}/lib/libswresample.a
    ${FFROOT}/lib/libswscale.a
    ${DEPS}/lib/libx264.a
    ${DEPS}/lib/libx265.a
    ${DEPS}/lib/libaom.a
    ${DEPS}/lib/libmp3lame.a
    ${DEPS}/lib/libopus.a
    ${DEPS}/lib/libvorbis.a
    ${DEPS}/lib/libvorbisenc.a
    ${DEPS}/lib/libogg.a
    -Wl,--end-group
)