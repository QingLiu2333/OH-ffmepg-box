# 原生构建说明

本目录保存 Surface 版本（0.9）的原生构建材料。

## 组件

- `upstream/ffmpeg-n8.0.1-gitee.tar.gz`：FFmpeg n8.0.1 OH 基版。
- `ffmpeg-overlay/`：本项目的 FFmpeg 修改文件：
  - `configure`
  - `libavcodec/Makefile`
  - `libavcodec/allcodecs.c`
  - `libavcodec/ohcodec.c/.h`
  - `libavcodec/ohdec.c`
  - `libavcodec/ohenc.c`
  - `fftools/ffmpeg_mux_init.c`
- `sj_cpp/`：@sj/ffmpeg 的 OpenHarmony 封装（含 Surface 预初始化 fftools 修改）。
- `deps/arm64-v8a`、`deps/include`：x264/x265/aom/lame/opus/vorbis/ogg 预编译静态库。
- `scripts/`：原始构建脚本（路径需调整）。

## 基本步骤

1. 解压 FFmpeg 基版，覆盖 `ffmpeg-overlay`。
2. 按 `scripts/run_build.sh` 的 configure 参数构建 FFmpeg 静态库。
   - 需要启用 NEON 时不要加 `--disable-asm`；
   - Windows 上汇编需要 `scripts/aswrap.sh` 设置 `TMP/TEMP/TMPDIR`；
   - 静态库安装到 `ffmpeg-out/arm64-v8a`。
3. 用 OHOS CMake toolchain 构建 `sj_cpp`，得到 `libffmpeg.so`：
   - 配置：`-DFFMPEG_ROOT=<ffmpeg-out 根目录> -DFFMPEG_DEPS_ROOT=<deps 根目录> -DOHOS_ARCH=arm64-v8a`；
   - 例如 `FFMPEG_ROOT=.../ffmpeg-out`、`FFMPEG_DEPS_ROOT=.../deps`。
4. strip 后放入 `app/libs/custom-ffmpeg.har`：
   ```
   package/libs/arm64-v8a/libffmpeg.so
   package/libs/arm64-v8a/libc++_shared.so
   ```
5. 回到 `app/` 构建 HAP。

## Surface 预初始化

`sj_cpp/fftools` 中：

- `ffmpeg_sched.c/.h` 增加 `sch_enc_open_init()`；
- `ffmpeg_enc.c` 在编码线程首个 receive 前注入初始化帧；
- 应用 Surface 命令使用 `-oh_surface_dec 1` / `-oh_surface_enc 1`、`-s WxH`、`-enc_time_base 1/90000`。

FFmpeg 侧 `ohdec.c` 等待共享 Surface，`ohenc.c` 提前 `GetSurface` 并注册全局窗口。
