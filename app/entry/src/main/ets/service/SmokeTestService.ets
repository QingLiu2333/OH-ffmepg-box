import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { FFmpeg } from '@sj/ffmpeg';
import ohcaps from 'libohcaps.so';
import { TranscodeService, TranscodeSettings } from './TranscodeService';

class SmokeCase {
  videoCodec: string = '';
  container: string = '';
  audioCodec: string = '';
  audioMode: string = 'auto';
  sampleRate: number = 0;
  bitDepth: number = 16;
  channelMode: string = 'stereo';
  audioOnly: boolean = false;
  label: string = '';
}

class ProbeStream {
  codec_type?: string;
  codec_name?: string;
  sample_rate?: string;
  channels?: number;
  sample_fmt?: string;
  bits_per_raw_sample?: string;
  width?: number;
  height?: number;
  duration?: string;
}

class ProbeFormat {
  duration?: string;
  format_name?: string;
}

class ProbeResult {
  streams: ProbeStream[] = [];
  format: ProbeFormat = new FormatInfo();
}

class FormatInfo {
  duration?: string;
  format_name?: string;
}

class NativeCase {
  codec: string = '';
  sampleRate: number = 44100;
  bitDepth: number = 16;
  channelMode: string = 'stereo';
  bitrate: number = 128000;
  label: string = '';
}

class OacProbeResult {
  valid: boolean = false;
  sampleRate: number = 0;
  channels: number = 0;
  packets: number = 0;
  samples: number = 0;
  durationMs: number = 0;
}

export class SmokeResult {
  total: number = 0;
  passed: number = 0;
  failed: number = 0;
  failures: string[] = [];
  resultPath: string = '';
  summaryPath: string = '';
}

export class SmokeTestService {
  private static readonly VIDEO_MATRIX: string[][] = [
    ['libx264', 'mp4', 'mkv', 'avi', 'mov', 'ts'],
    ['libx265', 'mp4', 'mkv', 'mov', 'ts'],
    ['libaom-av1', 'mp4', 'mkv', 'webm'],
    ['mpeg4', 'mp4', 'mkv', 'avi', 'mpg', 'mov', 'ts'],
    ['mpeg2video', 'mkv', 'avi', 'mpg', 'mov', 'ts'],
    ['mpeg1video', 'mkv', 'avi', 'mpg'],
    ['mjpeg', 'mkv', 'avi', 'mov'],
    ['rv20', 'rm']
  ];
  private static readonly ENCODE_AUDIO: string[] = ['aac', 'libmp3lame', 'ac3', 'flac', 'libopus', 'pcm_s16le'];

