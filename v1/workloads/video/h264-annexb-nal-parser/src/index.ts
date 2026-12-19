import { abort } from "./abort";
import { AnnexBStreamWriter, BitWriter, RbspBitReader } from "./bitreader";
import {
  NAL_AUD,
  NAL_IDR_SLICE,
  NAL_PPS,
  NAL_SEI,
  NAL_SLICE,
  NAL_SPS,
  NalUnitMeta,
  PpsInfo,
  SliceHeaderInfo,
  SpsInfo,
  findNextStartCode,
  parsePpsRbsp,
  parseSliceHeader,
  parseSpsRbsp,
} from "./h264";

const STREAM_BUF_BYTES: i32 = 16384;
const RBSP_TMP_BYTES: i32 = 4096;

const STREAM_PTR: usize = memory.data(STREAM_BUF_BYTES);
const RBSP_TMP_PTR: usize = memory.data(RBSP_TMP_BYTES);
const CACHE_PTR: usize = memory.data(256);

const br = new RbspBitReader();
const bw = new BitWriter();
const writer = new AnnexBStreamWriter();
const nalMeta = new NalUnitMeta();
const spsInfo = new SpsInfo();
const ppsInfo = new PpsInfo();
const sliceInfo = new SliceHeaderInfo();

// Small static cache of parsed SPS/PPS indexed by id & 7 in linear memory
@inline function getSpsLog2MaxFrameNum(slot: i32): u32 { return load<u32>(CACHE_PTR + <usize>(slot * 16 + 0)); }
@inline function setSpsLog2MaxFrameNum(slot: i32, v: u32): void { store<u32>(CACHE_PTR + <usize>(slot * 16 + 0), v); }
@inline function getSpsPocType(slot: i32): u32 { return load<u32>(CACHE_PTR + <usize>(slot * 16 + 4)); }
@inline function setSpsPocType(slot: i32, v: u32): void { store<u32>(CACHE_PTR + <usize>(slot * 16 + 4), v); }
@inline function getSpsLog2MaxPocLsb(slot: i32): u32 { return load<u32>(CACHE_PTR + <usize>(slot * 16 + 8)); }
@inline function setSpsLog2MaxPocLsb(slot: i32, v: u32): void { store<u32>(CACHE_PTR + <usize>(slot * 16 + 8), v); }
@inline function getPpsCabac(slot: i32): u32 { return load<u32>(CACHE_PTR + <usize>(slot * 16 + 12)); }
@inline function setPpsCabac(slot: i32, v: u32): void { store<u32>(CACHE_PTR + <usize>(slot * 16 + 12), v); }

function fnv1a64(h: u64, val: u64): u64 {
  let acc = h;
  for (let s: u32 = 0; s < 64; s += 8) {
    acc ^= (val >> s) & 0xff;
    acc *= 1099511628211;
  }
  return acc;
}

function writeSpsNal(
  profileIdc: u32,
  levelIdc: u32,
  spsId: u32,
  mbW: u32,
  mbH: u32,
  cropR: u32,
  cropB: u32,
  refFrames: u32,
  fourByteStart: bool
): void {
  bw.reset(RBSP_TMP_PTR);
  bw.writeBits((0 << 7) | (3 << 5) | NAL_SPS, 8); // NAL header: ref_idc=3, type=7
  bw.writeBits(profileIdc, 8);
  bw.writeBits(0x00, 8); // constraint flags
  bw.writeBits(levelIdc, 8);
  bw.writeUE(spsId);
  if (profileIdc == 100) {
    bw.writeUE(1); // chroma_format_idc = 1 (4:2:0)
    bw.writeUE(0); // bit_depth_luma_minus8
    bw.writeUE(0); // bit_depth_chroma_minus8
    bw.writeBit(0); // qpprime_y_zero_transform_bypass_flag
    bw.writeBit(0); // seq_scaling_matrix_present_flag
  }
  bw.writeUE(4); // log2_max_frame_num_minus4 => 8 bits
  bw.writeUE(0); // pic_order_cnt_type = 0
  bw.writeUE(4); // log2_max_pic_order_cnt_lsb_minus4 => 8 bits
  bw.writeUE(refFrames); // max_num_ref_frames
  bw.writeBit(0); // gaps_in_frame_num_value_allowed_flag
  bw.writeUE(mbW - 1);
  bw.writeUE(mbH - 1);
  bw.writeBit(1); // frame_mbs_only_flag = 1
  bw.writeBit(profileIdc >= 77 ? 1 : 0); // direct_8x8_inference_flag
  if (cropR > 0 || cropB > 0) {
    bw.writeBit(1); // frame_cropping_flag
    bw.writeUE(0); // left
    bw.writeUE(cropR);
    bw.writeUE(0); // top
    bw.writeUE(cropB);
  } else {
    bw.writeBit(0);
  }
  bw.writeBit(0); // vui_parameters_present_flag
  const rbspLen = bw.writeRbspTrailingBits();

  writer.writeStartCode(fourByteStart);
  writer.writeRbspWithEmulPrevention(RBSP_TMP_PTR, rbspLen);
}

