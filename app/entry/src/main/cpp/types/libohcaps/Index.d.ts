export interface CodecCapability {
  supported: boolean;
  items: string[];
  profiles?: number[];
  pixels?: number[];
  nativeFormats?: number[];
}

export interface HardwareCapabilities {
  h264Decode: CodecCapability;
  h265Decode: CodecCapability;
  h266Decode: CodecCapability;
  h264Encode: CodecCapability;
  h265Encode: CodecCapability;
}

declare const ohcaps: {
  getCodecCapabilities(): string;
  encodeApe(pcmPath: string, outPath: string, sampleRate: number, channels: number,
    bitsPerSample: number, compressionLevel: number, totalBytes: number): Promise<void>;
  encodeOac(pcmPath: string, outPath: string, channels: number, bitrate: number,
    totalBytes: number): Promise<void>;
  probeOac(path: string): Promise<string>;
};

export default ohcaps;
