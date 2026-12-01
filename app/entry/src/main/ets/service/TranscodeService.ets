import { FFmpeg, FFAbortController, FFProgressMessageParser } from '@sj/ffmpeg';
import { MediaInfo, buildMediaInfo, parseProbeResult } from '../model/MediaModels';

export class TranscodeSettings {
  hasVideo: boolean = false;
  hasAudio: boolean = false;
  videoCodec: string = 'libx264';
  inputVideoCodec: string = '';
  hardwareDecode: boolean = false;
  tenBit: boolean = false;
  tenBitMode: string = 'p010';
  inputWidth: number = 0;
  inputHeight: number = 0;
  hdr: boolean = false;
  audioMode: string = 'auto';
  audioCodec: string = '';
  audioBitRate: number = 0;
  frameRate: string = '';
  crf: number = 28;
  legacyQuality: number = 4;
  hardwareCq: number = 28;
  scaleHeight: number = 0;
  outputFormat: string = 'mp4';
}

export class TranscodeProgress {
  percent: number = 0;
  timeMs: number = 0;
  fps: number = 0;
  speed: number = 0;
  bitrate: number = 0;
  progressState: string = '';

  constructor(percent: number, timeMs: number, fps: number, speed: number, bitrate: number, progressState: string) {
    this.percent = percent;
    this.timeMs = timeMs;
    this.fps = fps;
    this.speed = speed;
    this.bitrate = bitrate;
    this.progressState = progressState;
  }
}

export class TranscodeService {
  static async probe(path: string, fileName: string, sizeBytes: number): Promise<MediaInfo> {
    let stdout = '';
    let stderr = '';
    const command: string[] = [
      'ffprobe', '-hide_banner', '-v', 'error', '-print_format', 'json',
      '-show_format', '-show_streams', path
    ];
    await FFmpeg.execute(command, {
      logCallback: (line: string) => {
        stderr += line + '\n';
      },
      outputCallback: (line: string) => {
        stdout += line;
      }
    });
    if (stdout.trim().length === 0) {
      throw new Error(stderr.trim().length > 0 ? stderr.trim() : 'ffprobe 未返回媒体信息');
    }
    const probe = parseProbeResult(stdout);
    return buildMediaInfo(probe, path, fileName, sizeBytes);
  }

  static async run(command: string[], durationMs: number, controller: FFAbortController,
    onProgress: (progress: TranscodeProgress) => void, onLog: (line: string) => void): Promise<void> {
    await FFmpeg.execute(command, {
      logCallback: onLog,
      outputCallback: onLog,
      progressCallback: (message: string) => {
        try {
          const data = FFProgressMessageParser.parse(message);
          let elapsedMs = 0;
          if (data.time_us > 0) {
            elapsedMs = data.time_us / 1000;
          }
          if (elapsedMs <= 0 && data.out_time && data.out_time.length > 0) {
            elapsedMs = TranscodeService.parseOutTimeMs(data.out_time);
          }
          if (elapsedMs <= 0 && data.time_ms > 0) {
            elapsedMs = data.time_ms;
            if (durationMs > 0 && elapsedMs > durationMs * 10) {
              elapsedMs = elapsedMs / 1000;
            }
          }
          if (elapsedMs <= 0 && data.frame > 0 && data.fps > 0) {
            elapsedMs = data.frame * 1000 / data.fps;
          }
          let percent = 0;
          if (durationMs > 0 && elapsedMs > 0) {
            percent = Math.min(99, Math.max(0, Math.round(elapsedMs * 100 / durationMs)));
          }
          onProgress(new TranscodeProgress(percent, Math.round(elapsedMs), data.fps, data.speed, data.bitrate, data.progress));
        } catch (err) {
          // Unknown progress lines are safe to ignore; the final Promise result is authoritative.
        }
      },
      signal: controller.signal
    });
  }