function writePpsNal(
  ppsId: u32,
  spsId: u32,
  cabac: bool,
  initQp: i32,
  weightedPred: bool,
  fourByteStart: bool
): void {
  bw.reset(RBSP_TMP_PTR);
  bw.writeBits((0 << 7) | (3 << 5) | NAL_PPS, 8);
  bw.writeUE(ppsId);
  bw.writeUE(spsId);
  bw.writeBit(cabac ? 1 : 0);
  bw.writeBit(0); // bottom_field_pic_order_in_frame_present_flag
  bw.writeUE(0); // num_slice_groups_minus1
  bw.writeUE(1); // num_ref_idx_l0_default_active_minus1
  bw.writeUE(0); // num_ref_idx_l1_default_active_minus1
  bw.writeBit(weightedPred ? 1 : 0);
  bw.writeBits(weightedPred ? 1 : 0, 2);
  bw.writeSE(initQp - 26);
  bw.writeSE(0); // pic_init_qs_minus26
  bw.writeSE(-2); // chroma_qp_index_offset
  bw.writeBit(1); // deblocking_filter_control_present_flag
  bw.writeBit(0); // constrained_intra_pred_flag
  bw.writeBit(0); // redundant_pic_cnt_present_flag
  const rbspLen = bw.writeRbspTrailingBits();

  writer.writeStartCode(fourByteStart);
  writer.writeRbspWithEmulPrevention(RBSP_TMP_PTR, rbspLen);
}

function writeSliceNal(
  isIdr: bool,
  sliceType: u32,
  ppsId: u32,
  frameNum: u32,
  idrPicId: u32,
  pocLsb: u32,
  cabac: bool,
  qpDelta: i32,
  payloadSeed: u32,
  fourByteStart: bool
): void {
  bw.reset(RBSP_TMP_PTR);
  const nalType = isIdr ? NAL_IDR_SLICE : NAL_SLICE;
  const refIdc: u32 = isIdr ? 3 : 2;
  bw.writeBits((refIdc << 5) | nalType, 8);
  bw.writeUE(0); // first_mb_in_slice
  bw.writeUE(sliceType);
  bw.writeUE(ppsId);
  bw.writeBits(frameNum, 8); // log2_max_frame_num = 8
  if (isIdr) {
    bw.writeUE(idrPicId);
  }
  bw.writeBits(pocLsb, 8); // log2_max_pic_order_cnt_lsb = 8
  if (cabac && sliceType != 2 && sliceType != 4) {
    bw.writeUE(0); // cabac_init_idc
  }
  bw.writeSE(qpDelta);
  const hdrLen = bw.writeRbspTrailingBits();

  // Append synthetic slice payload bytes that deliberately include 0x00 0x00 0x00 / 0x01 patterns
  // so emulation-prevention insertion and zero-copy removal are heavily exercised.
  for (let i: usize = 0; i < 48; i++) {
    let b: u8 = <u8>((payloadSeed * 17 + <u32>i * 31) & 0xff);
    if (i == 8 || i == 9 || i == 24 || i == 25) b = 0x00;
    if (i == 10) b = 0x01;
    if (i == 26) b = 0x02;
    store<u8>(RBSP_TMP_PTR + hdrLen + i, b);
  }

  writer.writeStartCode(fourByteStart);
  writer.writeRbspWithEmulPrevention(RBSP_TMP_PTR, hdrLen + 48);
}

