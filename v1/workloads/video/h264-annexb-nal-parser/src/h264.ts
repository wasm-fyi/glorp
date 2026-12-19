import { RbspBitReader } from "./bitreader";

export const NAL_SLICE: u32 = 1;
export const NAL_IDR_SLICE: u32 = 5;
export const NAL_SEI: u32 = 6;
export const NAL_SPS: u32 = 7;
export const NAL_PPS: u32 = 8;
export const NAL_AUD: u32 = 9;

export const MAX_NALS: i32 = 64;
export const MAX_SPS: i32 = 8;
export const MAX_PPS: i32 = 16;

// Flat static structs in linear memory for zero-allocation parsed outputs
export class NalUnitMeta {
  offset: u32 = 0;
  length: u32 = 0;
  nalRefIdc: u32 = 0;
  nalUnitType: u32 = 0;
  startCodeLen: u32 = 0;
  emulBytesSkipped: u32 = 0;
}

export class SpsInfo {
  valid: bool = false;
  profileIdc: u32 = 0;
  constraintFlags: u32 = 0;
  levelIdc: u32 = 0;
  spsId: u32 = 0;
  chromaFormatIdc: u32 = 1;
  bitDepthLuma: u32 = 8;
  bitDepthChroma: u32 = 8;
  log2MaxFrameNum: u32 = 4;
  picOrderCntType: u32 = 0;
  log2MaxPicOrderCntLsb: u32 = 4;
  maxNumRefFrames: u32 = 0;
  width: u32 = 0;
  height: u32 = 0;
  frameMbsOnly: bool = true;
  direct8x8Inference: bool = false;
  hasVui: bool = false;
}

export class PpsInfo {
  valid: bool = false;
  ppsId: u32 = 0;
  spsId: u32 = 0;
  entropyCodingMode: bool = false; // false = CAVLC, true = CABAC
  bottomFieldPicOrderInFrame: bool = false;
  numSliceGroupsMinus1: u32 = 0;
  numRefIdxL0ActiveMinus1: u32 = 0;
  numRefIdxL1ActiveMinus1: u32 = 0;
  weightedPred: bool = false;
  weightedBipredIdc: u32 = 0;
  picInitQp: i32 = 26;
  chromaQpIndexOffset: i32 = 0;
  deblockingFilterControlPresent: bool = false;
  constrainedIntraPred: bool = false;
  transform8x8Mode: bool = false;
}

export class SliceHeaderInfo {
  firstMbInSlice: u32 = 0;
  sliceType: u32 = 0;
  ppsId: u32 = 0;
  frameNum: u32 = 0;
  idrPicId: u32 = 0;
  picOrderCntLsb: u32 = 0;
  sliceQpDelta: i32 = 0;
}

function skipScalingList(br: RbspBitReader, size: i32): void {
  let lastScale: i32 = 8;
  let nextScale: i32 = 8;
  for (let j: i32 = 0; j < size; j++) {
    if (nextScale != 0) {
      const deltaScale = br.readSE();
      nextScale = (lastScale + deltaScale + 256) & 255;
    }
    lastScale = nextScale == 0 ? lastScale : nextScale;
  }
}

export function parseSpsRbsp(br: RbspBitReader, out: SpsInfo): bool {
  out.valid = false;
  const profileIdc = br.readBits(8);
  const constraintFlags = br.readBits(8);
  const levelIdc = br.readBits(8);
  const spsId = br.readUE();
  if (br.eof || spsId >= 32) return false;

  out.profileIdc = profileIdc;
  out.constraintFlags = constraintFlags;
  out.levelIdc = levelIdc;
  out.spsId = spsId;
  out.chromaFormatIdc = 1;
  out.bitDepthLuma = 8;
  out.bitDepthChroma = 8;

  // High / High10 / High422 / High444 / CAVLC 4:4:4 profiles
  if (
    profileIdc == 100 || profileIdc == 110 || profileIdc == 122 ||
    profileIdc == 244 || profileIdc == 44 || profileIdc == 83 ||
    profileIdc == 86 || profileIdc == 118 || profileIdc == 128
  ) {
    out.chromaFormatIdc = br.readUE();
    if (out.chromaFormatIdc == 3) {
      br.readBit(); // separate_colour_plane_flag
    }
    out.bitDepthLuma = 8 + br.readUE();
    out.bitDepthChroma = 8 + br.readUE();
    br.readBit(); // qpprime_y_zero_transform_bypass_flag
    const seqScalingMatrixPresent = br.readFlag();
    if (seqScalingMatrixPresent) {
      const count: i32 = out.chromaFormatIdc != 3 ? 8 : 12;
      for (let i: i32 = 0; i < count; i++) {
        if (br.readFlag()) {
          skipScalingList(br, i < 6 ? 16 : 64);
        }
      }
    }
  }

  out.log2MaxFrameNum = 4 + br.readUE();
  out.picOrderCntType = br.readUE();
  if (out.picOrderCntType == 0) {
    out.log2MaxPicOrderCntLsb = 4 + br.readUE();
  } else if (out.picOrderCntType == 1) {
    br.readBit(); // delta_pic_order_always_zero_flag
    br.readSE(); // offset_for_non_ref_pic
    br.readSE(); // offset_for_top_to_bottom_field
    const numRefFramesInPocCycle = br.readUE();
    for (let i: u32 = 0; i < numRefFramesInPocCycle && !br.eof; i++) {
      br.readSE();
    }
  }

  out.maxNumRefFrames = br.readUE();
  br.readBit(); // gaps_in_frame_num_value_allowed_flag
  const picWidthInMbsMinus1 = br.readUE();
  const picHeightInMapUnitsMinus1 = br.readUE();
  out.frameMbsOnly = br.readFlag();
  if (!out.frameMbsOnly) {
    br.readBit(); // mb_adaptive_frame_field_flag
  }
  out.direct8x8Inference = br.readFlag();

  let cropLeft: u32 = 0;
  let cropRight: u32 = 0;
  let cropTop: u32 = 0;
  let cropBottom: u32 = 0;
  if (br.readFlag()) {
    cropLeft = br.readUE();
    cropRight = br.readUE();
    cropTop = br.readUE();
    cropBottom = br.readUE();
  }

  out.hasVui = br.readFlag();

  const subWidthC: u32 = (out.chromaFormatIdc == 1 || out.chromaFormatIdc == 2) ? 2 : 1;
  const subHeightC: u32 = out.chromaFormatIdc == 1 ? 2 : 1;
  const cropUnitX: u32 = out.chromaFormatIdc == 0 ? 1 : subWidthC;
  const cropUnitY: u32 = (out.chromaFormatIdc == 0 ? 1 : subHeightC) * (out.frameMbsOnly ? 1 : 2);

  const rawW = (picWidthInMbsMinus1 + 1) * 16;
  const rawH = (picHeightInMapUnitsMinus1 + 1) * 16 * (out.frameMbsOnly ? 1 : 2);
  out.width = rawW - (cropLeft + cropRight) * cropUnitX;
  out.height = rawH - (cropTop + cropBottom) * cropUnitY;
  out.valid = !br.eof;
  return out.valid;
}