  static buildCommand(inputPath: string, outputPath: string, settings: TranscodeSettings): string[] {
    const cmd: string[] = ['ffmpeg', '-hide_banner', '-y'];
    if (settings.hasVideo && settings.hardwareDecode) {
      const inputCodec = settings.inputVideoCodec.toLowerCase();
      if (inputCodec.includes('265') || inputCodec.includes('hevc')) {
        cmd.push('-c:v', 'hevc_ohcodec');
      } else if (inputCodec.includes('264') || inputCodec.includes('avc')) {
        cmd.push('-c:v', 'h264_ohcodec');
      } else if (inputCodec.includes('vvc') || inputCodec.includes('266')) {
        cmd.push('-c:v', 'vvc_ohcodec');
      }
      if (settings.tenBitMode === 'surface') {
        cmd.push('-oh_surface_dec', '1');
      }
    }
    if (settings.hasVideo && settings.hardwareDecode &&
        settings.videoCodec === 'hevc_ohcodec_10' &&
        settings.tenBitMode === 'p010') {
      cmd.push('-oh_p010', '1');
    }
    cmd.push('-i', inputPath);
    cmd.push('-map', '0:v:0?', '-map', '0:a:0?');

    if (!settings.hasVideo) {
      cmd.push('-vn');
      if (settings.audioCodec === 'copy' || settings.audioMode === 'copy') {
        cmd.push('-c:a', 'copy');
      } else {
        const audioCodec = settings.audioCodec.length > 0
          ? settings.audioCodec
          : TranscodeService.audioCodecForContainer(settings.outputFormat);
        cmd.push('-c:a', audioCodec);
        if (!TranscodeService.isLosslessAudio(audioCodec)) {
          const bitrate = TranscodeService.audioBitrateArg(settings);
          if (bitrate.length > 0) {
            cmd.push('-b:a', bitrate);
          }
        }
      }
      if (settings.outputFormat === 'm4a') {
        cmd.push('-movflags', '+faststart');
      }
      cmd.push(outputPath);
      return cmd;
    }

    const codec = settings.videoCodec === 'hevc_ohcodec_10' ? 'hevc_ohcodec' : settings.videoCodec;
    if (codec === 'copy') {
      cmd.push('-c:v', 'copy');
    } else {
      cmd.push('-c:v', codec);
      if (TranscodeService.isCrfCodec(codec)) {
        if (codec === 'libaom-av1') {
          cmd.push('-crf', settings.crf.toString(), '-b:v', '0', '-cpu-used', '8', '-row-mt', '1');
        } else {
          cmd.push('-preset', 'veryfast', '-crf', settings.crf.toString());
        }
        if (codec === 'libx265' && settings.outputFormat === 'mp4') {
          cmd.push('-tag:v', 'hvc1');
        }
      } else if (TranscodeService.isLegacyCodec(codec)) {
        cmd.push('-q:v', settings.legacyQuality.toString());
        if (codec === 'mpeg1video') {
          cmd.push('-r', '25');
        }
      } else if (TranscodeService.isHardwareCodec(codec)) {
        cmd.push('-cq', settings.hardwareCq.toString());
        if (codec === 'hevc_ohcodec' && settings.outputFormat === 'mp4') {
          cmd.push('-tag:v', 'hvc1');
        }
      }
      if (settings.scaleHeight > 0) {
        cmd.push('-vf', `scale=-2:${settings.scaleHeight}`);
      }
      if (settings.videoCodec === 'hevc_ohcodec_10') {
        settings.tenBit = true;
        const surface = settings.tenBitMode === 'surface';
        cmd.push('-pix_fmt', surface ? 'nv12' : 'x2bgr10le');
        if (surface) {
          if (settings.inputWidth > 0 && settings.inputHeight > 0) {
            cmd.push('-s', `${settings.inputWidth}x${settings.inputHeight}`);
          }
          cmd.push('-enc_time_base', '1/90000');
          cmd.push('-oh_surface_enc', '1');
        }
        cmd.push('-profile:v', 'main10');
        if (settings.hdr) {
          cmd.push('-color_primaries', 'bt2020', '-color_trc', 'smpte2084',
            '-colorspace', 'bt2020nc', '-color_range', 'tv');
          cmd.push('-bsf:v', 'hevc_metadata=colour_primaries=9:transfer_characteristics=16:matrix_coefficients=9:video_full_range_flag=0:level=auto');
        } else {
          cmd.push('-color_primaries', 'bt709', '-color_trc', 'bt709',
            '-colorspace', 'bt709', '-color_range', 'tv');
        }
      } else if (!TranscodeService.isHardwareOutputCodec(codec)) {
        cmd.push('-pix_fmt', TranscodeService.pixelFormatFor(codec));
      }
      if (settings.frameRate.length > 0) {
        cmd.push('-r', settings.frameRate);
      }
    }

    if (settings.audioMode === 'none') {
      cmd.push('-an');
    } else if (settings.audioCodec === 'copy' || settings.audioMode === 'copy') {
      cmd.push('-c:a', 'copy');
    } else {
      const audioCodec = settings.audioCodec.length > 0
        ? settings.audioCodec
        : TranscodeService.audioCodecForContainer(settings.outputFormat);
      cmd.push('-c:a', audioCodec);
      if (!TranscodeService.isLosslessAudio(audioCodec)) {
        const bitrate = TranscodeService.audioBitrateArg(settings);
        if (bitrate.length > 0) {
          cmd.push('-b:a', bitrate);
        }
      }
    }

    if (TranscodeService.isFaststartContainer(settings.outputFormat)) {
      cmd.push('-movflags', '+faststart');
    }
    cmd.push(outputPath);
    return cmd;
  }

