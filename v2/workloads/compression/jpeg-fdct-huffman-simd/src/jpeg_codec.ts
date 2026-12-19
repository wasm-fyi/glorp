// Full JFIF Baseline JPEG encoder and decoder orchestrating 4:4:4 YCbCr conversion,
// SIMD 8x8 FDCT/IDCT, DQT/DHT marker generation & parsing, and roundtrip validation.

import {
  ZIGZAG_PTR,
  DC_LUMA_BITS_PTR, DC_LUMA_VALS_PTR, DC_LUMA_VALS_LEN,
  DC_CHROMA_BITS_PTR, DC_CHROMA_VALS_PTR, DC_CHROMA_VALS_LEN,
  AC_LUMA_BITS_PTR, AC_LUMA_VALS_PTR, AC_LUMA_VALS_LEN,
  AC_CHROMA_BITS_PTR, AC_CHROMA_VALS_PTR, AC_CHROMA_VALS_LEN,
  Q_LUMA_U8_PTR, Q_CHROMA_U8_PTR,
  Q_LUMA_INV_F32_PTR, Q_CHROMA_INV_F32_PTR,
  Q_LUMA_F32_PTR, Q_CHROMA_F32_PTR,
  initQuantTables
} from "./tables";

import {
  DCT_F32_BLOCK_PTR,
  fdctAndQuantizeBlock,
  dequantAndIdctBlock
} from "./dct";

import {
  ENC_DC_LUMA_CODE, ENC_DC_LUMA_LEN,
  ENC_DC_CHROMA_CODE, ENC_DC_CHROMA_LEN,
  ENC_AC_LUMA_CODE, ENC_AC_LUMA_LEN,
  ENC_AC_CHROMA_CODE, ENC_AC_CHROMA_LEN,
  DEC_DC_LUMA_MIN, DEC_DC_LUMA_MAX, DEC_DC_LUMA_VPTR, DEC_DC_LUMA_VALS,
  DEC_DC_CHROMA_MIN, DEC_DC_CHROMA_MAX, DEC_DC_CHROMA_VPTR, DEC_DC_CHROMA_VALS,
  DEC_AC_LUMA_MIN, DEC_AC_LUMA_MAX, DEC_AC_LUMA_VPTR, DEC_AC_LUMA_VALS,
  DEC_AC_CHROMA_MIN, DEC_AC_CHROMA_MAX, DEC_AC_CHROMA_VPTR, DEC_AC_CHROMA_VALS,
  BitWriter,
  BitReader,
  initHuffmanEncoderTables,
  buildDecoderTable,
  encodeBlockHuffman,
  decodeBlockHuffman
} from "./huffman";

const ZZ_BUF_PTR: usize = memory.data(256);
const DEC_Y_BLOCK_PTR: usize = memory.data(64);
const DEC_CB_BLOCK_PTR: usize = memory.data(64);
const DEC_CR_BLOCK_PTR: usize = memory.data(64);

// Parsed decoder DQT tables (scaled by 1/8 for IDCT)
const DEC_Q_LUMA_F32_PTR: usize = memory.data(256);
const DEC_Q_CHROMA_F32_PTR: usize = memory.data(256);
const PARSED_BITS_TMP: usize = memory.data(16);
const PARSED_VALS_TMP: usize = memory.data(256);

type BlockTransformFn = (arg0: usize, arg1: usize) => void;

const bwInst: BitWriter = new BitWriter(0);
const brInst: BitReader = new BitReader(0, 0);

function writeDqtMarker(bw: BitWriter, tableId: i32, quantU8Ptr: usize): void {
  bw.writeU16BE(0xFFDB);
  bw.writeU16BE(67);
  bw.writeByteRaw(<u8>tableId);
  for (let i: i32 = 0; i < 64; i++) {
    let natIdx = <usize>load<u8>(ZIGZAG_PTR + <usize>i);
    bw.writeByteRaw(load<u8>(quantU8Ptr + natIdx));
  }
}

function writeDhtMarker(
  bw: BitWriter,
  tcTh: i32,
  bitsPtr: usize,
  valsPtr: usize,
  valsLen: i32
): void {
  bw.writeU16BE(0xFFC4);
  bw.writeU16BE(2 + 1 + 16 + valsLen);
  bw.writeByteRaw(<u8>tcTh);
  for (let i: i32 = 0; i < 16; i++) {
    bw.writeByteRaw(load<u8>(bitsPtr + <usize>i));
  }
  for (let i: i32 = 0; i < valsLen; i++) {
    bw.writeByteRaw(load<u8>(valsPtr + <usize>i));
  }
}

