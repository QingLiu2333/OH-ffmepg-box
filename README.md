# OH ffmepg box

HarmonyOS 上的 FFmpeg 转码套壳应用，版本 **0.9**。

- 发布 HAP：[`OH ffmepg box.hap`](./OH%20ffmepg%20box.hap)
- 适用：HarmonyOS 6.1.1 / API 24+（真机验证：Mate XT 2，Kirin 9050 Pro，API 26）
- 源码：ArkTS / ArkUI + OpenHarmony AVCodec + FFmpeg 8.0.1 + @sj/ffmpeg 封装

## 功能

- 软解软编：H.264、H.265、AV1、MPEG-4、MPEG-2、MPEG-1、MJPEG。
- 硬解：H.264、H.265、H.266（VVC）。
- 硬编：H.264、H.265（8-bit / 10-bit Main10）。
- 10-bit HDR 三种处理路径：
  - **Surface 零拷贝**：编码器提前初始化并创建 Surface，解码器直接渲染到编码 Surface。
  - **P010 高精度**：保留 10-bit，再做 RGBA1010102 转换。
  - **NV12 兼容**：旧回退路径。
- MP4 / MKV / MOV 硬编后二次封装；MP4 使用 `hvc1` + faststart。
- 音频复制流（默认）、自动源码率、AAC/MP3/AC-3/FLAC/Opus/PCM，按容器自动过滤。
- 仅输出音频、自动音频后缀、日志复制/导出、保存重试。
- 硬件能力扫描（H.264/H.265/H.266 硬解、H.264/H.265 硬编）。
- 默认容器 MKV。

## 目录

```
app/                         HarmonyOS 应用源码（ArkTS + NAPI）
native/
  ffmpeg-overlay/            对 FFmpeg 8.0.1 OH 分支的修改文件
  sj_cpp/                    @sj/ffmpeg 的 OHOS 封装与 fftools 源码
  deps/                      预编译 arm64 依赖（x264/x265/aom/lame/opus/vorbis/ogg）
  upstream/                  FFmpeg n8.0.1 gitee 基版源码包
  scripts/                   原始构建脚本（路径需按本机调整）
OH ffmepg box.hap            版本 0.9 发布 HAP
LICENSE                      GPL-3.0
CREDITS.md                   第三方引用
CHANGELOG.md                 更新记录
```

## 直接使用

1. 安装 `OH ffmepg box.hap`。
2. HAP 使用开发签名，其他设备安装时需要重新签名（DevEco Studio 自动签名即可）。
3. 导入视频后选择编码/容器开始转码。

## 构建应用

需要 DevEco Studio / Command Line Tools、HarmonyOS SDK、Node、JDK 21、ohpm、hvigor。

```bash
cd app
ohpm install
hvigorw assembleHap --mode module -p product=default --no-daemon
```

`app/libs/custom-ffmpeg.har` 已包含 arm64 的 `libffmpeg.so` 与 `libc++_shared.so`，可直接构建应用。

## 构建原生库（可选）

1. 解压 `native/upstream/ffmpeg-n8.0.1-gitee.tar.gz`。
2. 将 `native/ffmpeg-overlay/` 覆盖到解压后的 FFmpeg 源码根目录。
3. 使用 `native/scripts/run_build.sh` 的 configure 参数构建静态库。注意仓库中的脚本来自原始构建环境，路径（SDK、MSYS2、deps）需要按本机修改；启用 NEON 时还需要 `aswrap.sh` 为汇编器设置 Windows 临时目录。
4. 将静态库安装到 `ffmpeg-out/arm64-v8a`，在 `native/sj_cpp` 中用 OHOS CMake toolchain 构建 `libffmpeg.so`。
5. 用 stripped 后的 `libffmpeg.so` 替换 `app/libs/custom-ffmpeg.har` 内 `package/libs/arm64-v8a/` 下的同文件。

更完整的原生构建说明见 [`native/README.md`](./native/README.md)。

## 技术说明

### Surface 零拷贝

FFmpeg 8 的视频编码器默认在收到第一帧后才打开，而第一帧需要解码器产出；如果解码器等待编码器 Surface 会形成死锁。本项目在编码线程启动时注入一个仅携带初始化参数的帧，提前触发 `enc_open`，创建编码 Surface 后解码器再启动，实现解码 Surface 到编码 Surface 的直通。

### 10-bit 精度

Buffer 模式硬件编码器不接收 10-bit YUV。P010/NV12 路径最终转为 `RGBA1010102`；Surface 路径由硬件侧处理，避免 CPU 全帧 RGBA 转换。

## 已知限制

- Surface 模式需要硬解 + 10-bit 源 + 原始分辨率。
- 不满足条件时请手动切换到 P010 / NV12 兼容模式。
- HAP 为开发签名，跨设备需要重新签名。
- 作者设备实测能力：H.264/H.265 硬解、H.266 4K60 硬解、H.264/H.265 4K60 硬编。

## 许可

本项目以 GPL-3.0 发布，详见 [LICENSE](./LICENSE)。FFmpeg、x264、x265 等依赖的许可证见 [CREDITS.md](./CREDITS.md)。

作者：B 站 清流之风 · https://b23.tv/nNGztSL
GitHub：https://github.com/QingLiu2333
