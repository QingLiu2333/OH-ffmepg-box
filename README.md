# OH ffmpeg box

HarmonyOS 上的 FFmpeg 转码套壳应用，版本 **1.0.0**（包名 `com.qingliu.ffmpegbox`）。

- 发布 HAP：[`OH ffmpeg box.hap`](https://github.com/QingLiu2333/OH-ffmepg-box/releases/download/1.0/OH.ffmpeg.box.hap)（release 证书/profile 已签名；GitHub 会把空格资产名规范为 `OH.ffmpeg.box.hap`，下载后可重命名为 `OH ffmpeg box.hap`）
- 适用：HarmonyOS 6.1.1 / API 24+，手机 / 平板 / 2in1，arm64-v8a + x86_64
- 源码：ArkTS / ArkUI + OpenHarmony AVCodec + FFmpeg 8.0.1
- 许可：GPL-3.0

## 功能

- 软编：H.264、H.265、AV1、MPEG-4、MPEG-2、MPEG-1、MJPEG、RealVideo 2。
- 硬解：H.264、H.265、H.266（VVC，需设备支持）。
- 硬编：H.264、H.265；H.265 按源位深自动选择 8-bit / 10-bit。
- HDR 保留：10-bit HDR 源默认 10-bit H.265，不进行色调映射。
- APE 无损音频：libmac，支持 8/16/24-bit、44.1/48/96/192kHz、声道与混音模式。
- OAC 音频：liboac，输出实验性 `.oac` 文件（仅音频输出）。
- 音频复制流 / 源码率 / AAC / MP3 / AC-3 / FLAC / Opus / PCM / APE / OAC。
- MP4、MKV、AVI、MPG、TS、MOV、WEBM、RM 容器，按编码自动过滤不兼容项。
- 仅输出音频、批量队列、批量逐项回落（硬解→软解，265 硬编→软编）。
- 宽屏批量默认免保存框输出到应用下载目录日期子目录；不可原生直写时一次落盘拷贝。
- 完整日志复制/导出、打开输出文件夹、硬件能力扫描、顶部 CPU 占用显示。
- 应用图标为 1024×1024 分层资源。

## 目录

```
app/                         HarmonyOS 应用源码（ArkTS + NAPI）
  libs/custom-ffmpeg.har     FFmpeg 双 ABI 预编译封装
  third_party/               libmac / liboac 双 ABI 静态库与头文件
native/
  ffmpeg-overlay/            对 FFmpeg 8.0.1 的修改文件
  sj_cpp/                    HarmonyOS FFmpeg 封装与 fftools 源码
  deps/                      arm64-v8a / x86_64 预编译依赖
  third_party/               Monkey's Audio SDK、OAC 源码包与许可证
  upstream/                  FFmpeg 8.0.1 基版源码包
  scripts/                   原始构建脚本（路径需按本机调整）
LICENSE                      GPL-3.0
CREDITS.md                   第三方引用
CHANGELOG.md                 更新记录
```

## 直接使用

1. 安装 `OH ffmpeg box.hap`（release 签名版本）。
2. 导入视频或音频，选择编码、容器和音频参数后开始转码。
3. 宽屏模式会直接输出到应用下载目录的日期子目录；手机模式使用系统保存框。

## 构建应用

需要 DevEco Studio / Command Line Tools、HarmonyOS SDK 24+、Node、JDK 21、ohpm、hvigor。

```bash
cd app
ohpm install
hvigorw assembleHap --mode module -p product=default -p buildMode=release --no-daemon
```

构建配置默认不包含签名信息，源码构建产物为未签名 HAP；本仓库 Release 中的 HAP 已使用 release 证书/profile 签名。

## 构建原生库

1. 解压 `native/upstream/ffmpeg-n8.0.1-gitee.tar.gz`。
2. 将 `native/ffmpeg-overlay/` 覆盖到 FFmpeg 源码根目录。
3. 按 `native/scripts/build_ffmpeg.sh` 的 configure 参数构建 arm64-v8a / x86_64 静态库。
4. 在 `native/sj_cpp` 中使用 OHOS CMake toolchain 构建 `libffmpeg.so`。
5. 将 stripped 后的库放入 `app/libs/custom-ffmpeg.har` 对应 ABI 目录。
6. `app/third_party` 内已有 libmac/liboac 双 ABI 静态库；源包在 `native/third_party`。

## 已知限制

- OAC 参考实现尚未定义稳定文件封装，`.oac` 为应用自定义实验格式。
- Surface 模式需要硬解 + 10-bit 源 + 原始分辨率。
- 硬编受设备能力限制，H.266 硬解需要麒麟 9020+/API 26 或同级设备。
- 未签名 HAP 需要安装方自行完成 HarmonyOS 签名。

## SoC 规格参考

![麒麟 SoC 编解码规格](麒麟soc编解码规格一览.png)