  static async run(context: common.UIAbilityContext,
    onLog: (line: string) => void,
    onProgress: (done: number, total: number, label: string) => void): Promise<SmokeResult> {
    const root = `${context.filesDir}/smoke-test`;
    SmokeTestService.ensureDir(root);
    const source = `${root}/source.mp4`;
    const outputDir = `${root}/outputs`;
    SmokeTestService.ensureDir(outputDir);
    const resultPath = `${root}/results.csv`;
    const summaryPath = `${root}/summary.txt`;
    SmokeTestService.resetFile(resultPath);
    SmokeTestService.appendLine(resultPath,
      'case,video,container,audio,container_audio,sample_rate,bit_depth,channel,result,detail');

    onLog(`软编冒烟测试目录: ${root}`);
    onLog('生成 1 秒测试源：H.264 + AAC 48k 双声道...');
    await SmokeTestService.runCommand([
      'ffmpeg', '-hide_banner', '-y',
      '-f', 'lavfi', '-i', 'testsrc2=size=240x160:rate=10',
      '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000',
      '-t', '1', '-shortest',
      '-c:v', 'libx264', '-preset', 'ultrafast', '-crf', '28', '-pix_fmt', 'yuv420p',
      '-c:a', 'aac', '-b:a', '128k', '-ac', '2',
      source
    ], undefined);
    onLog(`测试源已生成: ${SmokeTestService.fileSize(source)} bytes`);

    const cases = SmokeTestService.buildCases();
    const nativeCases = SmokeTestService.buildNativeCases();
    const result = new SmokeResult();
    result.total = cases.length + nativeCases.length;
    result.resultPath = resultPath;
    result.summaryPath = summaryPath;
    onLog(`开始组合测试，共 ${result.total} 个用例。`);

    for (let i = 0; i < cases.length; i++) {
      const item = cases[i];
      onProgress(i + 1, result.total, item.label);
      onLog(`[${i + 1}/${result.total}] ${item.label}`);
      let detail = '';
      let ok = false;
      const output = `${outputDir}/case_${i + 1}.${item.container}`;
      try {
        const settings = SmokeTestService.settingsFor(item);
        const command = TranscodeService.buildCommand(source, output, settings);
        await SmokeTestService.runCommand(command, undefined);
        const probe = await SmokeTestService.probe(output);
        detail = SmokeTestService.verify(item, probe, output);
        await SmokeTestService.decodeCheck(output);
        ok = detail.length === 0;
        if (ok) {
          detail = 'ok';
        }
      } catch (err) {
        detail = SmokeTestService.errorText(err);
        ok = false;
      }
      if (ok) {
        result.passed += 1;
      } else {
        result.failed += 1;
        result.failures.push(`${item.label}: ${detail}`);
        onLog(`  失败: ${detail}`);
      }
      SmokeTestService.appendLine(resultPath,
        `${i + 1},${item.videoCodec},${item.container},${item.audioCodec},` +
          `${SmokeTestService.containerAudio(item.container, item.audioCodec)},` +
          `${item.sampleRate},${item.bitDepth},${item.channelMode},${ok ? 'PASS' : 'FAIL'},` +
          `${SmokeTestService.csvEscape(detail)}`);
    }

    for (let i = 0; i < nativeCases.length; i++) {
      const item = nativeCases[i];
      const caseNo = cases.length + i + 1;
      onProgress(caseNo, result.total, item.label);
      onLog(`[${caseNo}/${result.total}] ${item.label}`);
      let detail = '';
      try {
        detail = await SmokeTestService.runNativeCase(source, outputDir, caseNo, item);
      } catch (err) {
        detail = SmokeTestService.errorText(err);
      }
      const ok = detail.length === 0;
      if (ok) {
        result.passed += 1;
      } else {
        result.failed += 1;
        result.failures.push(`${item.label}: ${detail}`);
        onLog(`  失败: ${detail}`);
      }
      SmokeTestService.appendLine(resultPath,
        `${caseNo},native,${item.codec},${item.codec},${item.codec},` +
          `${item.sampleRate},${item.bitDepth},${item.channelMode},${ok ? 'PASS' : 'FAIL'},` +
          `${SmokeTestService.csvEscape(detail.length === 0 ? 'ok' : detail)}`);
    }

    const lines: string[] = [];
    lines.push(`total=${result.total}`);
    lines.push(`passed=${result.passed}`);
    lines.push(`failed=${result.failed}`);
    lines.push(`result=${resultPath}`);
    for (const failure of result.failures) {
      lines.push(`FAIL ${failure}`);
    }
    SmokeTestService.writeText(summaryPath, lines.join('\n') + '\n');
    onLog(`软编冒烟测试完成：通过 ${result.passed}，失败 ${result.failed}`);
    onLog(`结果: ${resultPath}`);
    onLog(`汇总: ${summaryPath}`);
    return result;
  }

  private static buildNativeCases(): NativeCase[] {
    const cases: NativeCase[] = [];
    const apeSpecs: number[][] = [
      [44100, 16, 0], [48000, 16, 0], [96000, 24, 0],
      [44100, 8, 0], [44100, 16, 1], [44100, 16, 5]
    ];
    const channelModes: string[] = ['stereo', 'left', 'right', 'mix_left', 'mix_right', 'mix_both'];
    for (const spec of apeSpecs) {
      const item = new NativeCase();
      item.codec = 'ape';
      item.sampleRate = spec[0];
      item.bitDepth = spec[1];
      item.channelMode = channelModes[spec[2]];
      item.label = `native / APE / ${item.sampleRate}Hz / ${item.bitDepth}bit / ${item.channelMode}`;
      cases.push(item);
    }
    for (const bitrate of [96000, 128000, 192000, 320000]) {
      const item = new NativeCase();
      item.codec = 'oac';
      item.sampleRate = 48000;
      item.bitDepth = 16;
      item.channelMode = 'stereo';
      item.bitrate = bitrate;
      item.label = `native / OAC / 48kHz / ${bitrate / 1000}k`;
      cases.push(item);
    }
    return cases;
  }