export function parsePpsRbsp(br: RbspBitReader, out: PpsInfo): bool {
  out.valid = false;
  out.ppsId = br.readUE();
  out.spsId = br.readUE();
  if (br.eof || out.ppsId >= 256 || out.spsId >= 32) return false;

  out.entropyCodingMode = br.readFlag();
  out.bottomFieldPicOrderInFrame = br.readFlag();
  out.numSliceGroupsMinus1 = br.readUE();
  if (out.numSliceGroupsMinus1 > 0) {
    const sliceGroupMapType = br.readUE();
    if (sliceGroupMapType == 0) {
      for (let i: u32 = 0; i <= out.numSliceGroupsMinus1 && !br.eof; i++) {
        br.readUE();
      }
    } else if (sliceGroupMapType == 2) {
      for (let i: u32 = 0; i < out.numSliceGroupsMinus1 && !br.eof; i++) {
        br.readUE();
        br.readUE();
      }
    } else if (sliceGroupMapType == 3 || sliceGroupMapType == 4 || sliceGroupMapType == 5) {
      br.readBit();
      br.readUE();
    } else if (sliceGroupMapType == 6) {
      const picSizeInMapUnitsMinus1 = br.readUE();
      for (let i: u32 = 0; i <= picSizeInMapUnitsMinus1 && !br.eof; i++) {
        br.readBits(2);
      }
    }
  }

  out.numRefIdxL0ActiveMinus1 = br.readUE();
  out.numRefIdxL1ActiveMinus1 = br.readUE();
  out.weightedPred = br.readFlag();
  out.weightedBipredIdc = br.readBits(2);
  out.picInitQp = 26 + br.readSE();
  br.readSE(); // pic_init_qs_minus26
  out.chromaQpIndexOffset = br.readSE();
  out.deblockingFilterControlPresent = br.readFlag();
  out.constrainedIntraPred = br.readFlag();
  br.readBit(); // redundant_pic_cnt_present_flag
  out.transform8x8Mode = false;
  out.valid = !br.eof;
  return out.valid;
}

export function parseSliceHeader(
  br: RbspBitReader,
  nalType: u32,
  sps: SpsInfo,
  pps: PpsInfo,
  out: SliceHeaderInfo
): bool {
  out.firstMbInSlice = br.readUE();
  out.sliceType = br.readUE() % 5; // 0=P, 1=B, 2=I, 3=SP, 4=SI
  out.ppsId = br.readUE();
  out.frameNum = br.readBits(<i32>sps.log2MaxFrameNum);
  if (nalType == NAL_IDR_SLICE) {
    out.idrPicId = br.readUE();
  } else {
    out.idrPicId = 0;
  }
  if (sps.picOrderCntType == 0) {
    out.picOrderCntLsb = br.readBits(<i32>sps.log2MaxPicOrderCntLsb);
  } else {
    out.picOrderCntLsb = 0;
  }
  if (pps.entropyCodingMode && out.sliceType != 2 && out.sliceType != 4) {
    br.readUE(); // cabac_init_idc
  }
  out.sliceQpDelta = br.readSE();
  return !br.eof;
}

// Find next Annex-B start code (00 00 01 or 00 00 00 01) starting at pos in [basePtr, basePtr + len).
// Returns byte offset of start code, or len if none found. Also writes startCodeLen into outScLen[0].
export function findNextStartCode(basePtr: usize, len: usize, startPos: usize): i64 {
  let i: usize = startPos;
  while (i + 2 < len) {
    const b2 = load<u8>(basePtr + i + 2);
    if (b2 > 1) {
      i += 3;
      continue;
    }
    if (b2 == 1) {
      if (load<u8>(basePtr + i) == 0 && load<u8>(basePtr + i + 1) == 0) {
        if (i > startPos && load<u8>(basePtr + i - 1) == 0) {
          return (<i64>(i - 1) << 4) | 4;
        }
        return (<i64>i << 4) | 3;
      }
      i += 3;
    } else {
      // b2 == 0
      i += 1;
    }
  }
  return -1;
}
