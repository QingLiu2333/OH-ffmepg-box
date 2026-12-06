import { common, Want } from '@kit.AbilityKit';
import { promptAction, window } from '@kit.ArkUI';
import { FFAbortController } from '@sj/ffmpeg';
import { MediaInfo, formatBytes, formatDuration } from '../model/MediaModels';
import { CopyProgress, FileService, OutputFolder, PickedFile } from '../service/FileService';
import { TranscodeProgress, TranscodeService, TranscodeSettings } from '../service/TranscodeService';
import { SmokeResult, SmokeTestService } from '../service/SmokeTestService';
import ohcaps from 'libohcaps.so';
import { deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { hidebug } from '@kit.PerformanceAnalysisKit';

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

class BatchItem {
  id: number = 0;
  uri: string = '';
  name: string = '';
  status: string = '等待';
  progress: number = 0;
  message: string = '';
  outputFolder: string = '';
}

class BatchOutput {
  itemId: number = 0;
  path: string = '';
  name: string = '';
  ext: string = '';
  kind: string = '视频';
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
  @Prop compact: boolean = false;
  onSelect: (group: string, index: number) => void = (group: string, index: number) => {};

  build() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.options, (label: string, index: number) => {
        Text(label)
          .id(`chip_${this.group}_${index}`)
          .fontSize(this.compact ? 12 : 13)
          .fontColor(index === this.selectedIndex ? Color.White : '#344054')
          .backgroundColor(index === this.selectedIndex ? COLOR_PRIMARY : '#F2F4F7')
          .border({ width: 1, color: index === this.selectedIndex ? COLOR_PRIMARY : COLOR_BORDER })
          .height(32)
          .textAlign(TextAlign.Center)
          .padding({
            left: this.compact ? 8 : 12,
            right: this.compact ? 8 : 12
          })
          .borderRadius(18)
          .margin({ right: this.compact ? 6 : 8, bottom: 8 })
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
  @State videoChoice: string = 'hevc_ohcodec';
  @State softOtherCodec: string = 'mpeg4';
  @State tenBitModeIndex: number = 2;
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
  @State outputChoice: string = 'mp4';
  @State otherContainerExt: string = 'mpg';
  @State audioSampleRateIndex: number = 0;
  @State audioBitDepthIndex: number = 1;
  @State audioChannelIndex: number = 0;
  @State lastOutputName: string = '';
  @State hasPendingSave: boolean = false;
  private pendingSavePath: string = '';
  private pendingSaveExt: string = '';
  private pendingSaveName: string = '';
  private pendingSaveKind: string = '视频';
  @State hwCapLines: string[] = ['扫描中...', '扫描中...', '扫描中...', '扫描中...', '扫描中...'];
  @State h266DecodeSupported: boolean = false;
  @State windowWidthVp: number = 360;
  @State windowHeightVp: number = 780;
  @State safeAreaTopVp: number = 0;
  @State safeAreaBottomVp: number = 0;
  @State cpuUsage: number = -1;
  @State lastOutputFolderPath: string = '';
  private cpuTimer: number = -1;
  @State batchItems: BatchItem[] = [];
  @State batchRunning: boolean = false;
  @State batchSwitchOn: boolean = false;
  @State hintText: string = '';
  @State selectedBatchItemId: number = 0;
  private fullLogLines: string[] = [];
  @State hasPendingBatchSave: boolean = false;
  @State pendingBatchSaveCount: number = 0;
  private pendingBatchOutputs: BatchOutput[] = [];
  private batchSeq: number = 0;
  private lastBreakpoint: number = -1;
  private appWindow: window.Window | undefined = undefined;
  private windowSizeListener: ((size: window.Size) => void) | undefined = undefined;

  private abortController: FFAbortController | undefined = undefined;
  private importCancelled: boolean = false;
  private importing: boolean = false;
  private softRowLabels: string[] = ['软编 H.265', '软编 H.264', '软编 AV1'];
  private softRowCodecs: string[] = ['libx265', 'libx264', 'libaom-av1'];
  private hardRowLabels: string[] = ['硬编 H.265', '硬编 H.264'];
  private hardRowCodecs: string[] = ['hevc_ohcodec', 'h264_ohcodec'];
  private softOtherLabels: string[] = ['MPEG-4', 'MPEG-2', 'MPEG-1', 'MJPEG', 'RM (RealVideo 2)', '仅换封装'];
  private softOtherCodecs: string[] = ['mpeg4', 'mpeg2video', 'mpeg1video', 'mjpeg', 'rv20', 'copy'];
  private decodeOptions: string[] = ['自动软解', '硬件解码'];
  private baseContainerCodes: string[] = ['mp4', 'mkv', 'avi'];
  private otherContainerCodes: string[] = ['mpg', 'ts', 'mov', 'webm', 'rm'];
  private audioContainers: string[] = ['M4A', 'MP3', 'FLAC', 'WAV', 'OGG'];
  private audioContainerExts: string[] = ['m4a', 'mp3', 'flac', 'wav', 'ogg'];
  private qualityOptions: string[] = ['320k', '192k', '128k', '96k'];
  private resolutionOptions: string[] = ['原始', '4K', '1080p', '720p', '480p'];
  private scaleHeights: number[] = [0, 2160, 1080, 720, 480];
  private audioOptions: string[] = ['源码率', '320k', '192k', '128k', '96k', '静音'];
  private videoAudioModes: string[] = ['auto', '320k', '192k', '128k', '96k', 'none'];
  private audioQualities: string[] = ['320k', '192k', '128k', '96k'];
  private audioOnlyBitrateOptions: string[] = ['源码率', '320k', '192k', '128k', '96k'];
  private audioOnlyBitrateModes: string[] = ['auto', '320k', '192k', '128k', '96k'];
  private audioCodecLabels: string[] = ['复制流', '自动', 'AAC', 'MP3', 'AC-3', 'FLAC', 'Opus', 'PCM/WAV', 'APE', 'OAC'];
  private audioCodecValues: string[] = ['copy', '', 'aac', 'libmp3lame', 'ac3', 'flac', 'libopus', 'pcm_s16le', 'ape', 'oac'];
  private audioSampleRateLabels: string[] = ['44.1k', '48k', '96k', '192k'];
  private audioSampleRateValues: number[] = [44100, 48000, 96000, 192000];
  private audioBitDepthLabels: string[] = ['8bit', '16bit', '24bit'];
  private audioBitDepthValues: number[] = [8, 16, 24];
  private audioChannelLabels: string[] = ['双通道', '左声道', '右声道', '混合左声道', '混合右声道', '混合双声道'];
  private audioChannelModes: string[] = ['stereo', 'left', 'right', 'mix_left', 'mix_right', 'mix_both'];
  private tenBitModeOptions: string[] = ['P010 高精度（推荐）', 'NV12 兼容（旧）', 'Surface 零拷贝（实验）'];
  private tenBitModeValues: string[] = ['p010', 'legacy', 'surface'];
  private frameRateOptions: string[] = ['原始帧率', '24', '25', '29.97', '30', '59.94', '60'];
  private frameRateValues: string[] = ['', '24', '25', '30000/1001', '30', '60000/1001', '60'];

  aboutToAppear(): void {
    this.appendLog('OH ffmpeg box 启动 · 引擎 FFmpeg 8.0.1');
    this.appendLog('全格式软解；H.264/H.265/AV1 强制 CRF；OH 硬编 VBR（-cq 调节）。');
    this.scanHardwareCapabilities();
    this.setupResponsiveWindow();
    this.startCpuMonitor();
    if (this.consumeSmokeTestFlag('smoke-run.flag')) {
      setTimeout(() => {
        this.runSmokeTest();
      }, 800);
    }
  }

  private consumeSmokeTestFlag(fileName: string): boolean {
    const context = getContext(this) as common.UIAbilityContext;
    const path = `${context.filesDir}/${fileName}`;
    try {
      fs.accessSync(path);
      fs.unlinkSync(path);
      return true;
    } catch (err) {
      return false;
    }
  }

  private async runSmokeTest(): Promise<void> {
    if (this.running) {
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    this.running = true;
    this.progress = 0;
    this.statusText = '软编组合冒烟测试准备中...';
    this.appendLog('开始软编组合冒烟测试：全部软编 × 支持容器 × 支持音频编码。');
    try {
      const result: SmokeResult = await SmokeTestService.run(context,
        (line: string) => this.appendLog(line),
        (done: number, total: number, label: string) => {
          this.progress = total > 0 ? Math.round(done * 100 / total) : 0;
          this.statusText = `冒烟测试 ${done}/${total} · ${label}`;
        });
      this.progress = 100;
      this.statusText = `软编冒烟测试完成：通过 ${result.passed}/${result.total}，失败 ${result.failed}`;
      this.appendLog(this.statusText);
      this.appendLog(`结果文件: ${result.resultPath}`);
      this.toast(`冒烟测试完成：失败 ${result.failed}`);
    } catch (err) {
      const message = (err as Error).message ?? '未知错误';
      this.statusText = '软编冒烟测试失败';
      this.appendLog(`[错误] 冒烟测试失败: ${message}`);
      this.toast('冒烟测试失败');
    } finally {
      this.running = false;
    }
  }

  aboutToDisappear(): void {
    this.stopCpuMonitor();
    if (this.appWindow !== undefined && this.windowSizeListener !== undefined) {
      try {
        this.appWindow.off('windowSizeChange', this.windowSizeListener);
      } catch (err) {
      }
    }
    this.appWindow = undefined;
    this.windowSizeListener = undefined;
  }

  private setupResponsiveWindow(): void {
    try {
      window.getLastWindow(getContext(this) as common.UIAbilityContext).then((win: window.Window) => {
        this.appWindow = win;
        try {
          const rect = win.getWindowProperties().windowRect;
          this.updateWindowSize(rect.width, rect.height);
          this.updateSafeArea(win);
        } catch (err) {
        }
        this.windowSizeListener = (size: window.Size) => {
          this.updateWindowSize(size.width, size.height);
          this.updateSafeArea(win);
        };
        win.on('windowSizeChange', this.windowSizeListener);
      }).catch((err: Error) => {
        this.appendLog(`窗口尺寸监听失败: ${err.message}`);
      });
    } catch (err) {
    }
  }

  private startCpuMonitor(): void {
    this.updateCpuUsage();
    if (this.cpuTimer < 0) {
      this.cpuTimer = setInterval(() => {
        this.updateCpuUsage();
      }, 2000);
    }
  }

  private stopCpuMonitor(): void {
    if (this.cpuTimer >= 0) {
      clearInterval(this.cpuTimer);
      this.cpuTimer = -1;
    }
  }

  private updateCpuUsage(): void {
    try {
      const usage = hidebug.getSystemCpuUsage();
      this.cpuUsage = Math.max(0, Math.min(100, Math.round(usage * 100)));
    } catch (err) {
      this.cpuUsage = -1;
    }
  }

  private updateSafeArea(win: window.Window): void {
    try {
      const avoid = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      this.safeAreaTopVp = px2vp(avoid.topRect.height);
      this.safeAreaBottomVp = px2vp(avoid.bottomRect.height);
    } catch (err) {
    }
  }

  private updateWindowSize(widthPx: number, heightPx: number): void {
    const widthVp = px2vp(widthPx);
    const heightVp = px2vp(heightPx);
    if (widthVp > 0) {
      this.windowWidthVp = widthVp;
    }
    if (heightVp > 0) {
      this.windowHeightVp = heightVp;
    }
    const breakpoint = this.windowWidthVp >= 900 ? 3 : (this.windowWidthVp >= 660 ? 2 : 1);
    if (breakpoint !== this.lastBreakpoint) {
      this.lastBreakpoint = breakpoint;
      this.appendLog(`窗口 ${Math.round(this.windowWidthVp)}x${Math.round(this.windowHeightVp)}vp · ${breakpoint} 列布局`);
    }
  }

  private useTwoColumnLayout(): boolean {
    return this.windowWidthVp >= 660;
  }

  private isDesktopLayout(): boolean {
    const isTabletOrPc = deviceInfo.deviceType === 'tablet' || deviceInfo.deviceType === '2in1';
    return this.windowWidthVp >= 900 || (isTabletOrPc && this.windowWidthVp >= 800);
  }

  private desktopSidebarWidth(): number {
    if (this.windowWidthVp >= 1200) {
      return 320;
    }
    return this.windowWidthVp >= 900 ? 300 : 240;
  }

  private desktopLogWidth(): number {
    if (this.windowWidthVp >= 1200) {
      return 400;
    }
    return this.windowWidthVp >= 900 ? 300 : 240;
  }

  private showVideoParams(): boolean {
    return this.hasMedia && this.media.hasVideo && !this.isAudioOnlyMode();
  }

  private isLandscapeWindow(): boolean {
    return this.windowWidthVp > this.windowHeightVp;
  }

  private maxContentWidth(): number {
    return this.useTwoColumnLayout() ? 1440 : 800;
  }

  private logPaneHeight(): number {
    if (this.isDesktopLayout()) {
      return Math.max(140, this.windowHeightVp - 470);
    }
    if (!this.useTwoColumnLayout()) {
      return 190;
    }
    return Math.max(220, Math.min(560, this.windowHeightVp - 260));
  }

  private scanHardwareCapabilities(): void {
    try {
      const raw = ohcaps.getCodecCapabilities();
      console.info(`OHCAPS ${raw}`);
      const caps = JSON.parse(raw) as HardwareCapabilities;
      this.h266DecodeSupported = caps.h266Decode.supported;
      if (this.hasMedia && this.isVvcInput()) {
        this.decodeIndex = this.h266DecodeSupported ? 1 : 0;
      }
      this.hwCapLines = [
        this.formatCapabilityDetail(caps.h264Decode),
        this.formatCapabilityDetail(caps.h265Decode),
        this.formatCapabilityDetail(caps.h266Decode),
        this.formatCapabilityDetail(caps.h264Encode),
        this.formatCapabilityDetail(caps.h265Encode)
      ];
    } catch (err) {
      this.h266DecodeSupported = false;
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
      if (this.isDesktopLayout()) {
        this.desktopHeader()
        Row() {
          Scroll() {
            Column({ space: 0 }) {
              this.inputCard()
              this.hardwareCapCard()
            }
            .width('100%')
          }
          .width(this.desktopSidebarWidth())
          .height('100%')
          .backgroundColor('#FFFFFF')
          .border({ width: { right: 1 }, color: COLOR_BORDER })
          .scrollBar(BarState.Off)

          Scroll() {
            Column({ space: 0 }) {
              if (this.showVideoParams()) {
                this.videoParamsCard()
              }
              this.outputAudioCard()
            }
            .width('100%')
          }
          .layoutWeight(1)
          .height('100%')
          .backgroundColor('#FFFFFF')
          .scrollBar(BarState.Off)

          Column({ space: 0 }) {
            this.actionCard()
            if (this.logs.length > 0) {
              this.logCard()
            }
            this.aboutCard()
            this.footerNote()
          }
          .width(this.desktopLogWidth())
          .height('100%')
          .padding({ left: 8, right: 8, top: 8, bottom: 8 })
          .backgroundColor('#F7F8FA')
          .border({ width: { left: 1 }, color: COLOR_BORDER })
        }
        .layoutWeight(1)
        .width('100%')
        .alignItems(VerticalAlign.Top)
      } else {
        this.header()
        Scroll() {
          Row() {
            Column({ space: 12 }) {
              if (this.useTwoColumnLayout()) {
                Row({ space: 16 }) {
                  Column({ space: 12 }) {
                    this.inputCard()
                    if (this.showVideoParams()) {
                      this.videoParamsCard()
                    }
                  }
                  .layoutWeight(3)
                  .alignItems(HorizontalAlign.Start)

                  Column({ space: 12 }) {
                    this.hardwareCapCard()
                    this.outputAudioCard()
                    this.actionCard()
                    if (this.logs.length > 0) {
                      this.logCard()
                    }
                    this.aboutCard()
                    this.footerNote()
                  }
                  .layoutWeight(2)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              } else {
                Column({ space: 12 }) {
                  this.inputCard()
                  this.hardwareCapCard()
                  if (this.showVideoParams()) {
                    this.videoParamsCard()
                  }
                  this.outputAudioCard()
                  this.actionCard()
                  if (this.logs.length > 0) {
                    this.logCard()
                  }
                  this.aboutCard()
                  this.footerNote()
                }
                .width('100%')
              }
            }
            .width('100%')
            .constraintSize({ maxWidth: this.maxContentWidth() })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({
            left: this.useTwoColumnLayout() ? 24 : 16,
            right: this.useTwoColumnLayout() ? 24 : 16,
            bottom: 20
          })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .padding({ bottom: this.safeAreaBottomVp })
    .backgroundColor(COLOR_BG)
  }

  @Builder
  desktopHeader() {
    Row() {
      Row() {
        Text('OH ffmpeg box')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_TEXT)
        Text('转码工作台')
          .fontSize(12)
          .fontColor(COLOR_MUTED)
          .margin({ left: 8 })
        Text(this.statusText)
          .fontSize(11)
          .fontColor(COLOR_MUTED)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ left: 16 })
      }
      .layoutWeight(1)
      .alignItems(VerticalAlign.Center)

      Text(this.cpuUsage >= 0 ? `CPU ${this.cpuUsage}%` : 'CPU --')
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.cpuUsage >= 60 ? '#B54708' : COLOR_MUTED)
        .width(88)
        .height(28)
        .textAlign(TextAlign.Center)
        .backgroundColor('#F2F4F7')
        .borderRadius(14)

      Row() {
        if (this.running) {
          LoadingProgress().width(18).height(18)
          Text(`${this.progress}%`)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_PRIMARY)
            .margin({ left: 6 })
        }
        if (this.hintText.length > 0) {
          Text(this.hintText)
            .fontSize(11)
            .fontColor(COLOR_MUTED)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .textAlign(TextAlign.End)
            .margin({ left: 12 })
        }
        Text('GPL-3.0')
          .fontSize(10)
          .fontColor('#98A2B3')
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .border({ width: 1, color: COLOR_BORDER })
          .borderRadius(10)
          .margin({ left: 12 })
      }
      .layoutWeight(1)
      .justifyContent(FlexAlign.End)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(54 + this.safeAreaTopVp)
    .padding({ left: 16, right: 16, top: this.safeAreaTopVp })
    .backgroundColor('#FFFFFF')
    .border({ width: { bottom: 1 }, color: COLOR_BORDER })
  }

  @Builder
  footerNote() {
    Text('全格式软解 · 软编 CRF/q:v · 硬编 VBR · 输出由本机完成')
      .fontSize(10)
      .fontColor('#98A2B3')
      .width('100%')
      .textAlign(TextAlign.Center)
      .margin({ top: 4, bottom: 12 })
  }

  @Builder
  header() {
    Row() {
      Column() {
        Text('OH ffmpeg box')
          .fontSize(this.isLandscapeWindow() ? 22 : 26)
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
        LoadingProgress().width(20).height(20)
      }
      if (this.hintText.length > 0) {
        Text(this.hintText)
          .fontSize(10)
          .fontColor(COLOR_MUTED)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.End)
          .margin({ left: 10, right: 10 })
      }
      Text('GPL-3.0')
        .fontSize(10)
        .fontColor('#98A2B3')
        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
        .border({ width: 1, color: COLOR_BORDER })
        .borderRadius(10)
    }
    .width('100%')
    .constraintSize({ maxWidth: 1440 })
    .padding({
      left: this.useTwoColumnLayout() ? 24 : 20,
      right: this.useTwoColumnLayout() ? 24 : 20,
      top: (this.isLandscapeWindow() ? 10 : 18) + this.safeAreaTopVp,
      bottom: this.isLandscapeWindow() ? 8 : 12
    })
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
      this.cardTitle('1', '媒体与队列')

      if (!this.hasMedia) {
        Column() {
          Text('支持全格式探测：RMVB/RM、MJPEG、MPEG-1/2、WMV、FLV、MP4、MKV 等')
            .fontSize(13)
            .fontColor(COLOR_MUTED)
          Text('使用下方“添加文件/文件夹”导入；点击队列项即可查看并调整该视频参数。')
            .fontSize(11)
            .fontColor('#98A2B3')
            .margin({ top: 6 })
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
          }
          .width('100%')

          this.mediaDetails()
        }
        .width('100%')
      }

      this.batchCard()
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(this.isDesktopLayout() ? 14 : 16)
    .backgroundColor(this.isDesktopLayout() ? Color.Transparent : COLOR_CARD)
    .borderRadius(this.isDesktopLayout() ? 0 : 16)
    .border({
      width: this.isDesktopLayout() ? { bottom: 1 } : 0,
      color: COLOR_BORDER
    })
  }

  @Builder
  batchCard() {
    Column() {
      Row() {
        Text('批量队列')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_TEXT)
          .layoutWeight(1)
        Text(this.batchRunning ? `正在转换 ${this.progress}%` : `${this.batchItems.length} 个文件`)
          .fontSize(11)
          .fontColor(COLOR_MUTED)
          .margin({ right: 10 })
        Text('批量转换')
          .fontSize(11)
          .fontColor(this.batchSwitchOn ? COLOR_PRIMARY : COLOR_MUTED)
        Toggle({ type: ToggleType.Switch, isOn: this.batchRunning || this.batchSwitchOn })
          .selectedColor(COLOR_PRIMARY)
          .switchPointColor('#FFFFFF')
          .width(40)
          .height(24)
          .margin({ left: 6 })
          .enabled(this.batchRunning ||
            (!this.running && !this.hasPendingBatchSave && this.batchItems.length > 0))
          .onChange((isOn: boolean) => {
            if (this.batchRunning) {
              if (!isOn && this.abortController !== undefined) {
                this.abortController.abort(new Error('用户取消'));
              }
              return;
            }
            this.batchSwitchOn = isOn;
            this.hintText = isOn ? '批量转换：开启。点击开始按钮处理队列' : '批量转换：关闭。仅处理当前媒体';
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text('添加多个视频/音频或文件夹，按当前参数逐个转换。')
        .fontSize(11)
        .fontColor(COLOR_MUTED)
        .width('100%')
        .margin({ top: 4, bottom: 10 })

      Row({ space: 8 }) {
        Button('添加文件')
          .id('btn_batch_files')
          .fontSize(12)
          .fontColor(COLOR_PRIMARY)
          .backgroundColor('#EEF2FF')
          .height(32)
          .layoutWeight(1)
          .enabled(!this.batchRunning && !this.running)
          .onClick(() => {
            this.addBatchFiles();
          })
        Button('添加文件夹')
          .id('btn_batch_folder')
          .fontSize(12)
          .fontColor(COLOR_PRIMARY)
          .backgroundColor('#EEF2FF')
          .height(32)
          .layoutWeight(1)
          .enabled(!this.batchRunning && !this.running)
          .onClick(() => {
            this.addBatchFolder();
          })
        Button('清空')
          .id('btn_batch_clear')
          .fontSize(12)
          .fontColor('#475467')
          .backgroundColor('#F2F4F7')
          .height(32)
          .layoutWeight(1)
          .enabled(!this.batchRunning && this.batchItems.length > 0)
          .onClick(() => {
            this.clearBatchQueue();
          })
      }
      .width('100%')

      if (this.batchItems.length === 0) {
        Text('队列为空。可一次选择多个文件，或选择一个文件夹递归导入。')
          .fontSize(11)
          .fontColor('#98A2B3')
          .width('100%')
          .margin({ top: 10 })
      } else {
        Scroll() {
          Column({ space: 6 }) {
            ForEach(this.batchItems, (item: BatchItem, index: number) => {
              Row() {
                Text(`${index + 1}`)
                  .fontSize(11)
                  .fontColor(COLOR_MUTED)
                  .width(22)
                Column() {
                  Text(item.name)
                    .fontSize(12)
                    .fontColor(COLOR_TEXT)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(item.message.length > 0 ? `${item.status} · ${item.message}` : item.status)
                    .fontSize(10)
                    .fontColor(item.status === '失败' ? '#B54708' :
                      (item.status === '完成' ? '#027A48' : COLOR_MUTED))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ top: 2 })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(item.status === '完成' ? '100%' : `${item.progress}%`)
                  .fontSize(10)
                  .fontColor(COLOR_MUTED)
                  .width(40)
                  .textAlign(TextAlign.End)
                if (item.outputFolder.length > 0) {
                  Text('打开文件夹')
                    .fontSize(10)
                    .fontColor(COLOR_PRIMARY)
                    .margin({ left: 6 })
                    .onClick(() => {
                      this.openOutputFolder(item.outputFolder);
                    })
                }
                if (item.status === '等待' && !this.batchRunning) {
                  Text('移除')
                    .fontSize(10)
                    .fontColor('#B42318')
                    .margin({ left: 8 })
                    .onClick(() => {
                      this.removeBatchItem(item.id);
                    })
                }
              }
              .width('100%')
              .padding({ left: 6, right: 6, top: 5, bottom: 5 })
              .backgroundColor(item.id === this.selectedBatchItemId ? '#EEF2FF' : Color.Transparent)
              .borderRadius(8)
              .onClick(() => {
                if (!this.batchRunning && !this.running) {
                  this.selectBatchItem(item);
                }
              })
            }, (item: BatchItem) => `${item.id}_${item.status}_${item.progress}_${this.selectedBatchItemId}`)
          }
          .width('100%')
        }
        .height(160)
        .margin({ top: 8 })
        .scrollBar(BarState.Off)
        .align(Alignment.TopStart)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ top: 12 })
    .backgroundColor(Color.Transparent)
    .borderRadius(0)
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
    .padding(this.isDesktopLayout() ? 14 : 16)
    .backgroundColor(this.isDesktopLayout() ? Color.Transparent : COLOR_CARD)
    .borderRadius(this.isDesktopLayout() ? 0 : 16)
    .border({
      width: this.isDesktopLayout() ? { bottom: 1 } : 0,
      color: COLOR_BORDER
    })
  }

  @Builder
  videoParamsCard() {
    Column() {
      this.cardTitle('2', '视频参数')

      if (!this.hasMedia) {
        Text('选择文件后显示可用参数')
          .fontSize(12)
          .fontColor('#98A2B3')
          .width('100%')
      } else if (!this.media.hasVideo) {
        Text('当前文件无视频轨道')
          .fontSize(12)
          .fontColor('#98A2B3')
          .width('100%')
      } else if (this.isAudioOnlyMode()) {
        Text('已启用仅输出音频，视频参数不生效')
          .fontSize(12)
          .fontColor('#98A2B3')
          .width('100%')
      } else {
        Text('解码方式')
          .fontSize(12)
          .fontColor(COLOR_MUTED)
          .margin({ top: 6, bottom: 8 })
        ChipGroup({
          options: this.decodeOptionLabels(),
          selectedIndex: this.decodeUiSelectedIndex(),
          interactive: !this.running && !(this.isVvcInput() && !this.h266DecodeSupported),
          group: 'decode',
          onSelect: (group: string, index: number) => {
            this.selectOption(group, index);
          }
        })

        Text('视频编码')
          .fontSize(12)
          .fontColor(COLOR_MUTED)
          .margin({ top: 6, bottom: 8 })
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.softRowLabels, (label: string, index: number) => {
            this.videoChoiceChip(label, this.softRowCodecs[index])
          }, (label: string) => `soft_${label}`)
        }
        .width('100%')
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.hardRowLabels, (label: string, index: number) => {
            this.videoChoiceChip(label, this.hardRowCodecs[index])
          }, (label: string) => `hard_${label}`)
          Text(this.videoChoice === 'soft_other' ? `${this.softOtherLabel()} ▾` : '软编其他 ▾')
            .fontSize(13)
            .fontColor(this.videoChoice === 'soft_other' ? Color.White : '#344054')
            .backgroundColor(this.videoChoice === 'soft_other' ? COLOR_PRIMARY : '#F2F4F7')
            .border({
              width: 1,
              color: this.videoChoice === 'soft_other' ? COLOR_PRIMARY : COLOR_BORDER
            })
            .height(32)
            .textAlign(TextAlign.Center)
            .padding({ left: 12, right: 12 })
            .borderRadius(18)
            .margin({ right: 8, bottom: 8 })
            .opacity(this.running ? 0.55 : 1)
            .bindMenu(this.softVideoMenu)
        }
        .width('100%')

        if (!this.isVideoCopy()) {
          if (this.isCrfCodec()) {
            Text('CRF 质量')
              .fontSize(12)
              .fontColor(COLOR_MUTED)
              .margin({ top: 6, bottom: 2 })
            Row({ space: 10 }) {
              Text(`CRF ${this.crf}`)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(COLOR_TEXT)
                .width(58)
              Slider({ value: this.crf, min: 0, max: this.maxCrf(), step: 1, style: SliderStyle.InSet })
                .id('slider_crf')
                .layoutWeight(1)
                .blockColor(COLOR_PRIMARY)
                .trackColor('#D0D5DD')
                .selectedColor(COLOR_PRIMARY)
                .sliderInteractionMode(SliderInteraction.SLIDE_ONLY)
                .enabled(!this.running)
                .onChange((value: number) => {
                  this.crf = Math.round(value);
                  this.updateQualityHint('crf');
                })
            }
            .width('100%')
            .margin({ top: 4 })
          } else if (this.isLegacyCodec()) {
            Text('编码质量 q:v')
              .fontSize(12)
              .fontColor(COLOR_MUTED)
              .margin({ top: 6, bottom: 2 })
            Row({ space: 10 }) {
              Text(`q:v ${this.legacyQuality}`)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(COLOR_TEXT)
                .width(58)
              Slider({ value: this.legacyQuality, min: 1, max: 31, step: 1, style: SliderStyle.InSet })
                .id('slider_legacy')
                .layoutWeight(1)
                .blockColor(COLOR_PRIMARY)
                .trackColor('#D0D5DD')
                .selectedColor(COLOR_PRIMARY)
                .sliderInteractionMode(SliderInteraction.SLIDE_ONLY)
                .enabled(!this.running)
                .onChange((value: number) => {
                  this.legacyQuality = Math.round(value);
                  this.updateQualityHint('legacy');
                })
            }
            .width('100%')
            .margin({ top: 4 })
          } else if (this.isHardwareSelected()) {
            Text('硬编 CQ 质量')
              .fontSize(12)
              .fontColor(COLOR_MUTED)
              .margin({ top: 6, bottom: 2 })
            Row({ space: 10 }) {
              Text(`CQ ${this.hwCq}`)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(COLOR_TEXT)
                .width(58)
              Slider({ value: this.hwCq, min: 0, max: 51, step: 1, style: SliderStyle.InSet })
                .id('slider_hw_cq')
                .layoutWeight(1)
                .blockColor(COLOR_PRIMARY)
                .trackColor('#D0D5DD')
                .selectedColor(COLOR_PRIMARY)
                .sliderInteractionMode(SliderInteraction.SLIDE_ONLY)
                .enabled(!this.running)
                .onChange((value: number) => {
                  this.hwCq = Math.round(value);
                  this.updateQualityHint('cq');
                })
            }
            .width('100%')
            .margin({ top: 4 })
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
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(this.isDesktopLayout() ? 14 : 16)
    .backgroundColor(this.isDesktopLayout() ? Color.Transparent : COLOR_CARD)
    .borderRadius(this.isDesktopLayout() ? 0 : 16)
    .border({
      width: this.isDesktopLayout() ? { bottom: 1 } : 0,
      color: COLOR_BORDER
    })
  }

  @Builder
  outputAudioCard() {
    Column() {
      Row() {
        Row() {
          Text('3')
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .width(20)
            .height(20)
            .textAlign(TextAlign.Center)
            .backgroundColor(COLOR_PRIMARY)
            .borderRadius(10)
          Text('封装与音频')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_TEXT)
            .margin({ left: 8 })
        }
        .layoutWeight(1)

        if (this.media.hasVideo && this.media.hasAudio) {
          Text('仅输出音频')
            .fontSize(11)
            .fontColor(COLOR_MUTED)
          Toggle({ type: ToggleType.Switch, isOn: this.audioOnly })
            .id('toggle_audio_only')
            .selectedColor(COLOR_PRIMARY)
            .switchPointColor('#FFFFFF')
            .width(40)
            .height(24)
            .margin({ left: 8 })
            .onChange((isOn: boolean) => {
              this.audioOnly = isOn;
              this.ensureAudioCodecForContainer();
              this.hintText = isOn ? '仅输出音频：开启。忽略视频，仅导出音频轨道' : '仅输出音频：关闭。按视频与音频参数完整输出';
            })
        }
      }
      .width('100%')
      .margin({ bottom: 10 })
      .alignItems(VerticalAlign.Center)

      if (!this.hasMedia) {
        Text('选择文件后显示可用参数')
          .fontSize(12)
          .fontColor('#98A2B3')
          .width('100%')
      } else {
        if (this.isAudioOnlyMode()) {
          this.audioOnlyParams()
        } else {
          Text('封装格式')
            .fontSize(12)
            .fontColor(COLOR_MUTED)
            .margin({ top: 2, bottom: 8 })
          if (this.media.hasVideo) {
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.containerChoiceCodes(), (code: string) => {
                if (code === 'other') {
                  this.otherContainerChip()
                } else {
                  this.containerChip(this.containerLabel(code), code)
                }
              }, (code: string) => `container_${code}_${this.outputChoice}_${this.otherContainerExt}`)
            }
            .width('100%')
          } else {
            ChipGroup({
              options: this.audioContainers,
              selectedIndex: 0,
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

          if (this.media.hasVideo && this.media.hasAudio) {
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
            if (this.usesLosslessAudioParams()) {
              this.losslessAudioParams()
            } else {
              Text('音频码率 / 处理')
                .fontSize(12)
                .fontColor(COLOR_MUTED)
                .margin({ top: 6, bottom: 8 })
              ChipGroup({
                options: this.audioOptions,
                selectedIndex: this.audioIndex,
                interactive: !this.running,
                compact: true,
                group: 'audio',
                onSelect: (group: string, index: number) => {
                  this.selectOption(group, index);
                }
              })
            }
          } else if (!this.media.hasVideo) {
            Text('音频质量')
              .fontSize(12)
              .fontColor(COLOR_MUTED)
              .margin({ top: 6, bottom: 8 })
            ChipGroup({
              options: this.qualityOptions,
              selectedIndex: this.qualityIndex,
              interactive: !this.running,
              compact: true,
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
    .padding(this.isDesktopLayout() ? 14 : 16)
    .backgroundColor(this.isDesktopLayout() ? Color.Transparent : COLOR_CARD)
    .borderRadius(this.isDesktopLayout() ? 0 : 16)
    .border({
      width: this.isDesktopLayout() ? { bottom: 1 } : 0,
      color: COLOR_BORDER
    })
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
      if (this.usesLosslessAudioParams()) {
        this.losslessAudioParams()
      } else {
        Text('音频码率 / 处理')
          .fontSize(12)
          .fontColor(COLOR_MUTED)
          .margin({ top: 6, bottom: 8 })
        ChipGroup({
          options: this.audioOnlyBitrateOptions,
          selectedIndex: this.audioOnlyBitrateIndex,
          interactive: !this.running,
          compact: true,
          group: 'audioonlybitrate',
          onSelect: (group: string, index: number) => {
            this.selectOption(group, index);
          }
        })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  losslessAudioParams() {
    Column() {
      Text('采样率')
        .fontSize(12)
        .fontColor(COLOR_MUTED)
        .margin({ top: 6, bottom: 8 })
      ChipGroup({
        options: this.audioSampleRateLabels,
        selectedIndex: this.audioSampleRateIndex,
        interactive: !this.running,
        group: 'audiosamplerate',
        onSelect: (group: string, index: number) => {
          this.selectOption(group, index);
        }
      })
      Text('位深')
        .fontSize(12)
        .fontColor(COLOR_MUTED)
        .margin({ top: 6, bottom: 8 })
      ChipGroup({
        options: this.audioBitDepthLabels,
        selectedIndex: this.audioBitDepthIndex,
        interactive: !this.running,
        group: 'audiobitdepth',
        onSelect: (group: string, index: number) => {
          this.selectOption(group, index);
        }
      })
      Text('通道')
        .fontSize(12)
        .fontColor(COLOR_MUTED)
        .margin({ top: 6, bottom: 8 })
      ChipGroup({
        options: this.audioChannelLabels,
        selectedIndex: this.audioChannelIndex,
        interactive: !this.running,
        group: 'audiochannel',
        onSelect: (group: string, index: number) => {
          this.selectOption(group, index);
        }
      })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  videoChoiceChip(label: string, code: string) {
    Text(label)
      .fontSize(13)
      .fontColor(this.videoChoice === code ? Color.White : '#344054')
      .backgroundColor(this.videoChoice === code ? COLOR_PRIMARY : '#F2F4F7')
      .border({ width: 1, color: this.videoChoice === code ? COLOR_PRIMARY : COLOR_BORDER })
      .height(32)
      .textAlign(TextAlign.Center)
      .padding({ left: 12, right: 12 })
      .borderRadius(18)
      .margin({ right: 8, bottom: 8 })
      .opacity(this.running ? 0.55 : 1)
      .onClick(() => {
        if (!this.running) {
          this.selectVideoChoice(code);
        }
      })
  }

  @Builder
  softVideoMenu() {
    Menu() {
      ForEach(this.softOtherLabels, (label: string, index: number) => {
        MenuItem({ content: label })
          .onClick(() => {
            if (!this.running) {
              this.softOtherCodec = this.softOtherCodecs[index];
              this.selectVideoChoice('soft_other');
            }
          })
      }, (label: string, index: number) => `${label}_${this.softOtherCodec}`)
    }
  }

  @Builder
  containerChip(label: string, code: string) {
    Text(label)
      .fontSize(13)
      .fontColor(this.outputChoice === code ? Color.White : '#344054')
      .backgroundColor(this.outputChoice === code ? COLOR_PRIMARY : '#F2F4F7')
      .border({ width: 1, color: this.outputChoice === code ? COLOR_PRIMARY : COLOR_BORDER })
      .height(32)
      .textAlign(TextAlign.Center)
      .padding({ left: 12, right: 12 })
      .borderRadius(18)
      .margin({ right: 8, bottom: 8 })
      .opacity(this.running ? 0.55 : 1)
      .onClick(() => {
        if (!this.running) {
          this.selectContainer(code);
        }
      })
  }

  @Builder
  otherContainerChip() {
    Text(this.outputChoice === 'other' ? `其他 · ${this.containerLabel(this.otherContainerExt)} ▾` : '其他 ▾')
      .fontSize(13)
      .fontColor(this.outputChoice === 'other' ? Color.White : '#344054')
      .backgroundColor(this.outputChoice === 'other' ? COLOR_PRIMARY : '#F2F4F7')
      .border({ width: 1, color: this.outputChoice === 'other' ? COLOR_PRIMARY : COLOR_BORDER })
      .height(32)
      .textAlign(TextAlign.Center)
      .padding({ left: 12, right: 12 })
      .borderRadius(18)
      .margin({ right: 8, bottom: 8 })
      .opacity(this.running ? 0.55 : 1)
      .bindMenu(this.otherContainerMenu)
  }

  @Builder
  otherContainerMenu() {
    Menu() {
      ForEach(this.availableOtherContainers(), (ext: string) => {
        MenuItem({ content: this.containerLabel(ext) })
          .onClick(() => {
            if (!this.running) {
              this.selectOtherContainer(ext);
            }
          })
      }, (ext: string) => `other_${ext}_${this.outputChoice}`)
    }
  }

  @Builder
  actionCard() {
    Column() {
      this.cardTitle('4', '开始转码')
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
            if (this.lastOutputFolderPath.length > 0) {
              Text('打开文件夹')
                .fontSize(10)
                .fontColor(COLOR_PRIMARY)
                .margin({ left: 8 })
                .onClick(() => {
                  this.openOutputFolder(this.lastOutputFolderPath);
                })
            }
          }
          .width('100%')
          .margin({ bottom: 12 })
        }

        Button(this.primaryActionLabel())
          .id('btn_start')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .backgroundColor(this.canPrimaryAction() ? COLOR_PRIMARY : '#A9B7D9')
          .height(48)
          .width('100%')
          .enabled(this.canPrimaryAction())
          .onClick(() => {
            this.onPrimaryAction();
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
    .padding(this.isDesktopLayout() ? 14 : 16)
    .backgroundColor(this.isDesktopLayout() ? Color.Transparent : COLOR_CARD)
    .borderRadius(this.isDesktopLayout() ? 0 : 16)
    .border({
      width: this.isDesktopLayout() ? { bottom: 1 } : 0,
      color: COLOR_BORDER
    })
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
        .height(this.logPaneHeight())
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
    .padding(this.isDesktopLayout() ? 14 : 16)
    .backgroundColor(this.isDesktopLayout() ? Color.Transparent : COLOR_CARD)
    .borderRadius(this.isDesktopLayout() ? 0 : 16)
    .border({
      width: this.isDesktopLayout() ? { bottom: 1 } : 0,
      color: COLOR_BORDER
    })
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
    .padding(this.isDesktopLayout() ? 14 : 16)
    .backgroundColor(this.isDesktopLayout() ? Color.Transparent : COLOR_CARD)
    .borderRadius(this.isDesktopLayout() ? 0 : 16)
    .border({
      width: this.isDesktopLayout() ? { bottom: 1 } : 0,
      color: COLOR_BORDER
    })
  }

  private selectOption(group: string, index: number): void {
    if (group === 'decode') {
      if (this.isVvcInput()) {
        this.decodeIndex = this.h266DecodeSupported ? 1 : 0;
      } else {
        this.decodeIndex = index;
      }
    } else if (group === 'quality' || group === 'audioquality') {
      this.qualityIndex = index;
    } else if (group === 'resolution') {
      this.resolutionIndex = index;
    } else if (group === 'framerate') {
      this.frameRateIndex = index;
    } else if (group === 'audioonlybitrate') {
      this.audioOnlyBitrateIndex = index;
    } else if (group === 'audio') {
      this.audioIndex = index;
    } else if (group === 'audiosamplerate') {
      this.audioSampleRateIndex = index;
    } else if (group === 'audiobitdepth') {
      if (index === 0 && this.selectedAudioCodec() === 'flac') {
        this.audioBitDepthIndex = 1;
        this.hintText = 'FLAC 不支持 8bit；位深已保持 16bit';
        return;
      }
      this.audioBitDepthIndex = index;
    } else if (group === 'audiochannel') {
      this.audioChannelIndex = index;
    }
    this.updateHintFor(group, index);
  }

  private selectVideoChoice(choice: string): void {
    this.videoChoice = choice;
    if (this.crf > this.maxCrf()) {
      this.crf = this.maxCrf();
    }
    this.ensureContainerForCodec();
    this.ensureAudioCodecForContainer();
    this.hintText = this.videoHintText();
  }

  private selectContainer(code: string): void {
    this.outputChoice = code;
    this.ensureContainerForCodec();
    this.ensureAudioCodecForContainer();
    this.hintText = this.containerHint(this.currentExtension());
  }

  private selectOtherContainer(ext: string): void {
    this.otherContainerExt = ext;
    this.outputChoice = 'other';
    this.ensureAudioCodecForContainer();
    this.hintText = this.containerHint(ext);
  }

  private containerChoiceCodes(): string[] {
    const codec = this.activeVideoCodec();
    const choices: string[] = [];
    for (const ext of this.baseContainerCodes) {
      if (this.isContainerCompatible(codec, ext)) {
        choices.push(ext);
      }
    }
    if (this.availableOtherContainers().length > 0) {
      choices.push('other');
    }
    return choices;
  }

  private availableOtherContainers(): string[] {
    const codec = this.activeVideoCodec();
    return this.otherContainerCodes.filter((ext: string) => this.isContainerCompatible(codec, ext));
  }

  private containerLabel(ext: string): string {
    switch (ext) {
      case 'webm': return 'WEBM';
      default: return ext.toUpperCase();
    }
  }

  private softOtherLabel(): string {
    const index = this.softOtherCodecs.indexOf(this.softOtherCodec);
    return index >= 0 ? this.softOtherLabels[index] : 'MPEG-4';
  }

  private videoHintText(): string {
    if (this.videoChoice === 'libx265') {
      return '软编 H.265：压缩率高、画质好，CPU 占用较高';
    }
    if (this.videoChoice === 'libx264') {
      return '软编 H.264：兼容性最好，速度与体积均衡';
    }
    if (this.videoChoice === 'libaom-av1') {
      return '软编 AV1：同画质体积更小，编码速度较慢';
    }
    if (this.videoChoice === 'hevc_ohcodec') {
      return '硬编 H.265：低功耗高速度，HDR 自动 10-bit';
    }
    if (this.videoChoice === 'h264_ohcodec') {
      return '硬编 H.264：兼容性好，功耗低、速度快';
    }
    switch (this.softOtherCodec) {
      case 'mpeg4':
        return '软编 MPEG-4：老设备兼容，压缩效率一般';
      case 'mpeg2video':
        return '软编 MPEG-2：DVD/广播常用，兼容老播放器';
      case 'mpeg1video':
        return '软编 MPEG-1：最老的 MPEG 格式，兼容性有限';
      case 'mjpeg':
        return '软编 MJPEG：每帧独立压缩，体积较大';
      case 'rv20':
        return '软编 RM：RealVideo 2，老 RM/RMVB 兼容';
      case 'copy':
        return '仅换封装：不重编码，速度最快、画质不变';
      default:
        return '软编其他：选择不常用的软件编码格式';
    }
  }

  private containerHint(ext: string): string {
    switch (ext) {
      case 'mp4':
        return '封装 MP4：兼容性最好，支持 faststart';
      case 'mkv':
        return '封装 MKV：通用容器，支持几乎全部编码';
      case 'avi':
        return '封装 AVI：老设备兼容，容器功能较旧';
      case 'mpg':
        return '封装 MPG：MPEG 节目流，适合老式播放器';
      case 'ts':
        return '封装 TS：广播传输流，适合电视与直播';
      case 'mov':
        return '封装 MOV：苹果生态通用，支持高质量编码';
      case 'webm':
        return '封装 WEBM：网页友好，主要配 VP9/AV1';
      case 'rm':
        return '封装 RM：RealMedia，仅适合老式 RM 播放器';
      default:
        return `封装 ${this.containerLabel(ext)}`;
    }
  }

  private audioCodecHint(codec: string): string {
    switch (codec) {
      case 'copy':
        return '复制流：直接保留源音频，不重新编码';
      case '':
        return '自动：按封装选择兼容的音频编码';
      case 'aac':
        return '音频编码 AAC：兼容性好，适合 MP4/MKV';
      case 'libmp3lame':
        return '音频编码 MP3：老设备兼容，码率灵活';
      case 'ac3':
        return '音频编码 AC-3：家庭影院常用，多声道支持';
      case 'flac':
        return '音频编码 FLAC：无损压缩，体积小于 WAV';
      case 'libopus':
        return '音频编码 Opus：低码率高音质，适合 WEBM';
      case 'pcm_s16le':
        return '音频编码 PCM/WAV：无压缩无损，体积最大';
      case 'ape':
        return '音频编码 APE：高压缩无损，仅输出 .ape';
      case 'oac':
        return '音频编码 OAC：新一代低码率音频，仅输出 .oac';
      default:
        return '音频编码：自定义';
    }
  }

  private audioBitrateHint(label: string, audioOnly: boolean): void {
    switch (label) {
      case '源码率':
        this.hintText = audioOnly ? '音频码率：源码率。仅重编码时沿用源码率' : '音频码率：源码率。沿用原视频的音频码率';
        break;
      case '320k':
        this.hintText = '音频码率：320k。高码率，适合高品质音乐';
        break;
      case '192k':
        this.hintText = '音频码率：192k。高码率，体积与音质均衡';
        break;
      case '128k':
        this.hintText = '音频码率：128k。标准码率，适合大多数视频';
        break;
      case '96k':
        this.hintText = '音频码率：96k。体积小，适合语音与移动端';
        break;
      case '静音':
        this.hintText = '音频处理：静音。不输出音频轨道';
        break;
      default:
        this.hintText = `音频码率：${label}`;
        break;
    }
  }

  private updateQualityHint(kind: string): void {
    if (kind === 'crf') {
      this.hintText = `CRF ${this.crf}：越低画质越好、体积越大；28 为均衡`;
    } else if (kind === 'legacy') {
      this.hintText = `q:v ${this.legacyQuality}：数值越低画质越好，常用 2-6`;
    } else {
      this.hintText = `VBR CQ ${this.hwCq}：CQ 越低画质越好、码率与体积越大`;
    }
  }

  private updateHintFor(group: string, index: number): void {
    if (group === 'decode') {
      this.hintText = this.decodeUiSelectedIndex() === 1 ?
        '解码：硬件解码。CPU 占用低，需源编码支持' : '解码：自动软解。兼容全部格式，CPU 占用较高';
    } else if (group === 'quality' || group === 'audioquality') {
      this.hintText = `音频质量：${this.qualityOptions[index] ?? ''}，仅保留音频`;
    } else if (group === 'framerate') {
      const label = this.frameRateOptions[index] ?? '';
      this.hintText = label === '原始帧率' ? '帧率：原始。保持源视频帧率不变' : `帧率：${label} fps。按指定帧率输出`;
    } else if (group === 'resolution') {
      const label = this.resolutionOptions[index] ?? '';
      this.hintText = label === '原始' ? '分辨率：原始。保持源视频尺寸' : `分辨率：${label}。按高度等比缩放`;
    } else if (group === 'audio') {
      this.audioBitrateHint(this.audioOptions[index] ?? '', false);
    } else if (group === 'audioonlybitrate') {
      this.audioBitrateHint(this.audioOnlyBitrateOptions[index] ?? '', true);
    } else if (group === 'audiosamplerate') {
      const label = this.audioSampleRateLabels[index] ?? '';
      this.hintText = `采样率：${label}。采样越高细节越多、体积越大`;
    } else if (group === 'audiobitdepth') {
      const label = this.audioBitDepthLabels[index] ?? '';
      this.hintText = `位深：${label}。位深越高动态范围越大、体积越大`;
    } else if (group === 'audiochannel') {
      const mode = this.audioChannelModes[index] ?? 'stereo';
      if (mode === 'left') {
        this.hintText = '通道：左声道。仅保留原始左声道为单声道';
      } else if (mode === 'right') {
        this.hintText = '通道：右声道。仅保留原始右声道为单声道';
      } else if (mode === 'mix_left') {
        this.hintText = '通道：混合左声道。L/R 混合后只放左声道';
      } else if (mode === 'mix_right') {
        this.hintText = '通道：混合右声道。L/R 混合后只放右声道';
      } else if (mode === 'mix_both') {
        this.hintText = '通道：混合双声道。L/R 混合后复制到左右';
      } else {
        this.hintText = '通道：双通道。保持左右立体声输出';
      }
    } else if (group === 'tenbitmode') {
      this.hintText = `10-bit 处理：${this.tenBitModeOptions[index] ?? ''}`;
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

  private activeVideoCodecFor(media: MediaInfo): string {
    if (this.videoChoice === 'hevc_ohcodec') {
      const tenBitSource = media.pixFmt.toLowerCase().includes('10') ||
        media.pixFmt.toLowerCase().includes('p010');
      return tenBitSource ? 'hevc_ohcodec_10' : 'hevc_ohcodec';
    }
    if (this.videoChoice === 'h264_ohcodec') {
      return 'h264_ohcodec';
    }
    if (this.videoChoice === 'soft_other') {
      return this.softOtherCodec;
    }
    return this.videoChoice;
  }

  private activeVideoCodec(): string {
    return this.activeVideoCodecFor(this.media);
  }

  private isHardwareSelected(): boolean {
    return this.videoChoice === 'hevc_ohcodec' || this.videoChoice === 'h264_ohcodec';
  }

  private isHardwareDecodeSupportedFor(media: MediaInfo): boolean {
    const codec = media.videoCodec.toUpperCase();
    return codec.includes('264') || codec.includes('AVC') ||
      codec.includes('265') || codec.includes('HEVC') ||
      codec.includes('VVC') || codec.includes('H266') || codec.includes('266');
  }

  private isHardwareDecodeInputSupported(): boolean {
    return this.isHardwareDecodeSupportedFor(this.media);
  }

  private decodeOptionLabels(): string[] {
    if (this.isVvcInput()) {
      return this.h266DecodeSupported ? ['硬件解码'] : ['不支持 H.266 硬解'];
    }
    return this.isHardwareDecodeInputSupported() ? this.decodeOptions : ['自动软解'];
  }

  private decodeUiSelectedIndex(): number {
    if (this.isVvcInput() || !this.isHardwareDecodeInputSupported()) {
      return 0;
    }
    return this.decodeIndex;
  }

  private isVvcMedia(media: MediaInfo): boolean {
    const codec = media.videoCodec.toUpperCase();
    return codec.includes('VVC') || codec.includes('H266') || codec.includes('266');
  }

  private isVvcInput(): boolean {
    return this.isVvcMedia(this.media);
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
    return codec === 'mpeg4' || codec === 'mpeg2video' || codec === 'mpeg1video' ||
      codec === 'mjpeg' || codec === 'rv20';
  }

  private maxCrf(): number {
    return this.activeVideoCodec() === 'libaom-av1' ? 63 : 51;
  }

  private isAudioOnlyModeFor(media: MediaInfo): boolean {
    return media.hasAudio && (this.audioOnly || !media.hasVideo);
  }

  private isAudioOnlyMode(): boolean {
    return this.isAudioOnlyModeFor(this.media);
  }

  private sourceAudioCodecValueFor(media: MediaInfo): string {
    const codec = media.audioCodec.toUpperCase();
    if (codec.includes('AAC')) return 'aac';
    if (codec.includes('MP3')) return 'libmp3lame';
    if (codec.includes('AC3') || codec.includes('AC-3')) return 'ac3';
    if (codec.includes('FLAC')) return 'flac';
    if (codec.includes('OPUS')) return 'libopus';
    if (codec.includes('PCM')) return 'pcm_s16le';
    if (codec.includes('APE')) return 'ape';
    return 'aac';
  }

  private sourceAudioCodecValue(): string {
    return this.sourceAudioCodecValueFor(this.media);
  }

  private extensionForAudioCodec(codec: string): string {
    switch (codec) {
      case 'libmp3lame': return 'mp3';
      case 'ac3': return 'ac3';
      case 'flac': return 'flac';
      case 'libopus': return 'opus';
      case 'pcm_s16le': return 'wav';
      case 'ape': return 'ape';
      case 'oac': return 'oac';
      default: return 'm4a';
    }
  }

  private sourceAudioExtensionFor(media: MediaInfo): string {
    return this.extensionForAudioCodec(this.sourceAudioCodecValueFor(media));
  }

  private sourceAudioExtension(): string {
    return this.sourceAudioExtensionFor(this.media);
  }

  private audioOnlyExtensionFor(media: MediaInfo): string {
    const selected = this.selectedAudioCodec();
    if (selected === 'copy') {
      return this.sourceAudioExtensionFor(media);
    }
    return this.extensionForAudioCodec(selected.length > 0 ? selected : this.sourceAudioCodecValueFor(media));
  }

  private audioOnlyExtension(): string {
    return this.audioOnlyExtensionFor(this.media);
  }

  private effectiveAudioOnlyCodecFor(media: MediaInfo): string {
    const selected = this.selectedAudioCodec();
    if (selected === 'copy') {
      return 'copy';
    }
    return selected.length > 0 ? selected : this.sourceAudioCodecValueFor(media);
  }

  private effectiveAudioOnlyCodec(): string {
    return this.effectiveAudioOnlyCodecFor(this.media);
  }

  private currentExtension(): string {
    if (this.isAudioOnlyMode()) {
      return this.audioOnlyExtension();
    }
    if (this.media.hasVideo) {
      if (this.outputChoice === 'other') {
        return this.otherContainerExt;
      }
      return this.outputChoice;
    }
    return 'm4a';
  }

  private isContainerCompatible(codec: string, ext: string): boolean {
    if (codec === 'copy') {
      return true;
    }
    switch (codec) {
      case 'libx264':
        return ext === 'mp4' || ext === 'mkv' || ext === 'avi' || ext === 'ts' || ext === 'mov';
      case 'libx265':
      case 'hevc_ohcodec':
      case 'hevc_ohcodec_10':
        return ext === 'mp4' || ext === 'mkv' || ext === 'ts' || ext === 'mov';
      case 'h264_ohcodec':
        return ext === 'mp4' || ext === 'mkv' || ext === 'avi' || ext === 'ts' || ext === 'mov';
      case 'libaom-av1':
        return ext === 'mp4' || ext === 'mkv' || ext === 'webm';
      case 'mpeg4':
        return ext === 'mp4' || ext === 'mkv' || ext === 'avi' || ext === 'mpg' ||
          ext === 'ts' || ext === 'mov';
      case 'mpeg2video':
        return ext === 'mpg' || ext === 'ts' || ext === 'mkv' || ext === 'avi' || ext === 'mov';
      case 'mpeg1video':
        return ext === 'mpg' || ext === 'mkv' || ext === 'avi';
      case 'mjpeg':
        return ext === 'avi' || ext === 'mov' || ext === 'mkv';
      case 'rv20':
        return ext === 'rm';
      default:
        return true;
    }
  }

  private ensureContainerForCodec(): void {
    const codec = this.activeVideoCodec();
    if (this.outputChoice === 'other') {
      if (this.isContainerCompatible(codec, this.otherContainerExt)) {
        return;
      }
      const others = this.otherContainerCodes.filter((ext: string) =>
        this.isContainerCompatible(codec, ext));
      if (others.length > 0) {
        this.otherContainerExt = others[0];
        return;
      }
    } else if (this.isContainerCompatible(codec, this.outputChoice)) {
      return;
    }
    const choices = this.containerChoiceCodes();
    if (choices.includes('mp4')) {
      this.outputChoice = 'mp4';
    } else if (choices.includes('mkv')) {
      this.outputChoice = 'mkv';
    } else if (choices.includes('avi')) {
      this.outputChoice = 'avi';
    } else if (choices.includes('other')) {
      this.outputChoice = 'other';
      const others = this.availableOtherContainers();
      if (others.length > 0) {
        this.otherContainerExt = others[0];
      }
    } else {
      this.outputChoice = 'mp4';
    }
  }

  private selectedAudioCodec(): string {
    return this.audioCodecValues[this.audioCodecIndex] ?? '';
  }

  private availableAudioCodecIndices(): number[] {
    if (this.isAudioOnlyMode()) {
      const all: number[] = [];
      for (let i = 0; i < this.audioCodecValues.length; i++) {
        all.push(i);
      }
      return all;
    }
    const ext = this.currentExtension();
    const result: number[] = [];
    for (let i = 0; i < this.audioCodecValues.length; i++) {
      const codec = this.audioCodecValues[i];
      if (codec === 'copy') {
        if (this.isSourceAudioCompatibleWithContainer(ext)) {
          result.push(i);
        }
      } else if (this.isAudioCodecCompatible(codec, ext)) {
        result.push(i);
      }
    }
    return result;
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
      const full = indices[displayIndex];
      this.audioCodecIndex = full;
      if ((this.videoAudioModes[this.audioIndex] ?? 'none') === 'none') {
        this.audioIndex = 0;
      }
      if (this.audioBitDepthIndex === 0 && this.selectedAudioCodec() === 'flac') {
        this.audioBitDepthIndex = 1;
        this.hintText = '音频编码 FLAC：无损压缩；不支持 8bit，已用 16bit';
      } else {
        this.hintText = this.audioCodecHint(this.audioCodecValues[full] ?? '');
      }
    }
  }

  private usesLosslessAudioParams(): boolean {
    const codec = this.selectedAudioCodec();
    return codec === 'flac' || codec === 'pcm_s16le' || codec === 'ape';
  }

  private isNativeAudioCodec(codec: string): boolean {
    return codec === 'ape' || codec === 'oac';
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
          || ext === 'mpg' || ext === 'ts' || ext === 'rm';
      case 'flac':
        return ext === 'mp4' || ext === 'mkv';
      case 'libopus':
        return ext === 'mp4' || ext === 'mkv' || ext === 'webm';
      case 'pcm_s16le':
        return ext === 'mov' || ext === 'mkv' || ext === 'avi';
      case 'ape':
      case 'oac':
        return false;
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

  private isSourceAudioCompatibleFor(media: MediaInfo, ext: string): boolean {
    const codec = media.audioCodec.toUpperCase();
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
      case 'rm':
        return codec.includes('AC3');
      default:
        return true;
    }
  }

  private isSourceAudioCompatibleWithContainer(ext: string): boolean {
    return this.isSourceAudioCompatibleFor(this.media, ext);
  }

  private configurationWarning(): string {
    if (!this.hasMedia || this.isAudioOnlyMode()) {
      return '';
    }
    if (this.isVvcInput() && !this.h266DecodeSupported && !this.isVideoCopy()) {
      return '当前设备不支持 H.266 硬解，无法处理该文件。';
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
    if (this.isVvcInput() && !this.h266DecodeSupported && !this.isVideoCopy()) {
      return false;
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
    return this.buildSettingsForMedia(this.media, ext);
  }

  private buildSettingsForMedia(media: MediaInfo, ext: string): TranscodeSettings {
    const settings = new TranscodeSettings();
    if (this.isAudioOnlyModeFor(media)) {
      settings.hasVideo = false;
      settings.hasAudio = media.hasAudio;
      settings.outputFormat = ext;
      settings.audioMode = this.audioOnlyBitrateModes[this.audioOnlyBitrateIndex] ?? 'auto';
      settings.audioCodec = this.effectiveAudioOnlyCodecFor(media);
      settings.audioBitRate = media.audioBitRate;
      if (settings.audioCodec === 'oac') {
        if (settings.audioMode === 'auto') {
          settings.audioBitRate = media.audioBitRate > 0 ? media.audioBitRate : 128000;
        } else {
          settings.audioBitRate = parseInt(settings.audioMode) * 1000;
        }
        if (settings.audioBitRate < 6000) {
          settings.audioBitRate = 6000;
        } else if (settings.audioBitRate > 510000) {
          settings.audioBitRate = 510000;
        }
      }
      this.applyLosslessAudioSettings(settings);
      settings.hdr = false;
      return settings;
    }
    settings.hasVideo = media.hasVideo;
    settings.hasAudio = media.hasAudio;
    settings.outputFormat = ext;
    settings.crf = this.crf;
    settings.legacyQuality = this.legacyQuality;
    settings.hardwareCq = this.hwCq;
    const tenBitSource = media.pixFmt.toLowerCase().includes('10') ||
      media.pixFmt.toLowerCase().includes('p010');
    settings.hdr = media.isHdr && tenBitSource;
    if (media.hasVideo) {
      settings.videoCodec = this.activeVideoCodecFor(media);
      settings.tenBitMode = settings.videoCodec === 'hevc_ohcodec_10' ?
        (this.tenBitModeValues[this.tenBitModeIndex] ?? 'p010') : 'p010';
      if (settings.tenBitMode === 'surface') {
        const tenBitSource = media.pixFmt.toLowerCase().includes('10') ||
          media.pixFmt.toLowerCase().includes('p010');
        if (!tenBitSource || !this.isHardwareDecodeSupportedFor(media) ||
          this.scaleHeights[this.resolutionIndex] > 0) {
          settings.tenBitMode = 'p010';
          this.appendLog(`Surface 模式需要硬解 + 10-bit 源，${media.fileName} 回退 P010。`);
        }
      }
      settings.inputVideoCodec = media.videoCodec;
      settings.hardwareDecode = settings.videoCodec !== 'copy' &&
        (this.decodeIndex === 1 || settings.tenBitMode === 'surface' ||
          this.isVvcMedia(media)) && this.isHardwareDecodeSupportedFor(media);
      settings.inputWidth = media.width;
      settings.inputHeight = media.height;
      const targetHeight = this.scaleHeights[this.resolutionIndex];
      settings.scaleHeight = targetHeight > 0 && media.height > targetHeight ? targetHeight : 0;
      settings.audioMode = media.hasAudio ? this.videoAudioModes[this.audioIndex] : 'none';
      settings.audioCodec = media.hasAudio ? this.selectedAudioCodec() : '';
      if (media.hasAudio && settings.audioCodec === 'copy' &&
        !this.isSourceAudioCompatibleFor(media, ext)) {
        settings.audioCodec = '';
      }
      if (media.hasAudio && settings.audioCodec.length > 0 &&
        !this.isAudioCodecCompatible(settings.audioCodec, ext)) {
        settings.audioCodec = '';
      }
      settings.audioBitRate = media.audioBitRate;
      if (media.hasAudio) {
        this.applyLosslessAudioSettings(settings);
      }
      settings.frameRate = settings.videoCodec === 'copy' ? '' : this.frameRateValues[this.frameRateIndex];
    } else {
      settings.videoCodec = 'copy';
      settings.audioMode = media.hasAudio ? this.audioQualities[this.qualityIndex] : 'none';
      settings.audioCodec = '';
      settings.frameRate = '';
    }
    return settings;
  }

  private cloneSettings(src: TranscodeSettings): TranscodeSettings {
    const dst = new TranscodeSettings();
    dst.hasVideo = src.hasVideo;
    dst.hasAudio = src.hasAudio;
    dst.videoCodec = src.videoCodec;
    dst.inputVideoCodec = src.inputVideoCodec;
    dst.hardwareDecode = src.hardwareDecode;
    dst.tenBit = src.tenBit;
    dst.tenBitMode = src.tenBitMode;
    dst.inputWidth = src.inputWidth;
    dst.inputHeight = src.inputHeight;
    dst.scaleHeight = src.scaleHeight;
    dst.outputFormat = src.outputFormat;
    dst.crf = src.crf;
    dst.legacyQuality = src.legacyQuality;
    dst.hardwareCq = src.hardwareCq;
    dst.audioMode = src.audioMode;
    dst.audioCodec = src.audioCodec;
    dst.audioBitRate = src.audioBitRate;
    dst.audioSampleRate = src.audioSampleRate;
    dst.audioBitDepth = src.audioBitDepth;
    dst.audioChannelMode = src.audioChannelMode;
    dst.frameRate = src.frameRate;
    dst.hdr = src.hdr;
    return dst;
  }

  private applyLosslessAudioSettings(settings: TranscodeSettings): void {
    if (!this.usesLosslessAudioParams()) {
      return;
    }
    settings.audioSampleRate = this.audioSampleRateValues[this.audioSampleRateIndex] ?? 44100;
    settings.audioBitDepth = this.audioBitDepthValues[this.audioBitDepthIndex] ?? 16;
    if (this.selectedAudioCodec() === 'flac' && settings.audioBitDepth < 16) {
      settings.audioBitDepth = 16;
    }
    settings.audioChannelMode = this.audioChannelModes[this.audioChannelIndex] ?? 'stereo';
  }

  private isHardwareVideoCodec(codec: string): boolean {
    return codec === 'h264_ohcodec' || codec === 'hevc_ohcodec' ||
      codec === 'hevc_ohcodec_10';
  }

  private batchCandidateSettings(media: MediaInfo, ext: string): TranscodeSettings[] {
    const base = this.buildSettingsForMedia(media, ext);
    const list: TranscodeSettings[] = [base];
    if (base.videoCodec === 'copy') {
      return list;
    }
    const hardwareEncode = base.videoCodec === 'hevc_ohcodec' ||
      base.videoCodec === 'hevc_ohcodec_10';
    if (base.hardwareDecode) {
      const decodeFallback = this.cloneSettings(base);
      decodeFallback.hardwareDecode = false;
      decodeFallback.tenBitMode = 'p010';
      list.push(decodeFallback);
    }
    if (hardwareEncode) {
      const encodeFallback = this.cloneSettings(base);
      encodeFallback.videoCodec = 'libx265';
      encodeFallback.tenBitMode = 'p010';
      list.push(encodeFallback);
      if (base.hardwareDecode) {
        const bothFallback = this.cloneSettings(encodeFallback);
        bothFallback.hardwareDecode = false;
        list.push(bothFallback);
      }
    }
    return list;
  }

  private appendLog(line: string): void {
    this.fullLogLines.push(line);
    if (this.fullLogLines.length > 200000) {
      this.fullLogLines.splice(0, 10000);
    }
    const next = `${this.logs}${line}\n`;
    this.logs = next.length > 32000 ? next.substring(next.length - 32000) : next;
  }

  private fullLogText(): string {
    return this.fullLogLines.join('\n');
  }

  private clearLogs(): void {
    this.logs = '';
    this.fullLogLines = [];
  }

  private async copyLogs(): Promise<void> {
    const text = this.fullLogText();
    if (text.length === 0) {
      this.toast('没有可复制的日志');
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      this.toast('完整日志已复制');
    } catch (err) {
      this.toast('复制日志失败');
    }
  }

  private async exportLogs(): Promise<void> {
    const text = this.fullLogText();
    if (text.length === 0) {
      this.toast('没有可导出的日志');
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const path = `${context.cacheDir}/ffmpegbox_log_${Date.now()}.txt`;
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, text);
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

  private async openOutputFolder(folderPath: string): Promise<void> {
    if (folderPath.length === 0) {
      this.toast('输出文件夹尚未生成');
      return;
    }
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const uri = fileUri.getUriFromPath(folderPath);
      await context.openLink('filemanager://openDirectory', {
        parameters: {
          'fileUri': uri
        }
      });
    } catch (err) {
      this.toast('无法打开输出文件夹');
    }
  }

  private friendlyError(err: Error): string {
    let message = err.message ?? '未知错误';
    if (message.startsWith('SAVE_FAILED:')) {
      message = message.substring('SAVE_FAILED:'.length);
    }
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
      this.outputChoice = 'mp4';
      this.otherContainerExt = 'mpg';
      this.videoChoice = 'hevc_ohcodec';
      this.softOtherCodec = 'mpeg4';
      this.tenBitModeIndex = 2;
      this.decodeIndex = this.isVvcInput() && this.h266DecodeSupported ? 1 : 0;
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
      this.audioSampleRateIndex = 0;
      this.audioBitDepthIndex = 1;
      this.audioChannelIndex = 0;
      if (this.media.isHdr) {
        this.appendLog('检测到 HDR：硬编 H.265 将自动使用 10-bit 以保留 HDR。');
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
      this.outputChoice = 'mp4';
      this.otherContainerExt = 'mpg';
      this.videoChoice = 'hevc_ohcodec';
      this.softOtherCodec = 'mpeg4';
      this.tenBitModeIndex = 2;
      this.decodeIndex = this.isVvcInput() && this.h266DecodeSupported ? 1 : 0;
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
      this.audioSampleRateIndex = 0;
      this.audioBitDepthIndex = 1;
      this.audioChannelIndex = 0;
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

  private isUserCancelled(err: Error): boolean {
    const lower = (err.message ?? '').toLowerCase();
    return lower.includes('cancel') || lower.includes('abort') || lower.includes('取消');
  }

  private async runNativeAudioEncode(context: common.UIAbilityContext, inputPath: string,
    settings: TranscodeSettings, outputPath: string, durationMs: number,
    progressBase: number, progressSpan: number,
    onLocalProgress?: (percent: number) => void): Promise<void> {
    const pcmPath = FileService.makeSandboxOutputPath(context, 'pcm');
    try {
      const command = TranscodeService.buildPcmExtractCommand(inputPath, pcmPath, settings);
      const controller = new FFAbortController();
      this.abortController = controller;
      this.appendLog('$ ' + command.join(' '));
      await TranscodeService.run(command, durationMs, controller, (progress: TranscodeProgress) => {
        const local = progress.percent >= 0 ? progress.percent : 0;
        this.progress = Math.round(progressBase + local * progressSpan * 0.9 / 100);
        this.statusText = `正在提取 PCM ${local}%`;
        if (onLocalProgress !== undefined) {
          onLocalProgress(Math.round(local * 0.9));
        }
      }, (line: string) => this.appendLog(line));
      const pcmBytes = FileService.getFileSize(pcmPath);
      if (pcmBytes <= 0) {
        throw new Error('PCM 数据为空');
      }
      const channels = TranscodeService.nativeAudioChannels(settings);
      this.statusText = `正在编码 ${settings.audioCodec.toUpperCase()}...`;
      this.progress = Math.round(progressBase + progressSpan * 0.92);
      if (settings.audioCodec === 'ape') {
        const sampleRate = settings.audioSampleRate > 0 ? settings.audioSampleRate : 44100;
        await ohcaps.encodeApe(pcmPath, outputPath, sampleRate, channels,
          settings.audioBitDepth > 0 ? settings.audioBitDepth : 16,
          3000, pcmBytes);
      } else {
        const bitrate = settings.audioBitRate > 0 ? Math.round(settings.audioBitRate) : 128000;
        await ohcaps.encodeOac(pcmPath, outputPath, channels, bitrate, pcmBytes);
      }
      this.progress = Math.round(progressBase + progressSpan * 0.99);
      if (onLocalProgress !== undefined) {
        onLocalProgress(99);
      }
    } finally {
      FileService.cleanup([pcmPath]);
    }
  }

  private async runEncodeWithFallback(context: common.UIAbilityContext, firstOutput: string,
    encodeSettings: TranscodeSettings, durationMs: number, canFallback: boolean,
    progressBase: number = 0, progressSpan: number = 100,
    onLocalProgress?: (percent: number) => void): Promise<string> {
    const surface = canFallback &&
      encodeSettings.videoCodec === 'hevc_ohcodec_10' &&
      encodeSettings.tenBitMode === 'surface';
    const modes: string[] = surface ? ['surface', 'p010', 'legacy'] : [encodeSettings.tenBitMode];
    let output = firstOutput;
    let lastError: Error = new Error('转码失败');
    for (let i = 0; i < modes.length; i++) {
      if (i > 0) {
        output = FileService.makeSandboxOutputPath(context, 'mp4');
        this.progress = 0;
        this.appendLog(`Surface 模式失败，自动回退 ${modes[i]}...`);
      }
      encodeSettings.tenBitMode = modes[i];
      const command = TranscodeService.buildCommand(this.inputSandboxPath, output, encodeSettings);
      const controller = new FFAbortController();
      this.abortController = controller;
      this.appendLog('$ ' + command.join(' '));
      this.appendLog(`模式: ${encodeSettings.hardwareDecode ? '硬件解码' : '软件解码'} + ${encodeSettings.videoCodec} | 10-bit=${modes[i]} | 源 ${this.media.videoCodec} ${this.media.pixFmt}`);
      try {
        await TranscodeService.run(command, durationMs, controller, (progress: TranscodeProgress) => {
          const localPercent = progress.percent >= 0 ? progress.percent : 0;
          if (progress.percent >= 0) {
            this.progress = Math.round(progressBase + localPercent * progressSpan / 100);
          }
          if (onLocalProgress !== undefined) {
            onLocalProgress(localPercent);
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
        return output;
      } catch (err) {
        const error = err as Error;
        if (this.isUserCancelled(error)) {
          throw error;
        }
        lastError = error;
        this.appendLog(`[警告] ${modes[i]} 模式失败: ${this.friendlyError(error)}`);
        FileService.cleanup([output]);
      }
    }
    throw lastError;
  }

  private updateBatchItem(id: number, status: string, progress: number, message: string,
    outputFolder?: string): void {
    const next: BatchItem[] = [];
    for (const item of this.batchItems) {
      if (item.id === id) {
        const updated = new BatchItem();
        updated.id = item.id;
        updated.uri = item.uri;
        updated.name = item.name;
        updated.status = status;
        updated.progress = progress;
        updated.message = message;
        updated.outputFolder = outputFolder !== undefined && outputFolder.length > 0
          ? outputFolder : item.outputFolder;
        next.push(updated);
      } else {
        next.push(item);
      }
    }
    this.batchItems = next;
  }

  private appendBatchFiles(files: PickedFile[]): void {
    if (files.length === 0) {
      return;
    }
    const next = this.batchItems.slice();
    let added = 0;
    for (const file of files) {
      let exists = false;
      for (const item of next) {
        if (item.uri === file.uri) {
          exists = true;
          break;
        }
      }
      if (exists) {
        continue;
      }
      this.batchSeq += 1;
      const item = new BatchItem();
      item.id = this.batchSeq;
      item.uri = file.uri;
      item.name = file.name;
      item.status = '等待';
      next.push(item);
      added += 1;
    }
    this.batchItems = next;
    this.appendLog(`批量队列新增 ${added} 个文件，共 ${this.batchItems.length} 个。`);
    this.toast(`已添加 ${added} 个文件`);
  }

  private async selectBatchItem(item: BatchItem): Promise<void> {
    if (this.running || this.batchRunning) {
      return;
    }
    if (this.selectedBatchItemId === item.id && this.hasMedia) {
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const oldPath = this.inputSandboxPath;
    let path = '';
    this.selectedBatchItemId = item.id;
    this.importing = true;
    this.progress = 99;
    this.statusText = `正在导入 ${item.name}...`;
    try {
      this.discardPendingSave();
      path = FileService.makeSandboxInputPath(context, item.name);
      await FileService.copyUriToSandbox(item.uri, path);
      const size = FileService.getFileSize(path);
      const info = await TranscodeService.probe(path, item.name, size);
      this.media = info;
      this.hasMedia = true;
      this.inputSandboxPath = path;
      if (this.isVvcInput() && this.h266DecodeSupported) {
        this.decodeIndex = 1;
      } else if (this.isVvcInput()) {
        this.decodeIndex = 0;
      }
      if (oldPath.length > 0 && oldPath !== path) {
        FileService.cleanup([oldPath]);
      }
      this.progress = 0;
      this.statusText = `已选择：${item.name}`;
      this.appendLog(`源视频: ${info.videoCodec} ${info.videoProfile} ${info.width}x${info.height} ${info.pixFmt} ${info.frameRate}fps`);
    } catch (err) {
      const message = (err as Error).message ?? '导入失败';
      this.statusText = '导入失败';
      this.appendLog(`[错误] 导入 ${item.name} 失败: ${message}`);
      this.toast('导入失败');
      if (path.length > 0) {
        FileService.cleanup([path]);
      }
    } finally {
      this.importing = false;
    }
  }

  private async addBatchFiles(): Promise<void> {
    if (this.running || this.batchRunning) {
      return;
    }
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const files = await FileService.pickInputs(context);
      this.appendBatchFiles(files);
      if (files.length > 0) {
        for (const item of this.batchItems) {
          if (item.uri === files[0].uri) {
            this.selectBatchItem(item);
            break;
          }
        }
      }
    } catch (err) {
      const message = (err as Error).message ?? '选择文件失败';
      this.appendLog(`[错误] ${message}`);
      this.toast('选择文件失败');
    }
  }

  private async addBatchFolder(): Promise<void> {
    if (this.running || this.batchRunning) {
      return;
    }
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const folder = await FileService.pickFolder(context);
      if (folder === undefined) {
        return;
      }
      const files = await FileService.listFolderMedia(folder);
      this.appendBatchFiles(files);
      if (files.length > 0) {
        for (const item of this.batchItems) {
          if (item.uri === files[0].uri) {
            this.selectBatchItem(item);
            break;
          }
        }
      }
      if (files.length === 0) {
        this.toast('文件夹内没有可识别的音视频文件');
      }
    } catch (err) {
      const message = (err as Error).message ?? '读取文件夹失败';
      this.appendLog(`[错误] 读取文件夹失败: ${message}`);
      this.toast('读取文件夹失败');
    }
  }

  private removeBatchItem(id: number): void {
    if (this.batchRunning) {
      return;
    }
    this.batchItems = this.batchItems.filter((item: BatchItem) => item.id !== id);
  }

  private clearBatchQueue(): void {
    if (this.batchRunning) {
      return;
    }
    this.batchItems = [];
  }

  private batchExtensionFor(media: MediaInfo): string {
    if (this.isAudioOnlyModeFor(media)) {
      return this.audioOnlyExtensionFor(media);
    }
    if (media.hasVideo) {
      if (this.outputChoice === 'other') {
        return this.otherContainerExt;
      }
      return this.outputChoice;
    }
    return 'm4a';
  }

  private batchOutputName(itemName: string, ext: string, index: number): string {
    const dot = itemName.lastIndexOf('.');
    const base = dot > 0 ? itemName.substring(0, dot) : itemName;
    return `${base}_out_${index + 1}.${ext}`;
  }

  private primaryActionLabel(): string {
    if (this.hasPendingBatchSave) {
      return `保存全部（${this.pendingBatchSaveCount}）`;
    }
    if (this.hasPendingSave) {
      return '保存';
    }
    if (this.batchSwitchOn) {
      if (this.batchItems.length === 0) {
        return '批量队列为空';
      }
      return `开始批量转码（${this.batchItems.length}）`;
    }
    if (!this.hasMedia) {
      return '请先选择文件';
    }
    if (!this.isConfigurationValid()) {
      return this.configurationWarning().length > 0 ? '当前配置不支持' : '编码/封装不兼容';
    }
    return '开始转码';
  }

  private canPrimaryAction(): boolean {
    if (this.hasPendingBatchSave) {
      return !this.running && this.pendingBatchSaveCount > 0;
    }
    if (this.hasPendingSave) {
      return !this.running;
    }
    if (this.batchSwitchOn) {
      return !this.running && !this.importing && this.batchItems.length > 0;
    }
    return this.hasMedia && this.isConfigurationValid() && !this.importing;
  }

  private onPrimaryAction(): void {
    if (this.hasPendingBatchSave) {
      this.savePendingBatchOutputs();
    } else if (this.hasPendingSave) {
      this.savePendingOutput();
    } else if (this.batchSwitchOn) {
      this.startBatchTranscode();
    } else {
      this.startTranscode();
    }
  }

  private async startBatchTranscode(): Promise<void> {
    if (this.running || this.batchRunning || this.batchItems.length === 0) {
      this.batchSwitchOn = false;
      return;
    }
    if (this.hasPendingBatchSave) {
      this.toast('请先保存上一批结果');
      return;
    }
    this.batchSwitchOn = true;
    this.discardPendingSave();
    const context = getContext(this) as common.UIAbilityContext;
    this.lastOutputFolderPath = '';
    let directFolder: OutputFolder | undefined = undefined;
    let directNative = false;
    if (this.isDesktopLayout()) {
      try {
        directFolder = await FileService.prepareDateOutputFolder(context);
        if (directFolder !== undefined) {
          directNative = await TranscodeService.testWritablePath(directFolder.path);
          this.lastOutputFolderPath = directFolder.path;
          this.appendLog(`宽屏输出目录: ${directFolder.path}`);
          if (!directNative) {
            this.appendLog('FFmpeg 原生不能直写该目录，改为每项编码后一次落盘拷贝。');
          }
        }
      } catch (err) {
        this.appendLog(`[警告] 无法准备直存目录，回退批量保存框: ${(err as Error).message ?? '未知错误'}`);
      }
    }
    this.batchRunning = true;
    this.running = true;
    this.progress = 0;
    this.lastOutputName = '';
    this.statusText = '批量转码准备中...';
    const total = this.batchItems.length;
    const pending: BatchOutput[] = [];
    this.appendLog(directFolder !== undefined
      ? `开始批量转码：${total} 个文件，输出到 ${directFolder.path}。`
      : `开始批量转码：${total} 个文件，完成后一次性选择保存位置。`);

    let success = 0;
    let failed = 0;
    let cancelled = false;
    for (let index = 0; index < total; index++) {
      if (this.abortController !== undefined && this.abortController.signal.aborted) {
        cancelled = true;
        break;
      }
      const item = this.batchItems[index];
      if (item === undefined) {
        continue;
      }
      const itemId = item.id;
      let inputPath = '';
      let sandboxOutput = '';
      let encodeOutput = '';
      this.selectedBatchItemId = itemId;
      this.updateBatchItem(itemId, '准备中', 0, '',
        directFolder !== undefined ? directFolder.path : '');
      this.statusText = `批量转码 ${index + 1}/${total} · 准备`;
      this.progress = Math.round(index * 100 / total);
      try {
        inputPath = FileService.makeSandboxInputPath(context, item.name);
        const copyController = new FFAbortController();
        this.abortController = copyController;
        await FileService.copyUriToSandbox(item.uri, inputPath, (progress: CopyProgress) => {
          const percent = progress.total > 0 ? Math.round(progress.copied * 100 / progress.total) : 0;
          this.updateBatchItem(itemId, '导入中', percent, '');
        }, () => copyController.signal.aborted);
        if (copyController.signal.aborted) {
          throw new Error('用户取消');
        }

        this.statusText = `批量转码 ${index + 1}/${total} · 探测媒体`;
        const size = FileService.getFileSize(inputPath);
        const media = await TranscodeService.probe(inputPath, item.name, size);
        if (!media.hasVideo && !media.hasAudio) {
          throw new Error('文件不包含音视频轨道');
        }
        if (this.isVvcMedia(media) && !this.h266DecodeSupported &&
          this.activeVideoCodecFor(media) !== 'copy') {
          throw new Error('当前设备不支持 H.266 硬解');
        }
        this.media = media;
        this.hasMedia = true;
        this.inputSandboxPath = inputPath;
        const ext = this.batchExtensionFor(media);
        const finalName = this.batchOutputName(item.name, ext, index);
        const candidates = this.batchCandidateSettings(media, ext);
        const span = 100 / total;
        const baseProgress = index * span;
        let itemDone = false;
        let attemptError: Error = new Error('批量转换失败');
        for (let ci = 0; ci < candidates.length && !itemDone; ci++) {
          const settings = candidates[ci];
          const attemptLabel = `${settings.hardwareDecode ? '硬解' : '软解'}+${settings.videoCodec}`;
          this.updateBatchItem(itemId, '转换中', 0, ci > 0 ? `回落 ${attemptLabel}` : '');
          sandboxOutput = directFolder !== undefined && directNative
            ? `${directFolder.path}/${finalName}` : FileService.makeSandboxOutputPath(context, ext);
          encodeOutput = sandboxOutput;
          let encodeSettings = settings;
          const nativeAudio = this.isNativeAudioCodec(settings.audioCodec);
          const hardwareEncode = this.isHardwareVideoCodec(settings.videoCodec);
          if (!nativeAudio && !this.isAudioOnlyModeFor(media) && hardwareEncode &&
            (ext === 'mkv' || ext === 'mp4' || ext === 'mov')) {
            encodeOutput = FileService.makeSandboxOutputPath(context, 'mp4');
            encodeSettings = this.cloneSettings(settings);
            encodeSettings.outputFormat = 'mp4';
            encodeSettings.audioMode = 'none';
            encodeSettings.audioCodec = '';
          }
          try {
            if (nativeAudio) {
              await this.runNativeAudioEncode(context, inputPath, settings, sandboxOutput,
                media.durationMs, baseProgress, span, (percent: number) => {
                  this.updateBatchItem(itemId, '转换中', percent,
                    ci > 0 ? `回落 ${attemptLabel}` : '');
                  this.statusText = `批量转码 ${index + 1}/${total} · ${percent}%`;
                });
            } else {
              encodeOutput = await this.runEncodeWithFallback(context, encodeOutput, encodeSettings,
                media.durationMs, encodeOutput !== sandboxOutput, baseProgress, span,
                (percent: number) => {
                  this.updateBatchItem(itemId, '转换中', percent,
                    ci > 0 ? `回落 ${attemptLabel}` : '');
                  this.statusText = `批量转码 ${index + 1}/${total} · ${percent}%`;
                });

              if (encodeOutput !== sandboxOutput) {
                this.statusText = `批量转码 ${index + 1}/${total} · 重新封装`;
                const remuxCommand = TranscodeService.buildRemuxCommand(
                  encodeOutput, inputPath, sandboxOutput, settings);
                this.appendLog('$ ' + remuxCommand.join(' '));
                const remuxController = new FFAbortController();
                this.abortController = remuxController;
                await TranscodeService.run(remuxCommand, 0, remuxController, () => {
                }, (line: string) => this.appendLog(line));
              }
            }

            if (directFolder !== undefined) {
              if (!directNative) {
                const folderPath = FileService.ensureOutputFolder(directFolder);
                if (folderPath.length === 0) {
                  throw new Error('SAVE_FAILED:输出日期目录不可用');
                }
                const finalPath = `${folderPath}/${finalName}`;
                this.statusText = `批量转码 ${index + 1}/${total} · 写入输出目录`;
                try {
                  await FileService.copySandboxToDocumentPath(sandboxOutput, finalPath);
                } catch (copyErr) {
                  throw new Error(`SAVE_FAILED:${(copyErr as Error).message ?? '写入输出目录失败'}`);
                }
              }
              this.updateBatchItem(itemId, '完成', 100, finalName, directFolder.path);
              success += 1;
              this.progress = Math.round((index + 1) * 100 / total);
              this.appendLog(`完成批量项 ${index + 1}/${total}: ${finalName}`);
              if (directNative) {
                if (encodeOutput === sandboxOutput) {
                  encodeOutput = '';
                }
                sandboxOutput = '';
              }
            } else {
              const pendingOutput = new BatchOutput();
              pendingOutput.itemId = itemId;
              pendingOutput.path = sandboxOutput;
              pendingOutput.name = finalName;
              pendingOutput.ext = ext;
              pendingOutput.kind = this.isAudioOnlyModeFor(media) ? '音频' : '视频';
              pending.push(pendingOutput);
              this.updateBatchItem(itemId, '待保存', 100, finalName);
              success += 1;
              this.progress = Math.round((index + 1) * 100 / total);
              this.appendLog(`转码完成批量项 ${index + 1}/${total}: ${finalName}`);
              if (encodeOutput === sandboxOutput) {
                encodeOutput = '';
              }
              sandboxOutput = '';
            }
            itemDone = true;
          } catch (attemptErr) {
            const error = attemptErr as Error;
            if (this.isUserCancelled(error)) {
              throw error;
            }
            attemptError = error;
            if ((error.message ?? '').startsWith('SAVE_FAILED:')) {
              this.appendLog(`[错误] ${item.name} 保存失败，不再尝试其他编码器: ${this.friendlyError(error)}`);
              break;
            }
            this.appendLog(`[警告] ${item.name} 使用 ${attemptLabel} 失败: ${this.friendlyError(error)}`);
            if (encodeOutput.length > 0 && encodeOutput !== sandboxOutput) {
              FileService.cleanup([encodeOutput]);
            }
            if (sandboxOutput.length > 0) {
              FileService.cleanup([sandboxOutput]);
            }
            encodeOutput = '';
            sandboxOutput = '';
          }
        }
        if (!itemDone) {
          throw attemptError;
        }
      } catch (err) {
        const error = err as Error;
        if (this.isUserCancelled(error)) {
          this.updateBatchItem(itemId, '已取消', 0, '');
          cancelled = true;
          break;
        }
        failed += 1;
        const message = this.friendlyError(error);
        this.updateBatchItem(itemId, '失败', 0, message);
        this.appendLog(`[错误] 批量项失败 ${item.name}: ${message}`);
      } finally {
        if (inputPath.length > 0) {
          FileService.cleanup([inputPath]);
        }
        if (encodeOutput.length > 0 && encodeOutput !== sandboxOutput) {
          FileService.cleanup([encodeOutput]);
        }
        if (sandboxOutput.length > 0) {
          FileService.cleanup([sandboxOutput]);
        }
      }
    }

    this.pendingBatchOutputs = pending;
    this.pendingBatchSaveCount = pending.length;
    this.hasPendingBatchSave = pending.length > 0;
    this.batchRunning = false;
    this.batchSwitchOn = false;
    this.running = false;
    this.abortController = undefined;
    this.progress = 100;
    if (directFolder !== undefined) {
      this.statusText = cancelled ? `批量转码已取消：成功 ${success}，失败 ${failed}，输出 ${directFolder.path}` :
        `批量转码完成：成功 ${success}，失败 ${failed}，输出 ${directFolder.path}`;
    } else {
      this.statusText = cancelled ? `批量转码已取消：成功 ${success}，失败 ${failed}` :
        `批量转码完成：成功 ${success}，失败 ${failed}`;
    }
    this.appendLog(this.statusText);
    if (directFolder !== undefined) {
      this.toast(this.statusText);
    } else if (pending.length > 0 && !cancelled) {
      await this.savePendingBatchOutputs();
    } else if (pending.length > 0) {
      this.statusText = `${this.statusText}，结果已保留，可点击“保存全部”`;
      this.toast('批量已取消，已完成的结果已保留');
    } else {
      this.toast(this.statusText);
    }
  }

  private async savePendingBatchOutputs(): Promise<void> {
    if (this.running || !this.hasPendingBatchSave || this.pendingBatchOutputs.length === 0) {
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const outputs = this.pendingBatchOutputs.slice();
    const names = outputs.map((item: BatchOutput) => item.name);
    this.running = true;
    this.statusText = `请选择批量保存位置（${outputs.length} 个文件）...`;
    try {
      const uris = await FileService.pickSaveMany(context, names);
      if (uris.length === 0) {
        this.statusText = '已取消保存，批量结果仍保留';
        this.appendLog('已取消批量保存，结果保留在缓存中。');
        this.toast('结果已保留，可点击“保存全部”重试');
        return;
      }
      if (uris.length < outputs.length) {
        throw new Error(`系统只返回了 ${uris.length}/${outputs.length} 个保存位置`);
      }
      const remaining: BatchOutput[] = [];
      let saved = 0;
      for (let i = 0; i < outputs.length; i++) {
        const output = outputs[i];
        try {
          this.statusText = `正在保存 ${i + 1}/${outputs.length}：${output.name}`;
          await FileService.copySandboxToUri(output.path, uris[i]);
          FileService.cleanup([output.path]);
          this.updateBatchItem(output.itemId, '完成', 100, output.name);
          saved += 1;
        } catch (err) {
          remaining.push(output);
          this.updateBatchItem(output.itemId, '保存失败', 100, output.name);
          this.appendLog(`[错误] 保存失败 ${output.name}: ${(err as Error).message ?? '未知错误'}`);
        }
      }
      this.pendingBatchOutputs = remaining;
      this.pendingBatchSaveCount = remaining.length;
      this.hasPendingBatchSave = remaining.length > 0;
      this.progress = 100;
      if (remaining.length === 0) {
        this.statusText = `批量完成并保存 ${saved} 个文件`;
        this.appendLog(this.statusText);
        this.toast(this.statusText);
      } else {
        this.statusText = `已保存 ${saved} 个，${remaining.length} 个保留待重试`;
        this.appendLog(this.statusText);
        this.toast(this.statusText);
      }
    } catch (err) {
      this.statusText = '批量保存失败，结果仍保留';
      const message = (err as Error).message ?? '未知错误';
      this.appendLog(`[错误] 批量保存失败: ${message}`);
      this.toast('批量保存失败，结果已保留');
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
    this.lastOutputFolderPath = '';
    let directFolder: OutputFolder | undefined = undefined;
    let directNative = false;
    if (this.isDesktopLayout()) {
      try {
        directFolder = await FileService.prepareDateOutputFolder(context);
        if (directFolder !== undefined) {
          directNative = await TranscodeService.testWritablePath(directFolder.path);
          if (!directNative) {
            this.appendLog('直存目录不能由 FFmpeg 原生写入，改为编码后一次落盘拷贝。');
          }
        }
      } catch (err) {
        this.appendLog(`[警告] 无法准备直存目录，回退保存对话框: ${(err as Error).message ?? '未知错误'}`);
      }
    }
    const sandboxOutput = directFolder !== undefined && directNative
      ? `${directFolder.path}/${defaultName}` : FileService.makeSandboxOutputPath(context, ext);
    if (directFolder !== undefined) {
      this.lastOutputFolderPath = directFolder.path;
    }
    const settings = this.buildSettings(ext);
    const nativeAudio = this.isNativeAudioCodec(settings.audioCodec);
    let encodeOutput = sandboxOutput;
    let encodeSettings = settings;
    if (!nativeAudio && !this.isAudioOnlyMode() && this.isHardwareSelected() &&
      (ext === 'mkv' || ext === 'mp4' || ext === 'mov')) {
      encodeOutput = FileService.makeSandboxOutputPath(context, 'mp4');
      encodeSettings = this.buildSettings('mp4');
      encodeSettings.audioMode = 'none';
      encodeSettings.audioCodec = '';
    }
    const durationMs = this.media.durationMs;
    this.running = true;
    this.progress = 0;
    this.lastOutputName = '';
    this.statusText = '正在转码...';

    let keepOutput = false;
    try {
      if (nativeAudio) {
        await this.runNativeAudioEncode(context, this.inputSandboxPath, settings, sandboxOutput,
          durationMs, 0, 99);
      } else {
        encodeOutput = await this.runEncodeWithFallback(context, encodeOutput, encodeSettings,
          durationMs, encodeOutput !== sandboxOutput);

        if (encodeOutput !== sandboxOutput) {
          this.statusText = `正在重新封装 ${ext.toUpperCase()}...`;
          this.progress = 99;
          const remuxCommand = TranscodeService.buildRemuxCommand(
            encodeOutput, this.inputSandboxPath, sandboxOutput, settings);
          this.appendLog('$ ' + remuxCommand.join(' '));
          const remuxController = new FFAbortController();
          this.abortController = remuxController;
          await TranscodeService.run(remuxCommand, 0, remuxController, (progress: TranscodeProgress) => {
            this.progress = 99;
          }, (line: string) => this.appendLog(line));
        }
      }

      if (directFolder !== undefined) {
        if (!directNative) {
          const folderPath = FileService.ensureOutputFolder(directFolder);
          if (folderPath.length === 0) {
            throw new Error('输出日期目录不可用');
          }
          const finalPath = `${folderPath}/${defaultName}`;
          this.statusText = '正在写入输出文件夹...';
          await FileService.copySandboxToDocumentPath(sandboxOutput, finalPath);
        }
        this.progress = 100;
        this.statusText = `已保存到 ${directFolder.path}`;
        this.lastOutputName = defaultName;
        this.lastOutputFolderPath = directFolder.path;
        this.appendLog(`完成并保存: ${directFolder.path}/${defaultName}`);
        this.toast('转码完成，已保存到下载目录');
        keepOutput = directNative;
        return;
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
      if (this.abortController !== undefined && this.abortController.signal.aborted) {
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