  private static async runNativeCase(source: string, outputDir: string,
    caseNo: number, item: NativeCase): Promise<string> {
    const pcm = `${outputDir}/native_${caseNo}.pcm`;
    const output = `${outputDir}/native_${caseNo}.${item.codec}`;
    const settings = new TranscodeSettings();
    settings.hasVideo = false;
    settings.hasAudio = true;
    settings.audioCodec = item.codec;
    settings.audioSampleRate = item.sampleRate;
    settings.audioBitDepth = item.bitDepth;
    settings.audioChannelMode = item.channelMode;
    settings.audioBitRate = item.bitrate;
    try {
      await SmokeTestService.runCommand(
        TranscodeService.buildPcmExtractCommand(source, pcm, settings), undefined);
      const pcmBytes = SmokeTestService.fileSize(pcm);
      if (pcmBytes <= 0) {
        return 'PCM 输入为空';
      }
      if (item.codec === 'ape') {
        const channels = TranscodeService.nativeAudioChannels(settings);
        await ohcaps.encodeApe(pcm, output, item.sampleRate, channels, item.bitDepth, 3000, pcmBytes);
        const probe = await SmokeTestService.probe(output);
        let audio: ProbeStream | undefined = undefined;
        for (const stream of probe.streams) {
          if (stream.codec_type === 'audio') {
            audio = stream;
            break;
          }
        }
        if (audio === undefined || audio.codec_name !== 'ape') {
          return 'APE 输出缺少有效的 ape 音频轨道';
        }
        if (parseInt(audio.sample_rate ?? '0') !== item.sampleRate) {
          return `APE 采样率 ${audio.sample_rate} != ${item.sampleRate}`;
        }
        if ((audio.channels ?? 0) !== channels) {
          return `APE 声道 ${audio.channels} != ${channels}`;
        }
        await SmokeTestService.decodeCheck(output);
      } else {
        await ohcaps.encodeOac(pcm, output, 2, item.bitrate, pcmBytes);
        const raw = await ohcaps.probeOac(output);
        const info = JSON.parse(raw) as OacProbeResult;
        if (!info.valid || info.samples <= 0 || info.packets <= 0) {
          return 'OAC 解码校验失败';
        }
        if (info.sampleRate !== 48000 || info.channels !== 2) {
          return `OAC 参数异常 ${info.sampleRate}Hz/${info.channels}ch`;
        }
      }
      return '';
    } finally {
      try {
        fs.unlinkSync(pcm);
      } catch (err) {
      }
    }
  }

  private static buildCases(): SmokeCase[] {
    const cases: SmokeCase[] = [];
    for (const row of SmokeTestService.VIDEO_MATRIX) {
      const codec = row[0];
      for (let c = 1; c < row.length; c++) {
        const container = row[c];
        const audios = SmokeTestService.audioChoices(container);
        for (const audioCodec of audios) {
          const item = new SmokeCase();
          item.videoCodec = codec;
          item.container = container;
          item.audioCodec = audioCodec;
          item.audioMode = audioCodec === 'auto' ? 'auto' : (audioCodec === 'copy' ? 'copy' : '128k');
          item.label = `${codec} / ${container} / ${audioCodec}`;
          cases.push(item);
        }
      }
    }

    const losslessVariants: number[][] = [
      [44100, 16, 0], [48000, 16, 0], [96000, 16, 0], [192000, 16, 0],
      [44100, 8, 0], [44100, 24, 0],
      [44100, 16, 1], [44100, 16, 2], [44100, 16, 3], [44100, 16, 4], [44100, 16, 5]
    ];
    const losslessCodecs: string[] = ['flac', 'pcm_s16le'];
    const channelModes: string[] = ['stereo', 'left', 'right', 'mix_left', 'mix_right', 'mix_both'];
    for (const codec of losslessCodecs) {
      for (const variant of losslessVariants) {
        if (codec === 'flac' && variant[1] === 8) {
          continue;
        }
        const item = new SmokeCase();
        item.videoCodec = 'libx264';
        item.container = 'mkv';
        item.audioCodec = codec;
        item.audioMode = '128k';
        item.sampleRate = variant[0];
        item.bitDepth = variant[1];
        item.channelMode = channelModes[variant[2]];
        item.label = `lossless / ${codec} / ${variant[0]}Hz / ${variant[1]}bit / ${item.channelMode}`;
        cases.push(item);
      }
    }

    const audioOnly = new SmokeCase();
    audioOnly.videoCodec = '';
    audioOnly.container = 'flac';
    audioOnly.audioCodec = 'flac';
    audioOnly.audioMode = '128k';
    audioOnly.sampleRate = 48000;
    audioOnly.bitDepth = 24;
    audioOnly.channelMode = 'mix_both';
    audioOnly.audioOnly = true;
    audioOnly.label = 'audio-only / flac / 48kHz / 24bit / mix_both';
    cases.push(audioOnly);

    const audioOnlyWav = new SmokeCase();
    audioOnlyWav.videoCodec = '';
    audioOnlyWav.container = 'wav';
    audioOnlyWav.audioCodec = 'pcm_s16le';
    audioOnlyWav.audioMode = '128k';
    audioOnlyWav.sampleRate = 44100;
    audioOnlyWav.bitDepth = 16;
    audioOnlyWav.channelMode = 'stereo';
    audioOnlyWav.audioOnly = true;
    audioOnlyWav.label = 'audio-only / pcm_s16le / 44.1kHz / 16bit / stereo';
    cases.push(audioOnlyWav);
    return cases;
  }

