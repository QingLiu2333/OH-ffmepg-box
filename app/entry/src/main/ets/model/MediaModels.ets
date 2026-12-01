export interface FFSideData {
  side_data_type?: string;
}

export interface FFStreamInfo {
  index: number;
  codec_type?: string;
  codec_name?: string;
  profile?: string;
  pix_fmt?: string;
  width?: number;
  height?: number;
  avg_frame_rate?: string;
  sample_rate?: string;
  channels?: number;
  bit_rate?: string;
  duration?: string;
  color_transfer?: string;
  color_primaries?: string;
  side_data_list?: FFSideData[];
}

export interface FFFormatInfo {
  duration?: string;
  size?: string;
  format_name?: string;
  bit_rate?: string;
}

export interface FFProbeResult {
  streams: FFStreamInfo[];
  format: FFFormatInfo;
}

export class MediaInfo {
  fileName: string = '';
  filePath: string = '';
  sizeBytes: number = 0;
  durationMs: number = 0;
  formatName: string = '';
  hasVideo: boolean = false;
  videoCodec: string = '';
  videoProfile: string = '';
  pixFmt: string = '';
  width: number = 0;
  height: number = 0;
  frameRate: string = '';
  colorTransfer: string = '';
  colorPrimaries: string = '';
  isHdr: boolean = false;
  hasAudio: boolean = false;
  audioCodec: string = '';
  sampleRate: number = 0;
  channels: number = 0;
  audioBitRate: number = 0;
}

export function parseProbeResult(jsonText: string): FFProbeResult {
  return JSON.parse(jsonText) as FFProbeResult;
}

export function buildMediaInfo(probe: FFProbeResult, filePath: string, fileName: string, sizeBytes: number): MediaInfo {
  const info = new MediaInfo();
  info.filePath = filePath;
  info.fileName = fileName;
  info.sizeBytes = sizeBytes;
  info.formatName = normalizeFormatName(probe.format.format_name ?? '');

  let video: FFStreamInfo | undefined = undefined;
  let audio: FFStreamInfo | undefined = undefined;
  for (const stream of probe.streams) {
    if (stream.codec_type === 'video' && video === undefined) {
      video = stream;
    }
    if (stream.codec_type === 'audio' && audio === undefined) {
      audio = stream;
    }
  }

  if (video !== undefined) {
    info.hasVideo = true;
    info.videoCodec = (video.codec_name ?? '').toUpperCase();
    info.videoProfile = video.profile ?? '';
    info.pixFmt = video.pix_fmt ?? '';
    info.width = video.width ?? 0;
    info.height = video.height ?? 0;
    info.frameRate = parseFrameRate(video.avg_frame_rate ?? '');
    info.colorTransfer = (video.color_transfer ?? '').toLowerCase();
    info.colorPrimaries = (video.color_primaries ?? '').toLowerCase();
    const sideData = video.side_data_list ?? [];
    const hdrSideData = sideData.some((sd: FFSideData) => {
      const type = (sd.side_data_type ?? '').toLowerCase();
      return type.includes('mastering') || type.includes('content light') || type.includes('dovi');
    });
    info.isHdr = info.colorTransfer === 'smpte2084' || info.colorTransfer === 'arib-std-b67'
      || (info.colorPrimaries === 'bt2020' && info.colorTransfer.length > 0) || hdrSideData;
  }
  if (audio !== undefined) {
    info.hasAudio = true;
    info.audioCodec = (audio.codec_name ?? '').toUpperCase();
    info.sampleRate = parseInt(audio.sample_rate ?? '0');
    info.channels = audio.channels ?? 0;
    info.audioBitRate = parseInt(audio.bit_rate ?? '0');
  }

  let seconds = parseFloat(probe.format.duration ?? '0');
  if (isNaN(seconds) || seconds <= 0) {
    seconds = parseFloat(video?.duration ?? '0');
  }
  if (isNaN(seconds) || seconds <= 0) {
    seconds = parseFloat(audio?.duration ?? '0');
  }
  info.durationMs = isNaN(seconds) || seconds <= 0 ? 0 : Math.round(seconds * 1000);
  return info;
}

function normalizeFormatName(name: string): string {
  const first = name.split(',')[0].trim().toUpperCase();
  if (first === 'MOV' || first === 'MP4') {
    return 'MP4';
  }
  if (first === 'MATROSKA') {
    return 'MKV';
  }
  if (first === 'MPEGTS') {
    return 'TS';
  }
  return first;
}

function parseFrameRate(rate: string): string {
  const parts = rate.split('/');
  if (parts.length !== 2) {
    return rate;
  }
  const numerator = parseFloat(parts[0]);
  const denominator = parseFloat(parts[1]);
  if (isNaN(numerator) || isNaN(denominator) || denominator === 0) {
    return '';
  }
  return (numerator / denominator).toFixed(2).replace(/\.00$/, '');
}

export function formatDuration(ms: number): string {
  if (ms <= 0) {
    return '--:--';
  }
  const totalSeconds = Math.floor(ms / 1000);
  const hours = Math.floor(totalSeconds / 3600);
  const minutes = Math.floor((totalSeconds % 3600) / 60);
  const seconds = totalSeconds % 60;
  const mm = minutes.toString().padStart(2, '0');
  const ss = seconds.toString().padStart(2, '0');
  if (hours > 0) {
    return `${hours.toString().padStart(2, '0')}:${mm}:${ss}`;
  }
  return `${mm}:${ss}`;
}

export function formatBytes(bytes: number): string {
  if (bytes <= 0) {
    return '0 B';
  }
  if (bytes < 1024) {
    return `${bytes} B`;
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`;
  }
  if (bytes < 1024 * 1024 * 1024) {
    return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
  }
  return `${(bytes / 1024 / 1024 / 1024).toFixed(2)} GB`;
}