#!/bin/sh
export TMP='C:\Users\26023\AppData\Local\Temp'
export TEMP="$TMP"
export TMPDIR="$TMP"
exec /p/OH/tools/command-line-tools/sdk/default/openharmony/native/llvm/bin/aarch64-unknown-linux-ohos-clang "$@"