function writeJpegHeaders(bw: BitWriter, width: i32, height: i32): void {
  // SOI
  bw.writeU16BE(0xFFD8);

  // APP0 JFIF
  bw.writeU16BE(0xFFE0);
  bw.writeU16BE(16);
  bw.writeByteRaw(0x4A); // J
  bw.writeByteRaw(0x46); // F
  bw.writeByteRaw(0x49); // I
  bw.writeByteRaw(0x46); // F
  bw.writeByteRaw(0x00);
  bw.writeByteRaw(1);
  bw.writeByteRaw(1);
  bw.writeByteRaw(0);
  bw.writeU16BE(1);
  bw.writeU16BE(1);
  bw.writeByteRaw(0);
  bw.writeByteRaw(0);

  // DQT (Luma=0, Chroma=1)
  writeDqtMarker(bw, 0, Q_LUMA_U8_PTR);
  writeDqtMarker(bw, 1, Q_CHROMA_U8_PTR);

  // SOF0 Baseline DCT, 3 components (4:4:4)
  bw.writeU16BE(0xFFC0);
  bw.writeU16BE(17);
  bw.writeByteRaw(8);
  bw.writeU16BE(height);
  bw.writeU16BE(width);
  bw.writeByteRaw(3);
  // Comp 1: Y, 1x1, Q0
  bw.writeByteRaw(1); bw.writeByteRaw(0x11); bw.writeByteRaw(0);
  // Comp 2: Cb, 1x1, Q1
  bw.writeByteRaw(2); bw.writeByteRaw(0x11); bw.writeByteRaw(1);
  // Comp 3: Cr, 1x1, Q1
  bw.writeByteRaw(3); bw.writeByteRaw(0x11); bw.writeByteRaw(1);

  // DHT (DC Luma 0x00, AC Luma 0x10, DC Chroma 0x01, AC Chroma 0x11)
  writeDhtMarker(bw, 0x00, DC_LUMA_BITS_PTR, DC_LUMA_VALS_PTR, DC_LUMA_VALS_LEN);
  writeDhtMarker(bw, 0x10, AC_LUMA_BITS_PTR, AC_LUMA_VALS_PTR, AC_LUMA_VALS_LEN);
  writeDhtMarker(bw, 0x01, DC_CHROMA_BITS_PTR, DC_CHROMA_VALS_PTR, DC_CHROMA_VALS_LEN);
  writeDhtMarker(bw, 0x11, AC_CHROMA_BITS_PTR, AC_CHROMA_VALS_PTR, AC_CHROMA_VALS_LEN);

  // SOS
  bw.writeU16BE(0xFFDA);
  bw.writeU16BE(12);
  bw.writeByteRaw(3);
  bw.writeByteRaw(1); bw.writeByteRaw(0x00);
  bw.writeByteRaw(2); bw.writeByteRaw(0x11);
  bw.writeByteRaw(3); bw.writeByteRaw(0x11);
  bw.writeByteRaw(0);
  bw.writeByteRaw(63);
  bw.writeByteRaw(0);
}

@inline
function loadComponentBlockFromRgb(
  rgbPtr: usize,
  width: i32,
  bx: i32,
  by: i32,
  comp: i32
): void {
  for (let r: i32 = 0; r < 8; r++) {
    let rowBase = ((by + r) * width + bx) * 3;
    for (let c: i32 = 0; c < 8; c++) {
      let p = rgbPtr + <usize>(rowBase + c * 3);
      let rf = <f32>load<u8>(p + 0);
      let gf = <f32>load<u8>(p + 1);
      let bf = <f32>load<u8>(p + 2);
      let val: f32 = 0.0;
      if (comp == 0) {
        val = 0.299 * rf + 0.587 * gf + 0.114 * bf - 128.0;
      } else if (comp == 1) {
        val = -0.168736 * rf - 0.331264 * gf + 0.5 * bf;
      } else {
        val = 0.5 * rf - 0.418688 * gf - 0.081312 * bf;
      }
      store<f32>(DCT_F32_BLOCK_PTR + <usize>(((r << 3) + c) << 2), val);
    }
  }
}

