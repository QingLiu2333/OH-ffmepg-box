#!/usr/bin/env bash
set -euo pipefail

SDK=/p/OH/tools/command-line-tools/sdk/default/openharmony/native
DEPS=/p/OH/build/deps
SRC=/p/OH/build/ffmpeg-8.0.1
OUTROOT=/p/OH/build/ffmpeg-out
TOOL=$SDK/llvm/bin
ARCH_LIST=("$@")
if [ ${#ARCH_LIST[@]} -eq 0 ]; then
  ARCH_LIST=(x86_64 arm64-v8a)
fi

for ARCH in "${ARCH_LIST[@]}"; do
  if [ "$ARCH" = "arm64-v8a" ]; then
    FFARCH=aarch64
  else
    FFARCH=x86_64
  fi
  BUILD=/p/OH/build/ffmpeg-build-$ARCH
  OUT=$OUTROOT/$ARCH
  CC=$TOOL/${FFARCH}-unknown-linux-ohos-clang
  CXX=$TOOL/${FFARCH}-unknown-linux-ohos-clang++
  AR=$TOOL/llvm-ar.exe
  RANLIB=$TOOL/llvm-ranlib.exe
  NM=$TOOL/llvm-nm.exe
  STRIP=$TOOL/llvm-strip.exe
  rm -rf "$BUILD" "$OUT"
  mkdir -p "$BUILD" "$OUT"
  cd "$BUILD"
  echo "=== configure $ARCH ==="
  "$SRC/configure" \
    --prefix="$OUT" \
    --target-os=linux \
    --arch="$FFARCH" \
    --enable-cross-compile \
    --cc="$CC" \
    --cxx="$CXX" \
    --host-cc=/usr/bin/gcc \
    --host-ld=/usr/bin/gcc \
    --ar="$AR" \
    --ranlib="$RANLIB" \
    --nm="$NM" \
    --strip="$STRIP" \
    --disable-programs \
    --disable-doc \
    --disable-network \
    --disable-autodetect \
    --disable-asm \
    --disable-x86asm \
    --enable-static \
    --disable-shared \
    --enable-pic \
    --enable-ohcodec \
    --enable-gpl \
    --enable-version3 \
    --enable-libx264 \
    --enable-libx265 \
    --enable-libaom \
    --enable-libmp3lame \
    --enable-libopus \
    --enable-libvorbis \
    --enable-decoder=h264_oh,hevc_oh,vvc_oh \
    --enable-encoder=h264_oh,hevc_oh \
    --disable-zlib \
    --disable-bzlib \
    --disable-lzma \
    --disable-iconv \
    --disable-xlib \
    --disable-libxcb \
    --disable-sdl2 \
    --disable-vaapi \
    --disable-vdpau \
    --disable-cuda \
    --disable-vulkan \
    --extra-cflags="-fPIC -I$DEPS/include" \
    --extra-ldflags="-L$DEPS/$ARCH/lib" \
    --extra-libs="-logg -lc++_shared -lm -lpthread" \
    > configure.log 2>&1
  echo "=== make $ARCH ==="
  make -j16 > build.log 2>&1
  echo "=== install $ARCH ==="
  make install >> build.log 2>&1
  echo "$ARCH done: $(ls "$OUT/lib"/libav*.a | wc -l) libs"
done