# Changelog

## 0.9 - 2026-12-01

首个公开版本。

- HarmonyOS 6.1.1 / API 24+ 的 FFmpeg 套壳转码 UI（ArkTS / ArkUI）。
- 软解软编：H.264 / H.265 / AV1 / MPEG-4 / MPEG-2 / MPEG-1 / MJPEG。
- OH 硬解：H.264 / H.265 / H.266（VVC）。
- OH 硬编：H.264 / H.265（8-bit 与 10-bit Main10）。
- 10-bit HDR 处理模式：
  - Surface 零拷贝（推荐）：编码器提前创建 Surface，解码器直接渲染到该 Surface。
  - P010 高精度：保留 10-bit 精度后转 RGBA1010102。
  - NV12 兼容：旧回退路径。
- MP4 / MKV / MOV 硬编后二次封装，MP4 固定 hvc1 + faststart。
- 音频复制流 / 自动源码率 / AAC / MP3 / AC-3 / FLAC / Opus / PCM，按容器过滤。
- 仅输出音频、自动后缀、音频码率自动。
- 硬件能力扫描、日志复制/导出、保存重试。
- 默认容器改为 MKV，音频编码默认复制流。
- 修复竖屏硬编 stride/slice、MP4 无音轨、MP4 系统播放、10-bit CPU 转换等问题。
