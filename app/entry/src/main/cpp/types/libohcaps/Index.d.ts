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
};

export default ohcaps;