  private static audioChoices(container: string): string[] {
    const list: string[] = ['auto'];
    if (SmokeTestService.copyAudioAllowed(container)) {
      list.push('copy');
    }
    for (const codec of SmokeTestService.ENCODE_AUDIO) {
      if (SmokeTestService.audioCompatible(codec, container)) {
        list.push(codec);
      }
    }
    return list;
  }

  private static copyAudioAllowed(container: string): boolean {
    return container === 'mp4' || container === 'mkv' || container === 'mov' || container === 'ts';
  }

  private static audioCompatible(codec: string, container: string): boolean {
    switch (codec) {
      case 'aac':
        return container === 'mp4' || container === 'mkv' || container === 'mov' || container === 'ts';
      case 'libmp3lame':
        return container === 'mp4' || container === 'mkv' || container === 'mov' ||
          container === 'avi' || container === 'mpg' || container === 'ts';
      case 'ac3':
        return container === 'mp4' || container === 'mkv' || container === 'mov' ||
          container === 'avi' || container === 'mpg' || container === 'ts' || container === 'rm';
      case 'flac':
        return container === 'mp4' || container === 'mkv';
      case 'libopus':
        return container === 'mp4' || container === 'mkv' || container === 'webm';
      case 'pcm_s16le':
        return container === 'mkv' || container === 'mov' || container === 'avi';
      default:
        return false;
    }
  }

  private static containerAudio(container: string, audioCodec: string): string {
    if (audioCodec === 'copy') {
      return 'aac(copy)';
    }
    if (audioCodec === 'auto') {
      switch (container) {
        case 'webm': return 'opus';
        case 'avi': return 'mp3';
        case 'mpg': return 'mp2';
        case 'rm': return 'ac3';
        case 'wav': return 'pcm_s16le';
        case 'flac': return 'flac';
        default: return 'aac';
      }
    }
    return audioCodec;
  }

  private static settingsFor(item: SmokeCase): TranscodeSettings {
    const settings = new TranscodeSettings();
    settings.hasVideo = !item.audioOnly;
    settings.hasAudio = true;
    settings.videoCodec = item.audioOnly ? 'copy' : item.videoCodec;
    settings.outputFormat = item.container;
    settings.hardwareDecode = false;
    settings.hdr = false;
    settings.tenBitMode = 'p010';
    settings.crf = 32;
    settings.legacyQuality = 6;
    settings.scaleHeight = 0;
    settings.frameRate = '';
    settings.audioMode = item.audioMode;
    settings.audioCodec = item.audioCodec === 'auto' ? '' : item.audioCodec;
    settings.audioBitRate = 128000;
    settings.audioSampleRate = item.sampleRate;
    settings.audioBitDepth = item.bitDepth;
    settings.audioChannelMode = item.channelMode;
    return settings;
  }

  private static async probe(path: string): Promise<ProbeResult> {
    const stdout = await SmokeTestService.runCommand([
      'ffprobe', '-hide_banner', '-v', 'error', '-print_format', 'json',
      '-show_streams', '-show_format', path
    ], true);
    return JSON.parse(stdout) as ProbeResult;
  }