function writeAudAndSei(frameIdx: u32): void {
  // AUD NAL
  writer.writeStartCode(true);
  writer.writeByteRaw(<u8>NAL_AUD);
  writer.writeByteRaw(0x10);

  // SEI NAL with deliberate zero-runs triggering 0x03 emulation prevention
  store<u8>(RBSP_TMP_PTR + 0, <u8>NAL_SEI);
  store<u8>(RBSP_TMP_PTR + 1, 5); // user_data_unregistered
  store<u8>(RBSP_TMP_PTR + 2, 16);
  for (let i: usize = 0; i < 16; i++) {
    store<u8>(RBSP_TMP_PTR + 3 + i, (i >= 4 && i <= 6) ? 0x00 : <u8>((frameIdx + <u32>i * 7) & 0xff));
  }
  store<u8>(RBSP_TMP_PTR + 19, 0x80);
  writer.writeStartCode(false);
  writer.writeRbspWithEmulPrevention(RBSP_TMP_PTR, 20);
}

function parseAnnexBStream(streamPtr: usize, streamLen: usize, hashIn: u64): u64 {
  let h = hashIn;
  let pos: usize = 0;
  let nalCount: u32 = 0;

  while (pos < streamLen) {
    const packed = findNextStartCode(streamPtr, streamLen, pos);
    if (packed < 0) break;

    const scOffset: usize = <usize>(packed >> 4);
    const scLen: u32 = <u32>(packed & 0xf);
    const nalStart: usize = scOffset + <usize>scLen;
    if (nalStart >= streamLen) break;

    const nextPacked = findNextStartCode(streamPtr, streamLen, nalStart);
    let nalEnd: usize = nextPacked >= 0 ? <usize>(nextPacked >> 4) : streamLen;

    // Trim trailing zero bytes before next start code or EOF
    while (nalEnd > nalStart && load<u8>(streamPtr + nalEnd - 1) == 0x00) {
      nalEnd -= 1;
    }

    const nalLen = nalEnd - nalStart;
    if (nalLen > 0) {
      const hdr = <u32>load<u8>(streamPtr + nalStart);
      nalMeta.offset = <u32>nalStart;
      nalMeta.length = <u32>nalLen;
      nalMeta.nalRefIdc = (hdr >> 5) & 3;
      nalMeta.nalUnitType = hdr & 0x1f;
      nalMeta.startCodeLen = scLen;

      br.reset(streamPtr + nalStart + 1, nalLen - 1);

      if (nalMeta.nalUnitType == NAL_SPS) {
        if (parseSpsRbsp(br, spsInfo)) {
          const slot = <i32>(spsInfo.spsId & 7);
          setSpsLog2MaxFrameNum(slot, spsInfo.log2MaxFrameNum);
          setSpsPocType(slot, spsInfo.picOrderCntType);
          setSpsLog2MaxPocLsb(slot, spsInfo.log2MaxPicOrderCntLsb);

          h = fnv1a64(h, spsInfo.profileIdc);
          h = fnv1a64(h, spsInfo.levelIdc);
          h = fnv1a64(h, spsInfo.width);
          h = fnv1a64(h, spsInfo.height);
          h = fnv1a64(h, spsInfo.maxNumRefFrames);
        }
      } else if (nalMeta.nalUnitType == NAL_PPS) {
        if (parsePpsRbsp(br, ppsInfo)) {
          const slot = <i32>(ppsInfo.ppsId & 7);
          setPpsCabac(slot, ppsInfo.entropyCodingMode ? 1 : 0);

          h = fnv1a64(h, ppsInfo.ppsId);
          h = fnv1a64(h, ppsInfo.spsId);
          h = fnv1a64(h, ppsInfo.entropyCodingMode ? 1 : 0);
          h = fnv1a64(h, <u64>ppsInfo.picInitQp);
          h = fnv1a64(h, ppsInfo.weightedPred ? 1 : 0);
        }
      } else if (nalMeta.nalUnitType == NAL_IDR_SLICE || nalMeta.nalUnitType == NAL_SLICE) {
        spsInfo.log2MaxFrameNum = getSpsLog2MaxFrameNum(0);
        spsInfo.picOrderCntType = getSpsPocType(0);
        spsInfo.log2MaxPicOrderCntLsb = getSpsLog2MaxPocLsb(0);
        ppsInfo.entropyCodingMode = getPpsCabac(0) != 0;
        if (parseSliceHeader(br, nalMeta.nalUnitType, spsInfo, ppsInfo, sliceInfo)) {
          h = fnv1a64(h, sliceInfo.sliceType);
          h = fnv1a64(h, sliceInfo.frameNum);
          h = fnv1a64(h, sliceInfo.idrPicId);
          h = fnv1a64(h, sliceInfo.picOrderCntLsb);
          h = fnv1a64(h, <u64>sliceInfo.sliceQpDelta);
        }
      }

      // Drain remaining bytes through RBSP reader to exercise emulation-prevention state machine over full NAL
      while (!br.eof) {
        br.readBits(8);
      }
      nalMeta.emulBytesSkipped = br.emulRemoved;

      h = fnv1a64(h, nalMeta.offset);
      h = fnv1a64(h, nalMeta.length);
      h = fnv1a64(h, nalMeta.nalRefIdc);
      h = fnv1a64(h, nalMeta.nalUnitType);
      h = fnv1a64(h, nalMeta.emulBytesSkipped);
      nalCount += 1;
    }

    pos = nalEnd;
  }

  h = fnv1a64(h, nalCount);
  return h;
}

