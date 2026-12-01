import { common, Want } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { FFAbortController } from '@sj/ffmpeg';
import { MediaInfo, formatBytes, formatDuration } from '../model/MediaModels';
import { FileService, PickedFile } from '../service/FileService';
import { TranscodeProgress, TranscodeService, TranscodeSettings } from '../service/TranscodeService';
import ohcaps from 'libohcaps.so';
import { deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';

interface CodecCapability {
  supported: boolean;
  items: string[];
}

interface HardwareCapabilities {
  h264Decode: CodecCapability;
  h265Decode: CodecCapability;
  h266Decode: CodecCapability;
  h264Encode: CodecCapability;
  h265Encode: CodecCapability;
}

const COLOR_PRIMARY = '#2E6BE6';
const COLOR_BG = '#F2F4F7';
const COLOR_CARD = '#FFFFFF';
const COLOR_TEXT = '#101828';
const COLOR_MUTED = '#667085';
const COLOR_BORDER = '#E4E7EC';

@Component
struct ChipGroup {
  @Prop options: string[] = [];
  group: string = '';
  @Prop selectedIndex: number = 0;
  @Prop interactive: boolean = true;
  onSelect: (group: string, index: number) => void = (group: string, index: number) => {};

  build() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.options, (label: string, index: number) => {
        Text(label)
          .id(`chip_${this.group}_${index}`)
          .fontSize(13)
          .fontColor(index === this.selectedIndex ? Color.White : '#344054')
          .backgroundColor(index === this.selectedIndex ? COLOR_PRIMARY : '#F2F4F7')
          .border({ width: 1, color: index === this.selectedIndex ? COLOR_PRIMARY : COLOR_BORDER })
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .borderRadius(18)
          .margin({ right: 8, bottom: 8 })
          .opacity(this.interactive ? 1 : 0.55)
          .onClick(() => {
            if (this.interactive) {
              this.onSelect(this.group, index);
            }
          })
      }, (label: string, index: number) => `${label}_${index}_${this.selectedIndex}_${this.interactive}`)
    }
    .width('100%')
  }
}

@Component
struct CapabilityLine {
  @Prop label: string = '';
  @Prop detail: string = '';

  build() {
    Row() {
      Text(this.label)
        .fontSize(11)
        .fontColor('#667085')
        .width(64)
      Text(this.detail)
        .fontSize(11)
        .fontColor('#344054')
        .layoutWeight(1)
        .lineHeight(16)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ top: 5 })
  }
}

@Entry
@Component
struct Index {
  @State hasMedia: boolean = false;
  @State media: MediaInfo = new MediaInfo();
  @State inputSandboxPath: string = '';
  @State running: boolean = false;
  @State progress: number = 0;
  @State statusText: string = '先选择一个视频或音频文件';
  @State logs: string = '';
  @State showLogs: boolean = true;
  @State videoIndex: number = 0;
  @State tenBitModeIndex: number = 0;
  @State decodeIndex: number = 0;
  @State crf: number = 28;
  @State legacyQuality: number = 4;
  @State hwCq: number = 28;
  @State qualityIndex: number = 2;
  @State resolutionIndex: number = 0;
  @State audioIndex: number = 0;
  @State audioCodecIndex: number = 0;
  @State audioOnly: boolean = false;
  @State audioOnlyBitrateIndex: number = 0;
  @State frameRateIndex: number = 0;
  @State outputIndex: number = 0;
  @State lastOutputName: string = '';
  @State hasPendingSave: boolean = false;
  private pendingSavePath: string = '';
  private pendingSaveExt: string = '';
  private pendingSaveName: string = '';
  private pendingSaveKind: string = '视频';
  @State hwCapLines: string[] = ['扫描中...', '扫描中...', '扫描中...', '扫描中...', '扫描中...'];

  private abortController: FFAbortController | undefined = undefined;
  private importCancelled: boolean = false;
  private importing: boolean = false;
  private videoOptions: string[] = [
    'H.264 软编', 'H.265 软编', 'AV1 软编',
    'MPEG-4 软编', 'MPEG-2 软编', 'MPEG-1 软编', 'MJPEG 软编',
    'H.264 硬编', 'H.265 硬编', 'H.265 硬编 10-bit', '仅换封装'
  ];
  private videoCodecValues: string[] = [
    'libx264', 'libx265', 'libaom-av1',
    'mpeg4', 'mpeg2video', 'mpeg1video', 'mjpeg',
    'h264_ohcodec', 'hevc_ohcodec', 'hevc_ohcodec_10', 'copy'
  ];
  private decodeOptions: string[] = ['自动软解', '硬件解码'];
  private videoContainers: string[] = ['MKV', 'MP4', 'AVI', 'MPG', 'TS', 'MOV', 'WEBM'];
  private videoContainerExts: string[] = ['mkv', 'mp4', 'avi', 'mpg', 'ts', 'mov', 'webm'];
  private audioContainers: string[] = ['M4A', 'MP3', 'FLAC', 'WAV', 'OGG'];
  private audioContainerExts: string[] = ['m4a', 'mp3', 'flac', 'wav', 'ogg'];
  private qualityOptions: string[] = ['320k 极高', '192k 高码率', '128k 标准', '96k 轻量'];
  private resolutionOptions: string[] = ['原始', '4K', '1080p', '720p', '480p'];
  private scaleHeights: number[] = [0, 2160, 1080, 720, 480];
  private audioOptions: string[] = ['自动（源码率）', '320k 极高', '192k 高码率', '128k 标准', '96k 轻量', '静音'];
  private videoAudioModes: string[] = ['auto', '320k', '192k', '128k', '96k', 'none'];
  private audioQualities: string[] = ['320k', '192k', '128k', '96k'];
  private audioOnlyBitrateOptions: string[] = ['自动（源码率）', '320k 极高', '192k 高码率', '128k 标准', '96k 轻量'];
  private audioOnlyBitrateModes: string[] = ['auto', '320k', '192k', '128k', '96k'];
  private audioCodecLabels: string[] = ['复制流', '自动', 'AAC', 'MP3', 'AC-3', 'FLAC', 'Opus', 'PCM'];
  private audioCodecValues: string[] = ['copy', '', 'aac', 'libmp3lame', 'ac3', 'flac', 'libopus', 'pcm_s16le'];
  private tenBitModeOptions: string[] = ['P010 高精度（推荐）', 'NV12 兼容（旧）', 'Surface 零拷贝（实验）'];
  private tenBitModeValues: string[] = ['p010', 'legacy', 'surface'];
  private frameRateOptions: string[] = ['原始帧率', '24', '25', '29.97', '30', '59.94', '60'];
  private frameRateValues: string[] = ['', '24', '25', '30000/1001', '30', '60000/1001', '60'];

  aboutToAppear(): void {
    this.appendLog('OH ffmepg box 启动 · 引擎 FFmpeg 8.0.1');
    this.appendLog('全格式软解；H.264/H.265/AV1 强制 CRF；OH 硬编 VBR（-cq 调节）。');
    this.scanHardwareCapabilities();
  }

  private scanHardwareCapabilities(): void {
    try {
      const raw = ohcaps.getCodecCapabilities();
      console.info(`OHCAPS ${raw}`);
      const caps = JSON.parse(raw) as HardwareCapabilities;
      this.hwCapLines = [
        this.formatCapabilityDetail(caps.h264Decode),
        this.formatCapabilityDetail(caps.h265Decode),
        this.formatCapabilityDetail(caps.h266Decode),
        this.formatCapabilityDetail(caps.h264Encode),
        this.formatCapabilityDetail(caps.h265Encode)
      ];
    } catch (err) {
      const message = (err as Error).message ?? '未知错误';
      this.hwCapLines = [
        `扫描失败（${message}）`,
        '扫描失败',
        '扫描失败',
        '扫描失败',
        '扫描失败'
      ];
    }
  }

  private formatCapabilityDetail(cap: CodecCapability): string {
    if (!cap.supported) {
      return '不支持';
    }
    if (!cap.items || cap.items.length === 0) {
      return '支持';
    }
    const parts: string[] = [];
    const count = Math.min(3, cap.items.length);
    for (let i = 0; i < count; i++) {
      parts.push(this.compactCapabilityItem(cap.items[i]));
    }
    return '支持 · ' + parts.join(' · ');
  }