  private static verify(item: SmokeCase, probe: ProbeResult, output: string): string {
    if (SmokeTestService.fileSize(output) <= 0) {
      return '输出文件为空';
    }
    let video: ProbeStream | undefined = undefined;
    let audio: ProbeStream | undefined = undefined;
    for (const stream of probe.streams) {
      if (stream.codec_type === 'video' && video === undefined) {
        video = stream;
      }
      if (stream.codec_type === 'audio' && audio === undefined) {
        audio = stream;
      }
    }
    if (!item.audioOnly) {
      if (video === undefined) {
        return '缺少视频轨道';
      }
      const expectedVideo = SmokeTestService.expectedVideoCodec(item.videoCodec);
      if (video.codec_name !== expectedVideo) {
        return `视频编码 ${video.codec_name} != ${expectedVideo}`;
      }
      if ((video.width ?? 0) <= 0 || (video.height ?? 0) <= 0) {
        return '视频尺寸无效';
      }
    }
    if (audio === undefined) {
      return '缺少音频轨道';
    }
    const expectedName = SmokeTestService.expectedAudioName(item);
    if (audio.codec_name !== expectedName) {
      return `音频编码 ${audio.codec_name} != ${expectedName}`;
    }
    if (item.sampleRate > 0 && parseInt(audio.sample_rate ?? '0') !== item.sampleRate) {
      return `采样率 ${audio.sample_rate} != ${item.sampleRate}`;
    }
    if (item.sampleRate > 0 && item.bitDepth > 0) {
      const expectedFmt = item.bitDepth <= 8 ? 'u8' : (item.bitDepth >= 24 ? 's32' : 's16');
      if (audio.sample_fmt !== expectedFmt) {
        return `采样格式 ${audio.sample_fmt} != ${expectedFmt}`;
      }
      if (item.audioCodec === 'flac' && item.bitDepth >= 24) {
        if (parseInt(audio.bits_per_raw_sample ?? '0') !== 24) {
          return `FLAC 位深 ${audio.bits_per_raw_sample} != 24`;
        }
      }
    }
    if (item.channelMode === 'left' || item.channelMode === 'right') {
      if ((audio.channels ?? 0) !== 1) {
        return `单声道用例输出 ${audio.channels} 声道`;
      }
    } else if (item.channelMode.length > 0 && (audio.channels ?? 0) !== 2) {
      return `双声道用例输出 ${audio.channels} 声道`;
    }
    const duration = parseFloat(probe.format.duration ?? '0');
    if (!isNaN(duration) && duration <= 0) {
      return '输出时长无效';
    }
    return '';
  }

  private static expectedAudioName(item: SmokeCase): string {
    if (item.audioCodec === 'pcm_s16le') {
      if (item.bitDepth <= 8) {
        return 'pcm_u8';
      }
      if (item.bitDepth >= 24) {
        return 'pcm_s24le';
      }
      return 'pcm_s16le';
    }
    if (item.audioCodec === 'libmp3lame') {
      return 'mp3';
    }
    if (item.audioCodec === 'libopus') {
      return 'opus';
    }
    return SmokeTestService.containerAudio(item.container, item.audioCodec).replace('(copy)', '');
  }

  private static expectedVideoCodec(codec: string): string {
    switch (codec) {
      case 'libx264': return 'h264';
      case 'libx265': return 'hevc';
      case 'libaom-av1': return 'av1';
      case 'mpeg4': return 'mpeg4';
      case 'mpeg2video': return 'mpeg2video';
      case 'mpeg1video': return 'mpeg1video';
      case 'mjpeg': return 'mjpeg';
      case 'rv20': return 'rv20';
      default: return codec;
    }
  }

  private static async decodeCheck(path: string): Promise<void> {
    await SmokeTestService.runCommand([
      'ffmpeg', '-hide_banner', '-v', 'error', '-i', path, '-f', 'null', '-'
    ], undefined);
  }

  private static async runCommand(args: string[], captureOutput: boolean = false): Promise<string> {
    let stdout = '';
    let stderr = '';
    await FFmpeg.execute(args, {
      logCallback: (line: string) => {
        stderr += line + '\n';
      },
      outputCallback: (line: string) => {
        if (captureOutput) {
          stdout += line + '\n';
        }
      }
    });
    return stdout;
  }

  private static ensureDir(path: string): void {
    try {
      fs.mkdirSync(path, true);
    } catch (err) {
    }
  }

  private static resetFile(path: string): void {
    try {
      fs.unlinkSync(path);
    } catch (err) {
    }
  }

  private static appendLine(path: string, line: string): void {
    let fd = -1;
    try {
      fd = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND).fd;
      fs.writeSync(fd, line + '\n');
    } catch (err) {
    } finally {
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (err) {
        }
      }
    }
  }

  private static writeText(path: string, text: string): void {
    let fd = -1;
    try {
      fd = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC).fd;
      fs.writeSync(fd, text);
    } catch (err) {
    } finally {
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (err) {
        }
      }
    }
  }

  private static fileSize(path: string): number {
    try {
      return fs.statSync(path).size;
    } catch (err) {
      return 0;
    }
  }

  private static csvEscape(text: string): string {
    return `"${text.replace(/"/g, '""').replace(/\r?\n/g, ' ')}"`;
  }

  private static errorText(err: Object): string {
    if (err instanceof Error) {
      return (err as Error).message ?? '未知错误';
    }
    return `${err}`;
  }
}