  static buildRemuxCommand(videoPath: string, audioSourcePath: string, outputPath: string,
    settings: TranscodeSettings): string[] {
    const cmd: string[] = ['ffmpeg', '-hide_banner', '-y', '-i', videoPath];
    const withAudio = settings.hasAudio && settings.audioMode !== 'none';
    if (withAudio) {
      cmd.push('-i', audioSourcePath);
    }
    cmd.push('-map', '0:v:0');
    if (withAudio) {
      cmd.push('-map', '1:a:0?');
    }
    cmd.push('-c:v', 'copy');
    if (settings.outputFormat === 'mp4' || settings.outputFormat === 'mov') {
      if (settings.videoCodec === 'hevc_ohcodec' || settings.videoCodec === 'hevc_ohcodec_10') {
        cmd.push('-tag:v', 'hvc1');
      }
      cmd.push('-movflags', '+faststart');
    }
    if (withAudio) {
      if (settings.audioCodec === 'copy' || settings.audioMode === 'copy') {
        cmd.push('-c:a', 'copy');
      } else {
        const audioCodec = settings.audioCodec.length > 0
          ? settings.audioCodec
          : TranscodeService.audioCodecForContainer(settings.outputFormat);
        cmd.push('-c:a', audioCodec);
        if (!TranscodeService.isLosslessAudio(audioCodec)) {
          const bitrate = TranscodeService.audioBitrateArg(settings);
          if (bitrate.length > 0) {
            cmd.push('-b:a', bitrate);
          }
        }
      }
    }
    cmd.push(outputPath);
    return cmd;
  }

  static async listEncoders(onLog: (line: string) => void): Promise<void> {
    await FFmpeg.execute(['ffmpeg', '-hide_banner', '-encoders'], {
      logCallback: onLog,
      outputCallback: onLog
    });
  }

  static async generateTestClip(outputPath: string, onLog: (line: string) => void): Promise<void> {
    const command: string[] = [
      'ffmpeg', '-hide_banner', '-y',
      '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=30',
      '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=44100',
      '-t', '5',
      '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '28', '-pix_fmt', 'yuv420p',
      '-c:a', 'aac', '-b:a', '96k',
      outputPath
    ];
    await FFmpeg.execute(command, {
      logCallback: onLog,
      outputCallback: onLog
    });
  }

  private static parseOutTimeMs(value: string): number {
    const parts = value.trim().split(':');
    if (parts.length !== 3) {
      return 0;
    }
    const hours = parseInt(parts[0], 10);
    const minutes = parseInt(parts[1], 10);
    const seconds = parseFloat(parts[2]);
    if (isNaN(hours) || isNaN(minutes) || isNaN(seconds)) {
      return 0;
    }
    return Math.round((hours * 3600 + minutes * 60 + seconds) * 1000);
  }

  private static isCrfCodec(codec: string): boolean {
    return codec === 'libx264' || codec === 'libx265' || codec === 'libaom-av1';
  }

  private static isLegacyCodec(codec: string): boolean {
    return codec === 'mpeg4' || codec === 'mpeg2video' || codec === 'mpeg1video' || codec === 'mjpeg';
  }

  private static isHardwareCodec(codec: string): boolean {
    return TranscodeService.isHardwareOutputCodec(codec);
  }

  private static isHardwareOutputCodec(codec: string): boolean {
    return codec === 'h264_ohcodec' || codec === 'hevc_ohcodec' || codec === 'hevc_ohcodec_10';
  }

  private static pixelFormatFor(codec: string): string {
    if (codec === 'mjpeg') {
      return 'yuvj420p';
    }
    if (TranscodeService.isHardwareCodec(codec)) {
      return 'nv12';
    }
    return 'yuv420p';
  }

  private static audioCodecForContainer(ext: string): string {
    switch (ext) {
      case 'avi':
        return 'libmp3lame';
      case 'mpg':
        return 'mp2';
      case 'webm':
        return 'libopus';
      case 'mp3':
        return 'libmp3lame';
      case 'flac':
        return 'flac';
      case 'wav':
        return 'pcm_s16le';
      case 'ogg':
        return 'libopus';
      case 'ac3':
        return 'ac3';
      case 'opus':
        return 'libopus';
      case 'm4a':
        return 'aac';
      default:
        return 'aac';
    }
  }

  private static audioBitrateArg(settings: TranscodeSettings): string {
    if (settings.audioMode === 'auto') {
      if (settings.audioBitRate > 0) {
        return `${Math.round(settings.audioBitRate / 1000)}k`;
      }
      return '';
    }
    return settings.audioMode;
  }

  private static isLosslessAudio(codec: string): boolean {
    return codec === 'flac' || codec === 'pcm_s16le';
  }

  private static isFaststartContainer(ext: string): boolean {
    return ext === 'mp4' || ext === 'mov' || ext === 'm4a';
  }
}