function verifyKat(): bool {
  // 1. Test Exp-Golomb ue(v) & se(v) + emulation prevention byte removal
  //    Bytes: 00 00 03 00 00 03 01 9A -> after stripping 0x03: 00 00 00 00 01 9A
  store<u8>(RBSP_TMP_PTR + 0, 0x00);
  store<u8>(RBSP_TMP_PTR + 1, 0x00);
  store<u8>(RBSP_TMP_PTR + 2, 0x03);
  store<u8>(RBSP_TMP_PTR + 3, 0x00);
  store<u8>(RBSP_TMP_PTR + 4, 0x00);
  store<u8>(RBSP_TMP_PTR + 5, 0x03);
  store<u8>(RBSP_TMP_PTR + 6, 0x01);
  store<u8>(RBSP_TMP_PTR + 7, 0x9a);

  br.reset(RBSP_TMP_PTR, 8);
  if (br.readBits(32) != 0x00000000) return false;
  if (br.readBits(8) != 0x01) return false;
  if (br.emulRemoved != 2) return false;

  // 0x9A = 1_0011_010 -> ue=0 (1), se: 00110 -> code 5 -> +3, remaining 10 -> ue=0
  if (br.readUE() != 0) return false;
  if (br.readSE() != 3) return false;
  if (br.readUE() != 0) return false;

  // 2. Test 1920x1080 High Profile SPS (120x68 MBs = 1920x1088 cropped bottom by 4*2 = 8 -> 1920x1080)
  writer.reset(STREAM_PTR);
  writeSpsNal(100, 40, 0, 120, 68, 0, 4, 4, true);
  writePpsNal(0, 0, true, 24, true, false);
  const len = writer.pos;

  parseAnnexBStream(STREAM_PTR, len, 0);
  if (!spsInfo.valid || spsInfo.profileIdc != 100 || spsInfo.levelIdc != 40) return false;
  if (spsInfo.width != 1920 || spsInfo.height != 1080 || spsInfo.maxNumRefFrames != 4) return false;
  if (!ppsInfo.valid || !ppsInfo.entropyCodingMode || ppsInfo.picInitQp != 24) return false;

  return true;
}

export function benchmark(): u64 {
  if (!verifyKat()) return 0xdead0001;

  let h: u64 = 14695981039346656037;

  // Profile configs: 1080p High, 720p Main, 480p Baseline
  for (let streamIdx: i32 = 0; streamIdx < 3; streamIdx++) {
    writer.reset(STREAM_PTR);
    if (streamIdx == 0) {
      writeSpsNal(100, 40, 0, 120, 68, 0, 4, 4, true);
      writePpsNal(0, 0, true, 24, true, false);
    } else if (streamIdx == 1) {
      writeSpsNal(77, 31, 0, 80, 45, 0, 0, 3, true);
      writePpsNal(0, 0, true, 26, false, true);
    } else {
      writeSpsNal(66, 30, 0, 40, 30, 0, 0, 2, true);
      writePpsNal(0, 0, false, 28, false, false);
    }

    const useCabac = streamIdx != 2;
    for (let f: u32 = 0; f < 16; f++) {
      writeAudAndSei(f);
      const isIdr = (f & 7) == 0;
      const sliceType: u32 = isIdr ? 2 : ((f & 1) == 0 ? 0 : 1);
      writeSliceNal(
        isIdr,
        sliceType,
        0,
        f & 255,
        f >> 3,
        (f * 2) & 255,
        useCabac,
        <i32>(f & 7) - 3,
        f + <u32>streamIdx * 100,
        (f & 1) == 0
      );
    }

    h = parseAnnexBStream(STREAM_PTR, writer.pos, h);
  }

  return h;
}