export function encodeJpeg(
  rgbPtr: usize,
  width: i32,
  height: i32,
  quality: i32,
  outJpegPtr: usize
): i32 {
  initQuantTables(quality);
  initHuffmanEncoderTables();

  bwInst.reset(outJpegPtr);
  writeJpegHeaders(bwInst, width, height);

  // Indirect function reference (exercises reference-types call_indirect)
  let transformFn: BlockTransformFn = fdctAndQuantizeBlock;

  let prevDcY: i32 = 0;
  let prevDcCb: i32 = 0;
  let prevDcCr: i32 = 0;

  for (let by: i32 = 0; by < height; by += 8) {
    for (let bx: i32 = 0; bx < width; bx += 8) {
      // Y block
      loadComponentBlockFromRgb(rgbPtr, width, bx, by, 0);
      transformFn(Q_LUMA_INV_F32_PTR, ZZ_BUF_PTR);
      prevDcY = encodeBlockHuffman(
        bwInst, ZZ_BUF_PTR, prevDcY,
        ENC_DC_LUMA_CODE, ENC_DC_LUMA_LEN,
        ENC_AC_LUMA_CODE, ENC_AC_LUMA_LEN
      );

      // Cb block
      loadComponentBlockFromRgb(rgbPtr, width, bx, by, 1);
      transformFn(Q_CHROMA_INV_F32_PTR, ZZ_BUF_PTR);
      prevDcCb = encodeBlockHuffman(
        bwInst, ZZ_BUF_PTR, prevDcCb,
        ENC_DC_CHROMA_CODE, ENC_DC_CHROMA_LEN,
        ENC_AC_CHROMA_CODE, ENC_AC_CHROMA_LEN
      );

      // Cr block
      loadComponentBlockFromRgb(rgbPtr, width, bx, by, 2);
      transformFn(Q_CHROMA_INV_F32_PTR, ZZ_BUF_PTR);
      prevDcCr = encodeBlockHuffman(
        bwInst, ZZ_BUF_PTR, prevDcCr,
        ENC_DC_CHROMA_CODE, ENC_DC_CHROMA_LEN,
        ENC_AC_CHROMA_CODE, ENC_AC_CHROMA_LEN
      );
    }
  }

  bwInst.flushBits();
  bwInst.writeU16BE(0xFFD9); // EOI
  return bwInst.pos;
}

@inline
function readU16BE(ptr: usize): i32 {
  return ((<i32>load<u8>(ptr)) << 8) | (<i32>load<u8>(ptr + 1));
}