  private compactCapabilityItem(item: string): string {
    const space = item.indexOf(' ');
    if (space < 0) {
      return item.replace(' 支持', '');
    }
    const label = item.substring(0, space);
    let rest = item.substring(space + 1).replace('fps', '').trim();
    if (rest === '支持') {
      return label;
    }
    if (rest.includes('-')) {
      rest = rest.substring(rest.lastIndexOf('-') + 1);
    }
    return `${label}${rest}`;
  }

  build() {
    Column() {
      this.header()
      Scroll() {
        Column({ space: 12 }) {
          this.inputCard()
          this.hardwareCapCard()
          this.settingsCard()
          this.actionCard()
          if (this.logs.length > 0) {
            this.logCard()
          }
          this.aboutCard()
          Text('全格式软解 · 软编 CRF/q:v · 硬编 VBR · 输出由本机完成')
            .fontSize(10)
            .fontColor('#98A2B3')
            .width('100%')
            .textAlign(TextAlign.Center)
            .margin({ top: 4, bottom: 12 })
        }
        .padding({ left: 16, right: 16, bottom: 20 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
  }

  @Builder
  header() {
    Row() {
      Column() {
        Text('OH ffmepg box')
          .fontSize(26)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_TEXT)
        Text('鸿蒙音视频转码工具 · 软编 / 硬编')
          .fontSize(12)
          .fontColor(COLOR_MUTED)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.running) {
        LoadingProgress().width(24).height(24)
      } else {
        Text('GPL-3.0')
          .fontSize(10)
          .fontColor('#98A2B3')
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .border({ width: 1, color: COLOR_BORDER })
          .borderRadius(10)
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 18, bottom: 12 })
  }

  @Builder
  cardTitle(step: string, title: string) {
    Row() {
      Text(step)
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor(Color.White)
        .width(20)
        .height(20)
        .textAlign(TextAlign.Center)
        .backgroundColor(COLOR_PRIMARY)
        .borderRadius(10)
      Text(title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_TEXT)
        .margin({ left: 8 })
    }
    .width('100%')
    .margin({ bottom: 10 })
  }

  @Builder
  mediaDetails() {
    Column() {
      Row() {
        Text('时长').fontSize(12).fontColor('#98A2B3').width(52)
        Text(formatDuration(this.media.durationMs)).fontSize(12).fontColor('#344054').layoutWeight(1)
      }
      .width('100%')
      .margin({ top: 6 })

      Row() {
        Text('大小').fontSize(12).fontColor('#98A2B3').width(52)
        Text(formatBytes(this.media.sizeBytes)).fontSize(12).fontColor('#344054').layoutWeight(1)
      }
      .width('100%')
      .margin({ top: 6 })

      Row() {
        Text('容器').fontSize(12).fontColor('#98A2B3').width(52)
        Text(this.media.formatName.length > 0 ? this.media.formatName : '未知')
          .fontSize(12)
          .fontColor('#344054')
          .layoutWeight(1)
      }
      .width('100%')
      .margin({ top: 6 })

      Row() {
        Text('视频').fontSize(12).fontColor('#98A2B3').width(52)
        Text(this.videoSummary()).fontSize(12).fontColor('#344054').layoutWeight(1)
      }
      .width('100%')
      .margin({ top: 6 })

      Row() {
        Text('音频').fontSize(12).fontColor('#98A2B3').width(52)
        Text(this.audioSummary()).fontSize(12).fontColor('#344054').layoutWeight(1)
      }
      .width('100%')
      .margin({ top: 6 })
    }
    .width('100%')
  }

  @Builder
  inputCard() {
    Column() {
      this.cardTitle('1', '选择媒体')

      if (!this.hasMedia) {
        Column() {
          Text('支持全格式探测：RMVB/RM、MJPEG、MPEG-1/2、WMV、FLV、MP4、MKV 等')
            .fontSize(13)
            .fontColor(COLOR_MUTED)
          Button('选择视频或音频')
            .id('btn_pick')
            .fontSize(14)
            .fontColor(Color.White)
            .backgroundColor(COLOR_PRIMARY)
            .height(42)
            .margin({ top: 14 })
            .onClick(() => {
              this.pickMedia();
            })
          Text('也可以先生成一段 5 秒测试片段')
            .id('btn_generate_test_text')
            .fontSize(11)
            .fontColor('#98A2B3')
            .margin({ top: 10 })
            .onClick(() => {
              this.generateTestClip();
            })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ top: 2, bottom: 2 })
      } else {
        Column() {
          Row() {
            Text(this.media.fileName)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(COLOR_TEXT)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Button('更换')
              .id('btn_change')
              .fontSize(12)
              .fontColor(COLOR_PRIMARY)
              .backgroundColor('#EEF2FF')
              .height(30)
              .onClick(() => {
                this.pickMedia();
              })
          }
          .width('100%')

          this.mediaDetails()
        }
        .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .backgroundColor(COLOR_CARD)
    .borderRadius(16)
  }

  @Builder
  hardwareCapCard() {
    Column() {
      Row() {
        Column() {
          Text('硬件能力')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_TEXT)
          Text(`设备：${deviceInfo.marketName} · ${deviceInfo.productModel}`)
            .fontSize(11)
            .fontColor(COLOR_MUTED)
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 4 })
          Text(`SoC：${deviceInfo.chipType} · API ${deviceInfo.sdkApiVersion} · ${deviceInfo.osFullName}`)
            .fontSize(11)
            .fontColor(COLOR_MUTED)
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .margin({ bottom: 8 })

      Text('硬解')
        .fontSize(11)
        .fontColor('#98A2B3')
        .width('100%')
        .margin({ top: 8 })
      CapabilityLine({ label: 'H.264', detail: this.hwCapLines[0] })
      CapabilityLine({ label: 'H.265', detail: this.hwCapLines[1] })
      CapabilityLine({ label: 'H.266', detail: this.hwCapLines[2] })
      Text('硬编')
        .fontSize(11)
        .fontColor('#98A2B3')
        .width('100%')
        .margin({ top: 8 })
      CapabilityLine({ label: 'H.264', detail: this.hwCapLines[3] })
      CapabilityLine({ label: 'H.265', detail: this.hwCapLines[4] })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .backgroundColor(COLOR_CARD)
    .borderRadius(16)
  }

  @Builder
  settingsCard() {
    Column() {
      this.cardTitle('2', '输出参数')

      if (!this.hasMedia) {
        Text('选择文件后显示可用参数')
          .fontSize(12)
          .fontColor('#98A2B3')
          .width('100%')
      } else {
        if (this.media.hasVideo && this.media.hasAudio) {
          Row() {
            Column() {
              Text('仅输出音频')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(COLOR_TEXT)
              Text('不处理视频，输出后缀按音频编码自动选择')
                .fontSize(11)
                .fontColor(COLOR_MUTED)
                .margin({ top: 2 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.audioOnly })
              .id('toggle_audio_only')
              .selectedColor(COLOR_PRIMARY)
              .onChange((isOn: boolean) => {
                this.audioOnly = isOn;
                this.ensureAudioCodecForContainer();
              })
          }
          .width('100%')
          .margin({ bottom: 12 })
        }

        if (this.isAudioOnlyMode()) {
          this.audioOnlyParams()
        } else {
        Text('封装格式')
          .fontSize(12)
          .fontColor(COLOR_MUTED)
          .margin({ top: 2, bottom: 8 })
        if (this.media.hasVideo) {
          ChipGroup({
            options: this.videoContainers,
            selectedIndex: this.outputIndex,
            interactive: !this.running,
            group: 'output',
            onSelect: (group: string, index: number) => {
              this.selectOption(group, index);
            }
          })
        } else {
          ChipGroup({
            options: this.audioContainers,
            selectedIndex: this.outputIndex,
            interactive: !this.running,
            group: 'output',
            onSelect: (group: string, index: number) => {
              this.selectOption(group, index);
            }
          })
        }

        if (this.media.hasVideo && this.configurationWarning().length > 0) {
          Text(this.configurationWarning())
            .fontSize(11)
            .fontColor('#B54708')
            .backgroundColor('#FFFAEB')
            .padding(8)
            .borderRadius(8)
            .width('100%')
            .margin({ bottom: 4 })
        }

        if (this.media.hasVideo) {
          Text('解码方式')
            .fontSize(12)
            .fontColor(COLOR_MUTED)
            .margin({ top: 6, bottom: 8 })
          ChipGroup({
            options: this.decodeOptionLabels(),
            selectedIndex: this.decodeIndex,
            interactive: !this.running,
            group: 'decode',
            onSelect: (group: string, index: number) => {
              this.selectOption(group, index);
            }
          })
          if (!this.isHardwareDecodeInputSupported()) {
            Text('当前输入编码不支持硬件解码（仅 H.264 / H.265 / H.266），使用软件解码。')
              .fontSize(11)
              .fontColor(COLOR_MUTED)
              .margin({ top: 2, bottom: 4 })
          } else if (this.isVvcInput()) {
            Text('H.266 硬解需要设备支持（麒麟 9020+ / API 26）。')
              .fontSize(11)
              .fontColor(COLOR_MUTED)
              .margin({ top: 2, bottom: 4 })
          }

          Text('视频编码')
            .fontSize(12)
            .fontColor(COLOR_MUTED)
            .margin({ top: 6, bottom: 8 })
          ChipGroup({
            options: this.videoOptions,
            selectedIndex: this.videoIndex,
            interactive: !this.running,
            group: 'video',
            onSelect: (group: string, index: number) => {
              this.selectOption(group, index);
            }
          })
          Text('RMVB/RM 仅支持解码；老编码输出建议 AVI / MKV / MPG。')
            .fontSize(11)
            .fontColor(COLOR_MUTED)
            .margin({ top: 2, bottom: 4 })

          if (!this.isVideoCopy()) {
            if (this.isCrfCodec()) {
              Text('CRF 质量')
                .fontSize(12)
                .fontColor(COLOR_MUTED)
                .margin({ top: 6, bottom: 2 })
              Row() {
                Text(`CRF ${this.crf}`)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(COLOR_TEXT)
                Text(`0-${this.maxCrf()} · 默认 28`)
                  .fontSize(11)
                  .fontColor(COLOR_MUTED)
                  .layoutWeight(1)
                  .textAlign(TextAlign.End)
              }
              .width('100%')
              .margin({ top: 6 })
              Slider({ value: this.crf, min: 0, max: this.maxCrf(), step: 1, style: SliderStyle.InSet })
                .id('slider_crf')
                .width('100%')
                .blockColor(COLOR_PRIMARY)
                .trackColor('#D0D5DD')
                .selectedColor(COLOR_PRIMARY)
                .enabled(!this.running)
                .onChange((value: number) => {
                  this.crf = Math.round(value);
                })
              Text('强制 CRF：越小越清晰、文件越大；AV1 范围 0-63，H.264/H.265 为 0-51。')
                .fontSize(11)
                .fontColor(COLOR_MUTED)
                .margin({ top: 2, bottom: 4 })
            } else if (this.isLegacyCodec()) {
              Text('编码质量 q:v')
                .fontSize(12)
                .fontColor(COLOR_MUTED)
                .margin({ top: 6, bottom: 2 })
              Row() {
                Text(`q:v ${this.legacyQuality}`)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(COLOR_TEXT)
                Text('1 最好 / 31 最差')
                  .fontSize(11)
                  .fontColor(COLOR_MUTED)
                  .layoutWeight(1)
                  .textAlign(TextAlign.End)
              }
              .width('100%')
              .margin({ top: 6 })
              Slider({ value: this.legacyQuality, min: 1, max: 31, step: 1, style: SliderStyle.InSet })
                .id('slider_legacy')
                .width('100%')
                .blockColor(COLOR_PRIMARY)
                .trackColor('#D0D5DD')
                .selectedColor(COLOR_PRIMARY)
                .enabled(!this.running)
                .onChange((value: number) => {
                  this.legacyQuality = Math.round(value);
                })
              Text('MPEG-1/2/4 与 MJPEG 使用 q:v 固定质量，默认 4。')
                .fontSize(11)
                .fontColor(COLOR_MUTED)
                .margin({ top: 2, bottom: 4 })
            } else if (this.isHardwareSelected()) {
              Text('硬编 CQ 质量')
                .fontSize(12)
                .fontColor(COLOR_MUTED)
                .margin({ top: 6, bottom: 2 })
              Row() {
                Text(`CQ ${this.hwCq}`)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(COLOR_TEXT)
                Text('0 最好 / 51 最差 · 默认 28')
                  .fontSize(11)
                  .fontColor(COLOR_MUTED)
                  .layoutWeight(1)
                  .textAlign(TextAlign.End)
              }
              .width('100%')
              .margin({ top: 6 })
              Slider({ value: this.hwCq, min: 0, max: 51, step: 1, style: SliderStyle.InSet })
                .id('slider_hw_cq')
                .width('100%')
                .blockColor(COLOR_PRIMARY)
                .trackColor('#D0D5DD')
                .selectedColor(COLOR_PRIMARY)
                .enabled(!this.running)
                .onChange((value: number) => {
                  this.hwCq = Math.round(value);
                })
              Text('OH 硬编使用 VBR：CQ 越低，目标码率越高（上限 100Mbps）。')
                .fontSize(11)
                .fontColor(COLOR_MUTED)
                .margin({ top: 2, bottom: 4 })
              if (this.activeVideoCodec() === 'hevc_ohcodec_10') {
                Text('10-bit 处理方式')
                  .fontSize(12)
                  .fontColor(COLOR_MUTED)
                  .margin({ top: 6, bottom: 8 })
                ChipGroup({
                  options: this.tenBitModeOptions,
                  selectedIndex: this.tenBitModeIndex,
                  interactive: !this.running,
                  group: 'tenbitmode',
                  onSelect: (group: string, index: number) => {
                    this.selectOption(group, index);
                  }
                })
                Text('P010：保留 10-bit 精度；NV12 兼容：旧路径；Surface：解码直达编码 Surface，仅支持硬解+10-bit 源。')
                  .fontSize(11)
                  .fontColor(COLOR_MUTED)
                  .margin({ top: 2, bottom: 4 })
              }
            }

            Text('输出帧率')
              .fontSize(12)
              .fontColor(COLOR_MUTED)
              .margin({ top: 6, bottom: 8 })
            ChipGroup({
              options: this.frameRateOptions,
              selectedIndex: this.frameRateIndex,
              interactive: !this.running,
              group: 'framerate',
              onSelect: (group: string, index: number) => {
                this.selectOption(group, index);
              }
            })

            Text('分辨率')
              .fontSize(12)
              .fontColor(COLOR_MUTED)
              .margin({ top: 6, bottom: 8 })
            ChipGroup({
              options: this.resolutionOptions,
              selectedIndex: this.resolutionIndex,
              interactive: !this.running,
              group: 'resolution',
              onSelect: (group: string, index: number) => {
                this.selectOption(group, index);
              }
            })
            Text('仅下采样、不放大；低分辨率输入选择 4K 不会放大。')
              .fontSize(11)
              .fontColor(COLOR_MUTED)
              .margin({ bottom: 4 })
            if (this.isHardwareSelected()) {
              Text('OH 硬编上限 4096×4096；8K 输入请选择 4K 或更低。')
                .fontSize(11)
                .fontColor(COLOR_MUTED)
                .margin({ bottom: 4 })
            }
          }

          if (this.media.hasAudio) {
            Text('音频编码')
              .fontSize(12)
              .fontColor(COLOR_MUTED)
              .margin({ top: 6, bottom: 8 })
            ChipGroup({
              options: this.filteredAudioCodecLabels(),
              selectedIndex: this.filteredAudioCodecSelected(),
              interactive: !this.running,
              group: 'audiocodec',
              onSelect: (group: string, index: number) => {
                this.selectFilteredAudioCodec(index);
              }
            })
            Text('复制流：直接保留源音频；自动：按封装选择（MP4/MKV=AAC，WEBM=Opus，AVI/MPG=MP3/AC-3）；FLAC/PCM 为无损。')
              .fontSize(11)
              .fontColor(COLOR_MUTED)
              .margin({ bottom: 4 })

            Text('音频码率 / 处理')
              .fontSize(12)
              .fontColor(COLOR_MUTED)
              .margin({ top: 6, bottom: 8 })
            ChipGroup({
              options: this.audioOptions,
              selectedIndex: this.audioIndex,
              interactive: !this.running,
              group: 'audio',
              onSelect: (group: string, index: number) => {
                this.selectOption(group, index);
              }
            })
            Text('自动：沿用源音频码率；静音：不输出音频。')
              .fontSize(11)
              .fontColor(COLOR_MUTED)
              .margin({ top: 4 })
          }
        } else {
          Text('音频质量')
            .fontSize(12)
            .fontColor(COLOR_MUTED)
            .margin({ top: 6, bottom: 8 })
          ChipGroup({
            options: this.qualityOptions,
            selectedIndex: this.qualityIndex,
            interactive: !this.running,
            group: 'audioquality',
            onSelect: (group: string, index: number) => {
              this.selectOption(group, index);
            }
          })
        }
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .backgroundColor(COLOR_CARD)
    .borderRadius(16)
  }

  @Builder
  audioOnlyParams() {
    Column() {
      Text(`输出音频：.${this.audioOnlyExtension()}（自动后缀）`)
        .fontSize(12)
        .fontColor(COLOR_PRIMARY)
        .width('100%')
        .margin({ bottom: 8 })
      Text('音频编码')
        .fontSize(12)
        .fontColor(COLOR_MUTED)
        .margin({ bottom: 8 })
      ChipGroup({
        options: this.filteredAudioCodecLabels(),
        selectedIndex: this.filteredAudioCodecSelected(),
        interactive: !this.running,
        group: 'audiocodec',
        onSelect: (group: string, index: number) => {
          this.selectFilteredAudioCodec(index);
        }
      })
      Text('复制流：直接保留源音频；自动：按源编码与封装选择（AAC→m4a，MP3→mp3，AC-3→ac3，FLAC→flac，Opus→opus，PCM→wav）。')
        .fontSize(11)
        .fontColor(COLOR_MUTED)
        .width('100%')
        .margin({ bottom: 4 })
      Text('音频码率 / 处理')
        .fontSize(12)
        .fontColor(COLOR_MUTED)
        .margin({ top: 6, bottom: 8 })
      ChipGroup({
        options: this.audioOnlyBitrateOptions,
        selectedIndex: this.audioOnlyBitrateIndex,
        interactive: !this.running,
        group: 'audioonlybitrate',
        onSelect: (group: string, index: number) => {
          this.selectOption(group, index);
        }
      })
      Text('自动：沿用源音频码率；仅在重新编码时生效，复制流不受影响。')
        .fontSize(11)
        .fontColor(COLOR_MUTED)
        .width('100%')
        .margin({ top: 4 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  actionCard() {
    Column() {
      if (this.running) {
        Row() {
          Text('正在执行')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_TEXT)
            .layoutWeight(1)
          Text(`${this.progress}%`)
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(COLOR_PRIMARY)
        }
        .width('100%')

        Progress({ value: this.progress, total: 100, type: ProgressType.Linear })
          .height(8)
          .color(COLOR_PRIMARY)
          .backgroundColor('#EAECF0')
          .width('100%')
          .margin({ top: 10 })

        Text(this.statusText)
          .fontSize(11)
          .fontColor(COLOR_MUTED)
          .width('100%')
          .margin({ top: 8 })

        Button('取消任务')
          .id('btn_cancel')
          .fontSize(13)
          .fontColor('#B42318')
          .backgroundColor('#FEE4E2')
          .height(38)
          .width('100%')
          .margin({ top: 14 })
          .onClick(() => {
            this.cancelTranscode();
          })
      } else {
        if (this.progress >= 100 && this.lastOutputName.length > 0) {
          Row() {
            Text('已完成')
              .fontSize(12)
              .fontColor('#027A48')
              .backgroundColor('#ECFDF3')
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(8)
            Text(this.lastOutputName)
              .fontSize(11)
              .fontColor(COLOR_MUTED)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ left: 8 })
          }
          .width('100%')
          .margin({ bottom: 12 })
        }

        Button(this.hasPendingSave ? '保存' :
          (!this.hasMedia ? '请先选择文件' : (!this.isConfigurationValid() ? '编码/封装不兼容' : '开始转码')))
          .id('btn_start')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .backgroundColor(this.hasPendingSave || (this.hasMedia && this.isConfigurationValid()) ? COLOR_PRIMARY : '#A9B7D9')
          .height(48)
          .width('100%')
          .enabled(this.hasPendingSave || (this.hasMedia && this.isConfigurationValid()))
          .onClick(() => {
            if (this.hasPendingSave) {
              this.savePendingOutput();
            } else {
              this.startTranscode();
            }
          })

        Row({ space: 10 }) {
          Button('编码器能力')
            .id('btn_encoders')
            .fontSize(12)
            .fontColor('#475467')
            .backgroundColor('#F2F4F7')
            .height(34)
            .layoutWeight(1)
            .onClick(() => {
              this.showEncoders();
            })
          Button('生成测试片段')
            .id('btn_generate_test')
            .fontSize(12)
            .fontColor('#475467')
            .backgroundColor('#F2F4F7')
            .height(34)
            .layoutWeight(1)
            .onClick(() => {
              this.generateTestClip();
            })
        }
        .width('100%')
        .margin({ top: 10 })

        Text(this.statusText)
          .fontSize(11)
          .fontColor(COLOR_MUTED)
          .width('100%')
          .margin({ top: 10 })
          .maxLines(2)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .backgroundColor(COLOR_CARD)
    .borderRadius(16)
  }

  @Builder
  logCard() {
    Column() {
      Row() {
        Text('运行日志')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_TEXT)
          .layoutWeight(1)
        Text(this.showLogs ? '收起' : '展开')
          .id('btn_toggle_logs')
          .fontSize(12)
          .fontColor(COLOR_PRIMARY)
          .margin({ right: 12 })
          .onClick(() => {
            this.showLogs = !this.showLogs;
          })
        Text('复制')
          .id('btn_copy_logs')
          .fontSize(12)
          .fontColor(COLOR_PRIMARY)
          .margin({ right: 12 })
          .onClick(() => {
            this.copyLogs();
          })
        Text('导出')
          .id('btn_export_logs')
          .fontSize(12)
          .fontColor(COLOR_PRIMARY)
          .onClick(() => {
            this.exportLogs();
          })
      }
      .width('100%')

      if (this.showLogs) {
        Scroll() {
          Text(this.logs)
            .fontSize(10.5)
            .fontColor('#D0D5DD')
            .width('100%')
            .maxLines(400)
        }
        .width('100%')
        .height(190)
        .backgroundColor('#101828')
        .borderRadius(10)
        .padding(10)
        .margin({ top: 10 })
        .scrollBar(BarState.Off)
        .align(Alignment.TopStart)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .backgroundColor(COLOR_CARD)
    .borderRadius(16)
  }

  @Builder
  aboutCard() {
    Column() {
      Text('关于')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_TEXT)
        .width('100%')
        .margin({ bottom: 8 })
      Text('作者：B站 清流之风')
        .fontSize(12)
        .fontColor('#344054')
        .width('100%')
        .copyOption(CopyOptions.LocalDevice)
      Text('链接：https://b23.tv/nNGztSL')
        .fontSize(12)
        .fontColor(COLOR_PRIMARY)
        .width('100%')
        .margin({ top: 6 })
        .decoration({ type: TextDecorationType.Underline, color: COLOR_PRIMARY })
        .copyOption(CopyOptions.LocalDevice)
        .onClick(() => {
          const context = getContext(this) as common.UIAbilityContext;
          const want: Want = {
            action: 'ohos.want.action.viewData',
            entities: ['entity.system.browsable'],
            uri: 'https://b23.tv/nNGztSL'
          };
          context.startAbility(want).catch(() => {
            this.toast('未找到可打开链接的应用');
          });
        })
      Text('引擎：FFmpeg 8.0.1 + 鸿蒙 AVCodec · 许可：GPL-3.0')
        .fontSize(11)
        .fontColor(COLOR_MUTED)
        .width('100%')
        .margin({ top: 6 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .backgroundColor(COLOR_CARD)
    .borderRadius(16)
  }

  private selectOption(group: string, index: number): void {
    if (group === 'output') {
      this.outputIndex = index;
      this.ensureAudioCodecForContainer();
    } else if (group === 'video') {
      this.videoIndex = index;
      if (this.crf > this.maxCrf()) {
        this.crf = this.maxCrf();
      }
      this.ensureContainerForCodec();
      this.ensureAudioCodecForContainer();
    } else if (group === 'decode') {
      this.decodeIndex = index;
    } else if (group === 'tenbitmode') {
      this.tenBitModeIndex = index;
    } else if (group === 'quality' || group === 'audioquality') {
      this.qualityIndex = index;
    } else if (group === 'resolution') {
      this.resolutionIndex = index;
    } else if (group === 'framerate') {
      this.frameRateIndex = index;
    } else if (group === 'audiocodec') {
      this.audioCodecIndex = index;
    } else if (group === 'audioonlybitrate') {
      this.audioOnlyBitrateIndex = index;
    } else if (group === 'audio') {
      this.audioIndex = index;
    }
  }

  private videoSummary(): string {
    if (!this.media.hasVideo) {
      return '无视频轨道';
    }
    const rate = this.media.frameRate.length > 0 ? ` · ${this.media.frameRate} fps` : '';
    const codec = this.media.videoCodec.length > 0 ? this.media.videoCodec : '未知编码';
    const hdr = this.media.isHdr ? ' · HDR' : '';
    return `${codec} · ${this.media.width}×${this.media.height}${rate}${hdr}`;
  }

  private audioSummary(): string {
    if (!this.media.hasAudio) {
      return '无音频轨道';
    }
    const codec = this.media.audioCodec.length > 0 ? this.media.audioCodec : '未知编码';
    const rate = this.media.sampleRate > 0 ? ` · ${this.media.sampleRate} Hz` : '';
    const channels = this.media.channels > 0 ? ` · ${this.media.channels} 声道` : '';
    return `${codec}${rate}${channels}`;
  }

  private activeVideoCodec(): string {
    return this.videoCodecValues[this.videoIndex];
  }

  private isHardwareSelected(): boolean {
    const codec = this.activeVideoCodec();
    return codec === 'h264_ohcodec' || codec === 'hevc_ohcodec' || codec === 'hevc_ohcodec_10';
  }

  private isHardwareDecodeInputSupported(): boolean {
    const codec = this.media.videoCodec.toUpperCase();
    return codec.includes('264') || codec.includes('AVC') ||
      codec.includes('265') || codec.includes('HEVC') ||
      codec.includes('VVC') || codec.includes('H266') || codec.includes('266');
  }

  private decodeOptionLabels(): string[] {
    return this.isHardwareDecodeInputSupported() ? this.decodeOptions : ['自动软解'];
  }

  private isVvcInput(): boolean {
    const codec = this.media.videoCodec.toUpperCase();
    return codec.includes('VVC') || codec.includes('H266') || codec.includes('266');
  }

  private isVideoCopy(): boolean {
    return this.activeVideoCodec() === 'copy';
  }

  private isCrfCodec(): boolean {
    const codec = this.activeVideoCodec();
    return codec === 'libx264' || codec === 'libx265' || codec === 'libaom-av1';
  }

  private isLegacyCodec(): boolean {
    const codec = this.activeVideoCodec();
    return codec === 'mpeg4' || codec === 'mpeg2video' || codec === 'mpeg1video' || codec === 'mjpeg';
  }

  private maxCrf(): number {
    return this.activeVideoCodec() === 'libaom-av1' ? 63 : 51;
  }

  private isAudioOnlyMode(): boolean {
    return this.media.hasAudio && (this.audioOnly || !this.media.hasVideo);
  }

  private sourceAudioCodecValue(): string {
    const codec = this.media.audioCodec.toUpperCase();
    if (codec.includes('AAC')) return 'aac';
    if (codec.includes('MP3')) return 'libmp3lame';
    if (codec.includes('AC3') || codec.includes('AC-3')) return 'ac3';
    if (codec.includes('FLAC')) return 'flac';
    if (codec.includes('OPUS')) return 'libopus';
    if (codec.includes('PCM')) return 'pcm_s16le';
    return 'aac';
  }

  private extensionForAudioCodec(codec: string): string {
    switch (codec) {
      case 'libmp3lame': return 'mp3';
      case 'ac3': return 'ac3';
      case 'flac': return 'flac';
      case 'libopus': return 'opus';
      case 'pcm_s16le': return 'wav';
      default: return 'm4a';
    }
  }

  private sourceAudioExtension(): string {
    return this.extensionForAudioCodec(this.sourceAudioCodecValue());
  }

  private audioOnlyExtension(): string {
    const selected = this.selectedAudioCodec();
    if (selected === 'copy') {
      return this.sourceAudioExtension();
    }
    return this.extensionForAudioCodec(selected.length > 0 ? selected : this.sourceAudioCodecValue());
  }

  private effectiveAudioOnlyCodec(): string {
    const selected = this.selectedAudioCodec();
    if (selected === 'copy') {
      return 'copy';
    }
    return selected.length > 0 ? selected : this.sourceAudioCodecValue();
  }

  private currentExtension(): string {
    if (this.isAudioOnlyMode()) {
      return this.audioOnlyExtension();
    }
    if (this.media.hasVideo) {
      return this.videoContainerExts[this.outputIndex] ?? 'mp4';
    }
    return this.audioContainerExts[this.outputIndex] ?? 'm4a';
  }

  private isContainerCompatible(codec: string, ext: string): boolean {
    if (codec === 'copy') {
      return true;
    }
    switch (codec) {
      case 'libx264':
      case 'libx265':
      case 'h264_ohcodec':
      case 'hevc_ohcodec':
      case 'hevc_ohcodec_10':
        return ext === 'mp4' || ext === 'mkv' || ext === 'ts' || ext === 'mov';
      case 'libaom-av1':
        return ext === 'mp4' || ext === 'mkv' || ext === 'webm';
      case 'mpeg4':
        return ext === 'mp4' || ext === 'mkv' || ext === 'avi' || ext === 'mpg' || ext === 'ts';
      case 'mpeg2video':
        return ext === 'mpg' || ext === 'ts' || ext === 'mkv' || ext === 'avi';
      case 'mpeg1video':
        return ext === 'mpg' || ext === 'mkv' || ext === 'avi';
      case 'mjpeg':
        return ext === 'avi' || ext === 'mov' || ext === 'mkv';
      default:
        return true;
    }
  }

  private defaultContainerIndex(): number {
    const index = this.videoContainerExts.indexOf('mkv');
    return index >= 0 ? index : 0;
  }

  private ensureContainerForCodec(): void {
    const codec = this.activeVideoCodec();
    if (!this.isContainerCompatible(codec, this.currentExtension())) {
      this.outputIndex = this.defaultContainerIndex();
    }
  }

  private selectedAudioCodec(): string {
    return this.audioCodecValues[this.audioCodecIndex] ?? '';
  }

  private availableAudioCodecIndices(): number[] {
    if (this.isAudioOnlyMode()) {
      return [0, 1, 2, 3, 4, 5, 6, 7];
    }
    const ext = this.currentExtension();
    const copyOk = this.isSourceAudioCompatibleWithContainer(ext);
    switch (ext) {
      case 'mp4':
      case 'mov':
        return copyOk ? [0, 1, 2, 3] : [1, 2, 3];
      case 'mkv':
        return [0, 1, 2, 3, 4, 5, 6, 7];
      case 'webm':
        return copyOk ? [0, 1, 6] : [1, 6];
      case 'avi':
        return copyOk ? [0, 1, 3, 4, 7] : [1, 3, 4, 7];
      case 'mpg':
        return copyOk ? [0, 1, 3, 4] : [1, 3, 4];
      case 'ts':
        return copyOk ? [0, 1, 2, 3, 4] : [1, 2, 3, 4];
      default:
        return [0, 1, 2, 3, 4, 5, 6, 7];
    }
  }

  private filteredAudioCodecLabels(): string[] {
    return this.availableAudioCodecIndices().map((index: number) => this.audioCodecLabels[index]);
  }

  private filteredAudioCodecSelected(): number {
    const displayIndex = this.availableAudioCodecIndices().indexOf(this.audioCodecIndex);
    return displayIndex >= 0 ? displayIndex : 0;
  }

  private selectFilteredAudioCodec(displayIndex: number): void {
    const indices = this.availableAudioCodecIndices();
    if (displayIndex >= 0 && displayIndex < indices.length) {
      this.audioCodecIndex = indices[displayIndex];
      if ((this.videoAudioModes[this.audioIndex] ?? 'none') === 'none') {
        this.audioIndex = 0;
      }
    }
  }

  private ensureAudioCodecForContainer(): void {
    if (this.isAudioOnlyMode()) {
      return;
    }
    const indices = this.availableAudioCodecIndices();
    if (!indices.includes(this.audioCodecIndex)) {
      this.audioCodecIndex = indices.includes(1) ? 1 : indices[0];
    }
  }

  private isAudioCodecCompatible(codec: string, ext: string): boolean {
    if (codec.length === 0 || codec === 'copy') {
      return true;
    }
    switch (codec) {
      case 'aac':
        return ext === 'mp4' || ext === 'mov' || ext === 'mkv' || ext === 'ts';
      case 'libmp3lame':
        return ext === 'mp4' || ext === 'mov' || ext === 'mkv' || ext === 'avi'
          || ext === 'mpg' || ext === 'ts';
      case 'ac3':
        return ext === 'mp4' || ext === 'mov' || ext === 'mkv' || ext === 'avi'
          || ext === 'mpg' || ext === 'ts';
      case 'flac':
        return ext === 'mp4' || ext === 'mov' || ext === 'mkv';
      case 'libopus':
        return ext === 'mkv' || ext === 'webm';
      case 'pcm_s16le':
        return ext === 'mov' || ext === 'mkv' || ext === 'avi';
      default:
        return true;
    }
  }

  private isAudioReencode(): boolean {
    const mode = this.videoAudioModes[this.audioIndex] ?? 'none';
    return this.media.hasVideo && this.media.hasAudio &&
      this.selectedAudioCodec() !== 'copy' && mode !== 'none';
  }

  private isHardwareResolutionTooLarge(): boolean {
    if (!this.isHardwareSelected() || !this.media.hasVideo) {
      return false;
    }
    const targetHeight = this.scaleHeights[this.resolutionIndex];
    let outWidth = this.media.width;
    let outHeight = this.media.height;
    if (targetHeight > 0 && outHeight > targetHeight && this.media.height > 0) {
      outHeight = targetHeight;
      outWidth = Math.round(outWidth * targetHeight / this.media.height);
    }
    return outWidth > 4096 || outHeight > 4096;
  }

  private isAudioCopyMode(): boolean {
    return this.media.hasVideo && this.media.hasAudio &&
      this.selectedAudioCodec() === 'copy';
  }

  private isSourceAudioCompatibleWithContainer(ext: string): boolean {
    const codec = this.media.audioCodec.toUpperCase();
    switch (ext) {
      case 'mp4':
      case 'mov':
        return codec.includes('AAC') || codec.includes('MP3') || codec.includes('ALAC');
      case 'mkv':
        return true;
      case 'webm':
        return codec.includes('OPUS') || codec.includes('VORBIS');
      case 'avi':
        return codec.includes('MP3') || codec.includes('AC3') || codec.includes('PCM');
      case 'mpg':
        return codec.includes('MP3') || codec.includes('AC3') || codec.includes('MP2');
      case 'ts':
        return codec.includes('AAC') || codec.includes('MP3') || codec.includes('AC3') ||
          codec.includes('MP2');
      default:
        return true;
    }
  }

  private configurationWarning(): string {
    if (!this.hasMedia || this.isAudioOnlyMode()) {
      return '';
    }
    const codec = this.activeVideoCodec();
    if (codec !== 'copy' && !this.isContainerCompatible(codec, this.currentExtension())) {
      return '当前视频编码与封装不兼容，请选择 MKV（通用）或其他兼容格式。';
    }
    if (this.isHardwareResolutionTooLarge()) {
      return 'OH 硬编最大支持 4096×4096；8K 输入请选择 4K 或更低分辨率，或改用软编/仅换封装。';
    }
    if (this.isAudioReencode()) {
      const audioCodec = this.selectedAudioCodec();
      if (audioCodec.length > 0 && !this.isAudioCodecCompatible(audioCodec, this.currentExtension())) {
        return '当前音频编码与封装不兼容，请选择 MKV（通用）或其他兼容格式。';
      }
    }
    if (this.isAudioCopyMode() && !this.isSourceAudioCompatibleWithContainer(this.currentExtension())) {
      return '源音频编码与当前封装不兼容，请改为 AAC/MP3 等音频编码，或选择 MKV。';
    }
    return '';
  }

  private isConfigurationValid(): boolean {
    if (!this.hasMedia) {
      return false;
    }
    if (this.isAudioOnlyMode()) {
      return this.media.hasAudio;
    }
    if (!this.media.hasVideo) {
      return true;
    }
    if (!this.isContainerCompatible(this.activeVideoCodec(), this.currentExtension())) {
      return false;
    }
    if (this.isHardwareResolutionTooLarge()) {
      return false;
    }
    if (this.isAudioReencode()) {
      const audioCodec = this.selectedAudioCodec();
      if (audioCodec.length > 0 && !this.isAudioCodecCompatible(audioCodec, this.currentExtension())) {
        return false;
      }
    }
    if (this.isAudioCopyMode() && !this.isSourceAudioCompatibleWithContainer(this.currentExtension())) {
      return false;
    }
    return true;
  }

  private buildSettings(ext: string): TranscodeSettings {
    const settings = new TranscodeSettings();
    if (this.isAudioOnlyMode()) {
      settings.hasVideo = false;
      settings.hasAudio = this.media.hasAudio;
      settings.outputFormat = ext;
      settings.audioMode = this.audioOnlyBitrateModes[this.audioOnlyBitrateIndex] ?? 'auto';
      settings.audioCodec = this.effectiveAudioOnlyCodec();
      settings.audioBitRate = this.media.audioBitRate;
      settings.hdr = false;
      return settings;
    }
    settings.hasVideo = this.media.hasVideo;
    settings.hasAudio = this.media.hasAudio;
    settings.outputFormat = ext;
    settings.crf = this.crf;
    settings.legacyQuality = this.legacyQuality;
    settings.hardwareCq = this.hwCq;
    settings.hdr = this.media.isHdr;
    if (this.media.hasVideo) {
      settings.videoCodec = this.activeVideoCodec();
      settings.tenBitMode = this.tenBitModeValues[this.tenBitModeIndex] ?? 'p010';
      if (settings.tenBitMode === 'surface') {
        const tenBitSource = this.media.pixFmt.toLowerCase().includes('10') ||
          this.media.pixFmt.toLowerCase().includes('p010');
        if (!tenBitSource || !this.isHardwareDecodeInputSupported() ||
          this.scaleHeights[this.resolutionIndex] > 0) {
          settings.tenBitMode = 'p010';
          this.appendLog('Surface 模式需要硬解 + 10-bit 源，已回退 P010。');
        }
      }
      settings.inputVideoCodec = this.media.videoCodec;
      settings.hardwareDecode = (this.decodeIndex === 1 || settings.tenBitMode === 'surface') &&
        this.isHardwareDecodeInputSupported();
      settings.inputWidth = this.media.width;
      settings.inputHeight = this.media.height;
      const targetHeight = this.scaleHeights[this.resolutionIndex];
      settings.scaleHeight = targetHeight > 0 && this.media.height > targetHeight ? targetHeight : 0;
      settings.audioMode = this.media.hasAudio ? this.videoAudioModes[this.audioIndex] : 'none';
      settings.audioCodec = this.media.hasAudio ? this.selectedAudioCodec() : '';
      settings.audioBitRate = this.media.audioBitRate;
      settings.frameRate = this.isVideoCopy() ? '' : this.frameRateValues[this.frameRateIndex];
    } else {
      settings.videoCodec = 'copy';
      settings.audioMode = this.audioQualities[this.qualityIndex];
      settings.audioCodec = '';
      settings.frameRate = '';
    }
    return settings;
  }

  private appendLog(line: string): void {
    const next = `${this.logs}${line}\n`;
    this.logs = next.length > 16000 ? next.substring(next.length - 16000) : next;
  }

  private clearLogs(): void {
    this.logs = '';
  }

  private async copyLogs(): Promise<void> {
    if (this.logs.length === 0) {
      this.toast('没有可复制的日志');
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.logs);
      await pasteboard.getSystemPasteboard().setData(data);
      this.toast('日志已复制');
    } catch (err) {
      this.toast('复制日志失败');
    }
  }

  private async exportLogs(): Promise<void> {
    if (this.logs.length === 0) {
      this.toast('没有可导出的日志');
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const path = `${context.cacheDir}/ffmpegbox_log_${Date.now()}.txt`;
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, this.logs);
      fs.closeSync(file);
      const picked = await FileService.pickSave(context, 'FFmpegBox_log.txt', ['文档|.txt']);
      if (picked === undefined) {
        this.toast('已取消导出');
        FileService.cleanup([path]);
        return;
      }
      await FileService.copySandboxToUri(path, picked);
      FileService.cleanup([path]);
      this.toast('日志已导出');
    } catch (err) {
      FileService.cleanup([path]);
      this.toast('导出日志失败');
    }
  }

  private toast(message: string): void {
    promptAction.showToast({ message: message, duration: 2200 });
  }

  private friendlyError(err: Error): string {
    const message = err.message ?? '未知错误';
    const lower = message.toLowerCase();
    if (this.isHardwareSelected() && lower.includes('invalid argument')) {
      return '硬件编码器拒绝当前参数（分辨率/帧率超出能力，OH 硬编上限约 4096×4096）。请选择 4K 或更低分辨率、降低帧率，或改用软编。';
    }
    if (lower.includes('surface')) {
      return `Surface 零拷贝模式启动失败。\n${message}`;
    }
    if (lower.includes('encoder configure failed') || lower.includes('encode init')) {
      return `硬件编码器不支持当前参数组合。\n${message}`;
    }
    if (lower.includes('ohcodec') || lower.includes('h264_oh') || lower.includes('hevc_oh') || lower.includes('vvc_oh') || lower.includes('h266')) {
      return `硬件编解码器调用失败。\n${message}`;
    }
    if (lower.includes('no such file') || lower.includes('not found')) {
      return `文件或编码器不存在。\n${message}`;
    }
    if (lower.includes('cancel') || lower.includes('abort')) {
      return '任务已取消。';
    }
    return message;
  }

  async pickMedia(): Promise<void> {
    if (this.running) {
      return;
    }
    let destPath = '';
    this.importCancelled = false;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const picked: PickedFile | undefined = await FileService.pickInput(context);
      if (picked === undefined) {
        return;
      }
      this.importing = true;
      this.running = true;
      this.progress = 0;
      this.statusText = '正在导入文件...';
      this.appendLog(`开始导入: ${picked.name}`);
      destPath = FileService.makeSandboxInputPath(context, picked.name);
      await FileService.copyUriToSandbox(picked.uri, destPath, (progress) => {
        if (progress.total > 0) {
          this.progress = Math.min(99, Math.round(progress.copied * 100 / progress.total));
          this.statusText = `正在导入 ${this.progress}%`;
        }
      }, () => this.importCancelled);
      this.statusText = '正在解析媒体信息...';
      this.progress = 99;
      const size = FileService.getFileSize(destPath);
      const info = await TranscodeService.probe(destPath, picked.name, size);

      const oldPath = this.inputSandboxPath;
      this.discardPendingSave();
      this.media = info;
      this.hasMedia = true;
      this.inputSandboxPath = destPath;
      this.outputIndex = 0;
      this.videoIndex = 0;
      this.tenBitModeIndex = 0;
      this.decodeIndex = 0;
      this.appendLog(`源视频: ${info.videoCodec} ${info.videoProfile} ${info.width}x${info.height} ${info.pixFmt} ${info.frameRate}fps`);
      if (!this.isHardwareDecodeInputSupported()) {
        this.appendLog('当前输入不支持硬件解码，已使用软件解码。');
      }
      this.crf = 28;
      this.legacyQuality = 4;
      this.hwCq = 28;
      this.resolutionIndex = 0;
      this.audioIndex = 0;
      this.audioCodecIndex = 0;
      this.frameRateIndex = 0;
      this.audioOnly = false;
      this.audioOnlyBitrateIndex = 0;
      this.qualityIndex = 2;
      if (this.media.isHdr) {
        const tenBitIndex = this.videoOptions.indexOf('H.265 硬编 10-bit');
        if (tenBitIndex >= 0) {
          this.videoIndex = tenBitIndex;
        }
        this.appendLog('检测到 HDR：默认使用 H.265 10-bit 硬编以保留 HDR。');
      }
      this.progress = 0;
      this.lastOutputName = '';
      this.statusText = '准备就绪';
      this.appendLog(`导入完成: ${picked.name} (${formatBytes(size)})`);
      if (oldPath.length > 0 && oldPath !== destPath) {
        FileService.cleanup([oldPath]);
      }
    } catch (err) {
      if (this.importCancelled) {
        this.statusText = '已取消导入';
        this.appendLog('导入已取消');
        this.toast('已取消导入');
      } else {
        const error = err as Error;
        const message = this.friendlyError(error);
        this.statusText = '导入失败';
        this.appendLog(`[错误] ${message}`);
        this.toast(message);
      }
      if (destPath.length > 0) {
        FileService.cleanup([destPath]);
      }
    } finally {
      this.importing = false;
      this.importCancelled = false;
      this.running = false;
    }
  }

  async generateTestClip(): Promise<void> {
    if (this.running) {
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const path = FileService.makeSandboxOutputPath(context, 'mp4');
    this.running = true;
    this.progress = 0;
    this.statusText = '正在生成 5 秒测试片段...';
    this.appendLog('> 生成测试片段: testsrc2 + sine, 640x360, 5s');
    try {
      await TranscodeService.generateTestClip(path, (line: string) => this.appendLog(line));
      const size = FileService.getFileSize(path);
      const info = await TranscodeService.probe(path, 'testclip.mp4', size);
      const oldPath = this.inputSandboxPath;
      this.discardPendingSave();
      this.media = info;
      this.hasMedia = true;
      this.inputSandboxPath = path;
      this.outputIndex = 0;
      this.videoIndex = 0;
      this.tenBitModeIndex = 0;
      this.decodeIndex = 0;
      this.appendLog(`源视频: ${info.videoCodec} ${info.videoProfile} ${info.width}x${info.height} ${info.pixFmt} ${info.frameRate}fps`);
      if (!this.isHardwareDecodeInputSupported()) {
        this.appendLog('当前输入不支持硬件解码，已使用软件解码。');
      }
      this.crf = 28;
      this.legacyQuality = 4;
      this.hwCq = 28;
      this.resolutionIndex = 0;
      this.audioIndex = 0;
      this.audioCodecIndex = 0;
      this.frameRateIndex = 0;
      this.audioOnly = false;
      this.audioOnlyBitrateIndex = 0;
      this.qualityIndex = 2;
      this.progress = 100;
      this.statusText = '测试片段已生成，可以直接开始转码';
      this.appendLog(`测试片段已生成: ${formatBytes(size)}`);
      if (oldPath.length > 0 && oldPath !== path) {
        FileService.cleanup([oldPath]);
      }
      this.toast('测试片段已生成');
    } catch (err) {
      const message = this.friendlyError(err as Error);
      this.statusText = '生成测试片段失败';
      this.appendLog(`[错误] ${message}`);
      this.toast(message);
      FileService.cleanup([path]);
    } finally {
      this.running = false;
    }
  }

  async startTranscode(): Promise<void> {
    if (this.running || !this.hasMedia) {
      return;
    }
    this.discardPendingSave();
    const context = getContext(this) as common.UIAbilityContext;
    const ext = this.currentExtension();
    const defaultName = FileService.makeOutputName(this.media.fileName, ext);
    const sandboxOutput = FileService.makeSandboxOutputPath(context, ext);
    const settings = this.buildSettings(ext);
    let encodeOutput = sandboxOutput;
    let encodeSettings = settings;
    if (!this.isAudioOnlyMode() && this.isHardwareSelected() && (ext === 'mkv' || ext === 'mp4' || ext === 'mov')) {
      encodeOutput = FileService.makeSandboxOutputPath(context, 'mp4');
      encodeSettings = this.buildSettings('mp4');
      encodeSettings.audioMode = 'none';
      encodeSettings.audioCodec = '';
    }
    const command = TranscodeService.buildCommand(this.inputSandboxPath, encodeOutput, encodeSettings);
    const durationMs = this.media.durationMs;
    const controller = new FFAbortController();
    this.abortController = controller;
    this.running = true;
    this.progress = 0;
    this.lastOutputName = '';
    this.statusText = '正在转码...';
    this.appendLog('$ ' + command.join(' '));
    if (settings.hasVideo) {
      this.appendLog(`模式: ${settings.hardwareDecode ? '硬件解码' : '软件解码'} + ${settings.videoCodec} | 源 ${this.media.videoCodec} ${this.media.pixFmt} ${this.media.width}x${this.media.height}`);
    }

    let keepOutput = false;
    try {
      await TranscodeService.run(command, durationMs, controller, (progress: TranscodeProgress) => {
        if (progress.percent >= 0) {
          this.progress = progress.percent;
        }
        const parts: string[] = [];
        parts.push(progress.percent >= 0 ? `正在转码 ${progress.percent}%` : '正在转码...');
        if (progress.fps > 0) {
          parts.push(`${progress.fps.toFixed(1)} fps`);
        }
        if (progress.speed > 0) {
          parts.push(`${progress.speed.toFixed(2)}x`);
        }
        this.statusText = parts.join(' · ');
      }, (line: string) => {
        this.appendLog(line);
      });

      if (encodeOutput !== sandboxOutput) {
        this.statusText = `正在重新封装 ${ext.toUpperCase()}...`;
        this.progress = 99;
        const remuxCommand = TranscodeService.buildRemuxCommand(
          encodeOutput, this.inputSandboxPath, sandboxOutput, settings);
        this.appendLog('$ ' + remuxCommand.join(' '));
        await TranscodeService.run(remuxCommand, 0, controller, (progress: TranscodeProgress) => {
          this.progress = 99;
        }, (line: string) => this.appendLog(line));
      }

      this.pendingSavePath = sandboxOutput;
      this.pendingSaveExt = ext;
      this.pendingSaveName = defaultName;
      this.pendingSaveKind = this.isAudioOnlyMode() ? '音频' : '视频';
      this.hasPendingSave = true;

      this.statusText = '转码完成，请选择保存位置...';
      this.progress = 99;
      let outputUri = '';
      try {
        const picked = await FileService.pickSave(context, defaultName,
          [`${this.pendingSaveKind}|.${ext}`]);
        if (picked === undefined) {
          this.progress = 100;
          this.statusText = '转码完成，已保留结果，可点击“保存”重新选择位置';
          this.appendLog('转码完成，已保留结果，可点击“保存”重新选择位置。');
          keepOutput = true;
          return;
        }
        outputUri = picked;
      } catch (err) {
        const message = this.friendlyError(err as Error);
        this.progress = 100;
        this.statusText = '保存位置选择失败，结果已保留，可点击“保存”重试';
        this.appendLog(`[错误] 无法选择输出位置: ${message}（结果已保留）`);
        this.toast('结果已保留，可点击保存重试');
        keepOutput = true;
        return;
      }

      this.statusText = '正在保存到目标位置...';
      try {
        await FileService.copySandboxToUri(sandboxOutput, outputUri, (progress) => {
          if (progress.total > 0) {
            const pct = Math.round(progress.copied * 100 / progress.total);
            this.statusText = `正在写入文件 ${pct}%`;
          }
        });
      } catch (err) {
        const message = this.friendlyError(err as Error);
        this.progress = 100;
        this.statusText = '保存失败，结果已保留，可点击“保存”重试';
        this.appendLog(`[错误] 保存失败: ${message}（结果已保留）`);
        this.toast('保存失败，结果已保留');
        keepOutput = true;
        return;
      }

      this.hasPendingSave = false;
      this.pendingSavePath = '';
      this.pendingSaveExt = '';
      this.pendingSaveName = '';
      this.progress = 100;
      this.statusText = '转码完成';
      this.lastOutputName = defaultName;
      this.appendLog(`完成: ${defaultName}`);
      this.toast('转码完成');
    } catch (err) {
      const error = err as Error;
      if (controller.signal.aborted) {
        this.statusText = '任务已取消';
        this.appendLog('任务已取消');
      } else {
        let message = this.friendlyError(error);
        const logText = this.logs.toLowerCase();
        const lowerMessage = message.toLowerCase();
        if ((lowerMessage.includes('generic error') || lowerMessage.includes('external library')) &&
          (logText.includes('failed to get hardware codec') ||
            logText.includes('h264_ohcodec') || logText.includes('hevc_ohcodec') || logText.includes('vvc_ohcodec'))) {
          message = '硬件编码器在当前设备不可用（H.266 硬解需麒麟 9020+/API 26）。';
        }
        this.statusText = '转码失败';
        this.appendLog(`[错误] ${message}`);
        this.toast(message);
      }
    } finally {
      this.running = false;
      this.abortController = undefined;
      const temps: string[] = [];
      if (encodeOutput !== sandboxOutput) {
        temps.push(encodeOutput);
      }
      if (!keepOutput) {
        temps.push(sandboxOutput);
      }
      FileService.cleanup(temps);
    }
  }

  private discardPendingSave(): void {
    if (this.pendingSavePath.length > 0) {
      FileService.cleanup([this.pendingSavePath]);
    }
    this.pendingSavePath = '';
    this.pendingSaveExt = '';
    this.pendingSaveName = '';
    this.pendingSaveKind = '视频';
    this.hasPendingSave = false;
  }

  async savePendingOutput(): Promise<void> {
    if (this.running || !this.hasPendingSave || this.pendingSavePath.length === 0) {
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const path = this.pendingSavePath;
    const name = this.pendingSaveName;
    const ext = this.pendingSaveExt;
    const kind = this.pendingSaveKind;
    this.running = true;
    this.statusText = '请选择保存位置...';
    try {
      const picked = await FileService.pickSave(context, name, [`${kind}|.${ext}`]);
      if (picked === undefined) {
        this.statusText = '已取消保存，结果仍保留';
        return;
      }
      this.statusText = '正在保存到目标位置...';
      await FileService.copySandboxToUri(path, picked, (progress) => {
        if (progress.total > 0) {
          const pct = Math.round(progress.copied * 100 / progress.total);
          this.statusText = `正在写入文件 ${pct}%`;
        }
      });
      FileService.cleanup([path]);
      this.pendingSavePath = '';
      this.pendingSaveExt = '';
      this.pendingSaveName = '';
      this.hasPendingSave = false;
      this.progress = 100;
      this.lastOutputName = name;
      this.statusText = '转码完成';
      this.appendLog(`完成: ${name}`);
      this.toast('保存完成');
    } catch (err) {
      const message = this.friendlyError(err as Error);
      this.statusText = '保存失败，结果已保留，可重试';
      this.appendLog(`[错误] 保存失败: ${message}`);
      this.toast('保存失败，结果已保留');
    } finally {
      this.running = false;
    }
  }

  cancelTranscode(): void {
    if (this.abortController !== undefined) {
      this.statusText = '正在取消...';
      this.abortController.abort(new Error('用户取消'));
    } else if (this.importing) {
      this.importCancelled = true;
      this.statusText = '正在取消导入...';
    }
  }

  async showEncoders(): Promise<void> {
    if (this.running) {
      this.toast('当前有任务正在执行');
      return;
    }
    this.running = true;
    this.progress = 0;
    this.statusText = '正在读取编码器列表...';
    this.appendLog('> ffmpeg -hide_banner -encoders');
    try {
      await TranscodeService.listEncoders((line: string) => this.appendLog(line));
      this.statusText = '编码器列表已输出到日志';
    } catch (err) {
      const message = this.friendlyError(err as Error);
      this.statusText = '读取编码器失败';
      this.appendLog(`[错误] ${message}`);
      this.toast(message);
    } finally {
      this.running = false;
    }
  }
}