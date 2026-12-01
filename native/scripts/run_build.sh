#!/usr/bin/env bash
set -euo pipefail

ARCH="$1"
case "$ARCH" in
  arm64-v8a) FFARCH=aarch64 ;;
  x86_64) FFARCH=x86_64 ;;
  *) echo "unknown arch $ARCH"; exit 2 ;;
esac

SDK=/p/OH/tools/command-line-tools/sdk/default/openharmony/native
TOOL=$SDK/llvm/bin
SRC=/p/OH/build/ffmpeg-8.0.1
DEPS=/p/OH/build/deps
BUILD=/p/OH/build/ffmpeg-build-$ARCH
OUT=/p/OH/build/ffmpeg-out/$ARCH
MSYS=/p/OH/tools/msys2

CC=$TOOL/${FFARCH}-unknown-linux-ohos-clang
CXX=$TOOL/${FFARCH}-unknown-linux-ohos-clang++
AR=$TOOL/llvm-ar.exe
RANLIB=$TOOL/llvm-ranlib.exe
NM=$TOOL/llvm-nm.exe
STRIP=$TOOL/llvm-strip.exe

cp "$DEPS/$ARCH/pkgconfig/"*.pc "$MSYS/usr/lib/pkgconfig/"
export PATH="$PATH:$MSYS/usr/bin"
export PKG_CONFIG="$MSYS/usr/bin/pkg-config.exe"

rm -rf "$BUILD" "$OUT"
mkdir -p "$BUILD" "$OUT"
cd "$BUILD"

bash "$SRC/configure" \
  --prefix="$OUT" \
  --pkg-config="$PKG_CONFIG" \
  --target-os=linux --arch="$FFARCH" --enable-cross-compile \
  --cc="$CC" --cxx="$CXX" --host-cc="$CC" \
  --ar="$AR" --ranlib="$RANLIB" --nm="$NM" --strip="$STRIP" \
  --disable-programs --disable-doc --disable-network --disable-autodetect \
  --disable-asm --disable-x86asm --enable-static --disable-shared --enable-pic \
  --enable-ohcodec --enable-gpl --enable-version3 \
  --enable-libx264 --enable-libx265 --enable-libaom --enable-libmp3lame --enable-libopus --enable-libvorbis \
  --enable-decoder=h264_oh,hevc_oh,vvc_oh --enable-encoder=h264_oh,hevc_oh \
  --disable-zlib --disable-bzlib --disable-lzma --disable-iconv \
  --disable-xlib --disable-libxcb --disable-sdl2 --disable-vaapi --disable-vdpau --disable-cuda --disable-vulkan \
  --extra-cflags="-fPIC -I$DEPS/include" \
  --extra-ldflags="-L$DEPS/$ARCH/lib" \
  --extra-libs="-logg -lc++_shared -lm -lpthread" \
  > configure.log 2>&1

echo "=== CONFIGURE SUMMARY ($ARCH) ==="
sed -n '/install prefix/,$p' configure.log | head -100

make -j16 > build.log 2>&1
make install >> build.log 2>&1
echo "=== DONE $ARCH ==="
ls -lh "$OUT"/lib/libav*.a | tail -10