export function decodeJpeg(
  jpegPtr: usize,
  jpegLen: i32,
  outRgbPtr: usize
): i32 {
  if (jpegLen < 4 || readU16BE(jpegPtr) != 0xFFD8) return -1;

  let pos: i32 = 2;
  let width: i32 = 0;
  let height: i32 = 0;
  let scanStart: i32 = -1;

  while (pos + 2 <= jpegLen) {
    if (load<u8>(jpegPtr + <usize>pos) != 0xFF) {
      pos++;
      continue;
    }
    let marker = <i32>load<u8>(jpegPtr + <usize>(pos + 1));
    pos += 2;
    if (marker == 0xD9) break;
    if (marker == 0x00 || marker == 0xFF) continue;
    if (pos + 2 > jpegLen) break;

    let segLen = readU16BE(jpegPtr + <usize>pos);
    let segEnd = pos + segLen;
    let cur = pos + 2;

    if (marker == 0xDB) {
      // DQT
      while (cur + 65 <= segEnd) {
        let pqTq = <i32>load<u8>(jpegPtr + <usize>cur);
        cur++;
        let tq = pqTq & 0x0F;
        let dstQ = tq == 0 ? DEC_Q_LUMA_F32_PTR : DEC_Q_CHROMA_F32_PTR;
        for (let i: i32 = 0; i < 64; i++) {
          let natIdx = <usize>load<u8>(ZIGZAG_PTR + <usize>i);
          let qv = <f32>load<u8>(jpegPtr + <usize>(cur + i));
          store<f32>(dstQ + (natIdx << 2), qv * 0.125);
        }
        cur += 64;
      }
    } else if (marker == 0xC0) {
      // SOF0
      height = readU16BE(jpegPtr + <usize>(cur + 1));
      width = readU16BE(jpegPtr + <usize>(cur + 3));
    } else if (marker == 0xC4) {
      // DHT
      while (cur + 17 <= segEnd) {
        let tcTh = <i32>load<u8>(jpegPtr + <usize>cur);
        cur++;
        let totalSyms: i32 = 0;
        for (let i: i32 = 0; i < 16; i++) {
          let c = <i32>load<u8>(jpegPtr + <usize>(cur + i));
          store<u8>(PARSED_BITS_TMP + <usize>i, <u8>c);
          totalSyms += c;
        }
        cur += 16;
        if (cur + totalSyms <= segEnd && totalSyms <= 256) {
          memory.copy(PARSED_VALS_TMP, jpegPtr + <usize>cur, <usize>totalSyms);
          if (tcTh == 0x00) {
            buildDecoderTable(PARSED_BITS_TMP, PARSED_VALS_TMP, totalSyms, DEC_DC_LUMA_MIN, DEC_DC_LUMA_MAX, DEC_DC_LUMA_VPTR, DEC_DC_LUMA_VALS);
          } else if (tcTh == 0x01) {
            buildDecoderTable(PARSED_BITS_TMP, PARSED_VALS_TMP, totalSyms, DEC_DC_CHROMA_MIN, DEC_DC_CHROMA_MAX, DEC_DC_CHROMA_VPTR, DEC_DC_CHROMA_VALS);
          } else if (tcTh == 0x10) {
            buildDecoderTable(PARSED_BITS_TMP, PARSED_VALS_TMP, totalSyms, DEC_AC_LUMA_MIN, DEC_AC_LUMA_MAX, DEC_AC_LUMA_VPTR, DEC_AC_LUMA_VALS);
          } else if (tcTh == 0x11) {
            buildDecoderTable(PARSED_BITS_TMP, PARSED_VALS_TMP, totalSyms, DEC_AC_CHROMA_MIN, DEC_AC_CHROMA_MAX, DEC_AC_CHROMA_VPTR, DEC_AC_CHROMA_VALS);
          }
        }
        cur += totalSyms;
      }
    } else if (marker == 0xDA) {
      // SOS
      scanStart = segEnd;
      break;
    }
    pos = segEnd;
  }

  if (width <= 0 || height <= 0 || scanStart < 0) return -2;

  brInst.reset(jpegPtr, scanStart, jpegLen - 2);

  let prevDcY: i32 = 0;
  let prevDcCb: i32 = 0;
  let prevDcCr: i32 = 0;

  for (let by: i32 = 0; by < height; by += 8) {
    for (let bx: i32 = 0; bx < width; bx += 8) {
      prevDcY = decodeBlockHuffman(
        brInst, ZZ_BUF_PTR, prevDcY,
        DEC_DC_LUMA_MIN, DEC_DC_LUMA_MAX, DEC_DC_LUMA_VPTR, DEC_DC_LUMA_VALS,
        DEC_AC_LUMA_MIN, DEC_AC_LUMA_MAX, DEC_AC_LUMA_VPTR, DEC_AC_LUMA_VALS
      );
      dequantAndIdctBlock(ZZ_BUF_PTR, DEC_Q_LUMA_F32_PTR, DEC_Y_BLOCK_PTR);

      prevDcCb = decodeBlockHuffman(
        brInst, ZZ_BUF_PTR, prevDcCb,
        DEC_DC_CHROMA_MIN, DEC_DC_CHROMA_MAX, DEC_DC_CHROMA_VPTR, DEC_DC_CHROMA_VALS,
        DEC_AC_CHROMA_MIN, DEC_AC_CHROMA_MAX, DEC_AC_CHROMA_VPTR, DEC_AC_CHROMA_VALS
      );
      dequantAndIdctBlock(ZZ_BUF_PTR, DEC_Q_CHROMA_F32_PTR, DEC_CB_BLOCK_PTR);

      prevDcCr = decodeBlockHuffman(
        brInst, ZZ_BUF_PTR, prevDcCr,
        DEC_DC_CHROMA_MIN, DEC_DC_CHROMA_MAX, DEC_DC_CHROMA_VPTR, DEC_DC_CHROMA_VALS,
        DEC_AC_CHROMA_MIN, DEC_AC_CHROMA_MAX, DEC_AC_CHROMA_VPTR, DEC_AC_CHROMA_VALS
      );
      dequantAndIdctBlock(ZZ_BUF_PTR, DEC_Q_CHROMA_F32_PTR, DEC_CR_BLOCK_PTR);

      // Reconstruct RGB pixels from Y, Cb, Cr using SIMD saturating float-to-int
      let vZero = i32x4.splat(0);
      let vMax = i32x4.splat(255);
      let v128 = f32x4.splat(128.0);
      let vCrToR = f32x4.splat(1.402);
      let vCbToG = f32x4.splat(-0.344136);
      let vCrToG = f32x4.splat(-0.714136);
      let vCbToB = f32x4.splat(1.772);

      for (let r: i32 = 0; r < 8; r++) {
        let rowOff = r * 8;
        let rowRgb = ((by + r) * width + bx) * 3;
        for (let half: i32 = 0; half < 8; half += 4) {
          let p = rowOff + half;
          let yv = f32x4(
            <f32>load<u8>(DEC_Y_BLOCK_PTR + <usize>(p + 0)),
            <f32>load<u8>(DEC_Y_BLOCK_PTR + <usize>(p + 1)),
            <f32>load<u8>(DEC_Y_BLOCK_PTR + <usize>(p + 2)),
            <f32>load<u8>(DEC_Y_BLOCK_PTR + <usize>(p + 3))
          );
          let cbv = f32x4.sub(f32x4(
            <f32>load<u8>(DEC_CB_BLOCK_PTR + <usize>(p + 0)),
            <f32>load<u8>(DEC_CB_BLOCK_PTR + <usize>(p + 1)),
            <f32>load<u8>(DEC_CB_BLOCK_PTR + <usize>(p + 2)),
            <f32>load<u8>(DEC_CB_BLOCK_PTR + <usize>(p + 3))
          ), v128);
          let crv = f32x4.sub(f32x4(
            <f32>load<u8>(DEC_CR_BLOCK_PTR + <usize>(p + 0)),
            <f32>load<u8>(DEC_CR_BLOCK_PTR + <usize>(p + 1)),
            <f32>load<u8>(DEC_CR_BLOCK_PTR + <usize>(p + 2)),
            <f32>load<u8>(DEC_CR_BLOCK_PTR + <usize>(p + 3))
          ), v128);

          let rr = i32x4.min_s(i32x4.max_s(i32x4.trunc_sat_f32x4_s(f32x4.nearest(f32x4.add(yv, f32x4.mul(crv, vCrToR)))), vZero), vMax);
          let gg = i32x4.min_s(i32x4.max_s(i32x4.trunc_sat_f32x4_s(f32x4.nearest(f32x4.add(yv, f32x4.add(f32x4.mul(cbv, vCbToG), f32x4.mul(crv, vCrToG))))), vZero), vMax);
          let bb = i32x4.min_s(i32x4.max_s(i32x4.trunc_sat_f32x4_s(f32x4.nearest(f32x4.add(yv, f32x4.mul(cbv, vCbToB)))), vZero), vMax);

          let dst0 = outRgbPtr + <usize>(rowRgb + (half + 0) * 3);
          store<u8>(dst0 + 0, <u8>i32x4.extract_lane(rr, 0));
          store<u8>(dst0 + 1, <u8>i32x4.extract_lane(gg, 0));
          store<u8>(dst0 + 2, <u8>i32x4.extract_lane(bb, 0));

          store<u8>(dst0 + 3, <u8>i32x4.extract_lane(rr, 1));
          store<u8>(dst0 + 4, <u8>i32x4.extract_lane(gg, 1));
          store<u8>(dst0 + 5, <u8>i32x4.extract_lane(bb, 1));

          store<u8>(dst0 + 6, <u8>i32x4.extract_lane(rr, 2));
          store<u8>(dst0 + 7, <u8>i32x4.extract_lane(gg, 2));
          store<u8>(dst0 + 8, <u8>i32x4.extract_lane(bb, 2));

          store<u8>(dst0 + 9, <u8>i32x4.extract_lane(rr, 3));
          store<u8>(dst0 + 10, <u8>i32x4.extract_lane(gg, 3));
          store<u8>(dst0 + 11, <u8>i32x4.extract_lane(bb, 3));
        }
      }
    }
  }

  return width * height * 3;
}
