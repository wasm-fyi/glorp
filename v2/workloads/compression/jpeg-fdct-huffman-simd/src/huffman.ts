// Canonical ITU-T T.81 JPEG Huffman encoder & decoder table builders
// and entropy bitstream writer/reader with 0xFF 0x00 byte stuffing.

import {
  DC_LUMA_BITS_PTR, DC_LUMA_VALS_PTR, DC_LUMA_VALS_LEN,
  DC_CHROMA_BITS_PTR, DC_CHROMA_VALS_PTR, DC_CHROMA_VALS_LEN,
  AC_LUMA_BITS_PTR, AC_LUMA_VALS_PTR, AC_LUMA_VALS_LEN,
  AC_CHROMA_BITS_PTR, AC_CHROMA_VALS_PTR, AC_CHROMA_VALS_LEN
} from "./tables";

// Encoder tables: 256 symbols * 2 bytes (u16 code) + 256 bytes (u8 len) = 768 bytes per table
export const ENC_DC_LUMA_CODE: usize = memory.data(512);
export const ENC_DC_LUMA_LEN: usize = memory.data(256);
export const ENC_DC_CHROMA_CODE: usize = memory.data(512);
export const ENC_DC_CHROMA_LEN: usize = memory.data(256);
export const ENC_AC_LUMA_CODE: usize = memory.data(512);
export const ENC_AC_LUMA_LEN: usize = memory.data(256);
export const ENC_AC_CHROMA_CODE: usize = memory.data(512);
export const ENC_AC_CHROMA_LEN: usize = memory.data(256);

// Decoder tables:
// minCode[17] (i32 * 17 = 68B), maxCode[17] (68B), valPtr[17] (68B), vals[256] (256B)
export const DEC_DC_LUMA_MIN: usize = memory.data(68);
export const DEC_DC_LUMA_MAX: usize = memory.data(68);
export const DEC_DC_LUMA_VPTR: usize = memory.data(68);
export const DEC_DC_LUMA_VALS: usize = memory.data(256);

export const DEC_DC_CHROMA_MIN: usize = memory.data(68);
export const DEC_DC_CHROMA_MAX: usize = memory.data(68);
export const DEC_DC_CHROMA_VPTR: usize = memory.data(68);
export const DEC_DC_CHROMA_VALS: usize = memory.data(256);

export const DEC_AC_LUMA_MIN: usize = memory.data(68);
export const DEC_AC_LUMA_MAX: usize = memory.data(68);
export const DEC_AC_LUMA_VPTR: usize = memory.data(68);
export const DEC_AC_LUMA_VALS: usize = memory.data(256);

export const DEC_AC_CHROMA_MIN: usize = memory.data(68);
export const DEC_AC_CHROMA_MAX: usize = memory.data(68);
export const DEC_AC_CHROMA_VPTR: usize = memory.data(68);
export const DEC_AC_CHROMA_VALS: usize = memory.data(256);

function buildEncoderTable(
  bitsPtr: usize,
  valsPtr: usize,
  valsLen: i32,
  codeOut: usize,
  lenOut: usize
): void {
  memory.fill(codeOut, 0, 512);
  memory.fill(lenOut, 0, 256);

  let code: i32 = 0;
  let k: i32 = 0;
  for (let len: i32 = 1; len <= 16; len++) {
    let count = <i32>load<u8>(bitsPtr + <usize>(len - 1));
    for (let j: i32 = 0; j < count; j++) {
      if (k < valsLen) {
        let sym = <usize>load<u8>(valsPtr + <usize>k);
        store<u16>(codeOut + (sym << 1), <u16>code);
        store<u8>(lenOut + sym, <u8>len);
        code++;
        k++;
      }
    }
    code <<= 1;
  }
}

export function buildDecoderTable(
  bitsPtr: usize,
  valsPtr: usize,
  valsLen: i32,
  minOut: usize,
  maxOut: usize,
  vptrOut: usize,
  valsOut: usize
): void {
  memory.copy(valsOut, valsPtr, <usize>valsLen);
  let code: i32 = 0;
  let k: i32 = 0;
  for (let len: i32 = 1; len <= 16; len++) {
    let count = <i32>load<u8>(bitsPtr + <usize>(len - 1));
    if (count == 0) {
      store<i32>(minOut + <usize>(len << 2), -1);
      store<i32>(maxOut + <usize>(len << 2), -1);
      store<i32>(vptrOut + <usize>(len << 2), k);
    } else {
      store<i32>(vptrOut + <usize>(len << 2), k);
      store<i32>(minOut + <usize>(len << 2), code);
      code += count;
      store<i32>(maxOut + <usize>(len << 2), code - 1);
      k += count;
    }
    code <<= 1;
  }
}

export function initHuffmanEncoderTables(): void {
  buildEncoderTable(DC_LUMA_BITS_PTR, DC_LUMA_VALS_PTR, DC_LUMA_VALS_LEN, ENC_DC_LUMA_CODE, ENC_DC_LUMA_LEN);
  buildEncoderTable(DC_CHROMA_BITS_PTR, DC_CHROMA_VALS_PTR, DC_CHROMA_VALS_LEN, ENC_DC_CHROMA_CODE, ENC_DC_CHROMA_LEN);
  buildEncoderTable(AC_LUMA_BITS_PTR, AC_LUMA_VALS_PTR, AC_LUMA_VALS_LEN, ENC_AC_LUMA_CODE, ENC_AC_LUMA_LEN);
  buildEncoderTable(AC_CHROMA_BITS_PTR, AC_CHROMA_VALS_PTR, AC_CHROMA_VALS_LEN, ENC_AC_CHROMA_CODE, ENC_AC_CHROMA_LEN);
}

// Bitstream writer state
export class BitWriter {
  bufPtr: usize;
  pos: i32;
  bitBuf: u32;
  bitCount: i32;

  constructor(bufPtr: usize) {
    this.bufPtr = bufPtr;
    this.pos = 0;
    this.bitBuf = 0;
    this.bitCount = 0;
  }

  reset(bufPtr: usize): void {
    this.bufPtr = bufPtr;
    this.pos = 0;
    this.bitBuf = 0;
    this.bitCount = 0;
  }

  @inline
  writeByteRaw(b: u8): void {
    store<u8>(this.bufPtr + <usize>this.pos, b);
    this.pos++;
  }

  @inline
  writeU16BE(v: i32): void {
    this.writeByteRaw(<u8>((v >> 8) & 0xFF));
    this.writeByteRaw(<u8>(v & 0xFF));
  }

  @inline
  writeStuffedByte(b: u8): void {
    store<u8>(this.bufPtr + <usize>this.pos, b);
    this.pos++;
    if (b == 0xFF) {
      store<u8>(this.bufPtr + <usize>this.pos, 0x00);
      this.pos++;
    }
  }

  putBits(bits: u32, nbits: i32): void {
    if (nbits == 0) return;
    let mask = (<u32>1 << nbits) - 1;
    this.bitBuf = (this.bitBuf << nbits) | (bits & mask);
    this.bitCount += nbits;
    while (this.bitCount >= 8) {
      this.bitCount -= 8;
      let b = <u8>((this.bitBuf >> this.bitCount) & 0xFF);
      this.writeStuffedByte(b);
    }
  }

  flushBits(): void {
    if (this.bitCount > 0) {
      let pad = 8 - this.bitCount;
      let b = <u8>(((this.bitBuf << pad) | ((1 << pad) - 1)) & 0xFF);
      this.writeStuffedByte(b);
      this.bitBuf = 0;
      this.bitCount = 0;
    }
  }
}

// Bitstream reader state (handles 0xFF 0x00 byte unstuffing)
export class BitReader {
  bufPtr: usize;
  pos: i32;
  end: i32;
  bitBuf: u32;
  bitCount: i32;

  constructor(bufPtr: usize, end: i32) {
    this.bufPtr = bufPtr;
    this.pos = 0;
    this.end = end;
    this.bitBuf = 0;
    this.bitCount = 0;
  }

  reset(bufPtr: usize, start: i32, end: i32): void {
    this.bufPtr = bufPtr;
    this.pos = start;
    this.end = end;
    this.bitBuf = 0;
    this.bitCount = 0;
  }

  @inline
  nextEntropyByte(): i32 {
    if (this.pos >= this.end) return 0;
    let b = <i32>load<u8>(this.bufPtr + <usize>this.pos);
    this.pos++;
    if (b == 0xFF && this.pos < this.end) {
      let next = <i32>load<u8>(this.bufPtr + <usize>this.pos);
      if (next == 0x00) {
        this.pos++;
      }
    }
    return b;
  }

  @inline
  readBit(): i32 {
    if (this.bitCount == 0) {
      this.bitBuf = <u32>this.nextEntropyByte();
      this.bitCount = 8;
    }
    this.bitCount--;
    return <i32>((this.bitBuf >> this.bitCount) & 1);
  }

  readBits(n: i32): i32 {
    let v: i32 = 0;
    for (let i: i32 = 0; i < n; i++) {
      v = (v << 1) | this.readBit();
    }
    return v;
  }

  decodeSymbol(minPtr: usize, maxPtr: usize, vptrPtr: usize, valsPtr: usize): i32 {
    let code: i32 = 0;
    for (let len: i32 = 1; len <= 16; len++) {
      code = (code << 1) | this.readBit();
      let maxC = load<i32>(maxPtr + <usize>(len << 2));
      if (maxC >= 0 && code <= maxC) {
        let minC = load<i32>(minPtr + <usize>(len << 2));
        let vp = load<i32>(vptrPtr + <usize>(len << 2));
        return <i32>load<u8>(valsPtr + <usize>(vp + (code - minC)));
      }
    }
    return 0;
  }
}

@inline
export function bitSize(v: i32): i32 {
  let av = v < 0 ? -v : v;
  if (av == 0) return 0;
  return 32 - clz<i32>(av);
}

@inline
export function receiveExtend(v: i32, nbits: i32): i32 {
  if (nbits == 0) return 0;
  let threshold = 1 << (nbits - 1);
  if (v < threshold) {
    return v - ((1 << nbits) - 1);
  }
  return v;
}

export function encodeBlockHuffman(
  bw: BitWriter,
  zzPtr: usize,
  prevDc: i32,
  dcCodePtr: usize,
  dcLenPtr: usize,
  acCodePtr: usize,
  acLenPtr: usize
): i32 {
  // 1. DC differential encoding
  let dc = load<i32>(zzPtr);
  let diff = dc - prevDc;
  let s = bitSize(diff);
  let hCode = <u32>load<u16>(dcCodePtr + <usize>(s << 1));
  let hLen = <i32>load<u8>(dcLenPtr + <usize>s);
  bw.putBits(hCode, hLen);
  if (s > 0) {
    let vli = diff < 0 ? diff - 1 : diff;
    bw.putBits(<u32>vli, s);
  }

  // 2. AC RLE + ZRL / EOB encoding
  let lastNonZero: i32 = 0;
  for (let k: i32 = 63; k >= 1; k--) {
    if (load<i32>(zzPtr + <usize>(k << 2)) != 0) {
      lastNonZero = k;
      break;
    }
  }

  let zeroRun: i32 = 0;
  for (let k: i32 = 1; k <= lastNonZero; k++) {
    let ac = load<i32>(zzPtr + <usize>(k << 2));
    if (ac == 0) {
      zeroRun++;
    } else {
      while (zeroRun >= 16) {
        let zCode = <u32>load<u16>(acCodePtr + (0xF0 << 1));
        let zLen = <i32>load<u8>(acLenPtr + 0xF0);
        bw.putBits(zCode, zLen);
        zeroRun -= 16;
      }
      let acBits = bitSize(ac);
      let sym = <usize>((zeroRun << 4) | acBits);
      let aCode = <u32>load<u16>(acCodePtr + (sym << 1));
      let aLen = <i32>load<u8>(acLenPtr + sym);
      bw.putBits(aCode, aLen);
      let vli = ac < 0 ? ac - 1 : ac;
      bw.putBits(<u32>vli, acBits);
      zeroRun = 0;
    }
  }

  if (lastNonZero < 63) {
    let eobCode = <u32>load<u16>(acCodePtr);
    let eobLen = <i32>load<u8>(acLenPtr);
    bw.putBits(eobCode, eobLen);
  }
  return dc;
}

export function decodeBlockHuffman(
  br: BitReader,
  zzOutPtr: usize,
  prevDc: i32,
  dcMin: usize, dcMax: usize, dcVptr: usize, dcVals: usize,
  acMin: usize, acMax: usize, acVptr: usize, acVals: usize
): i32 {
  memory.fill(zzOutPtr, 0, 256);

  let dcCat = br.decodeSymbol(dcMin, dcMax, dcVptr, dcVals);
  let dcDiff = dcCat > 0 ? receiveExtend(br.readBits(dcCat), dcCat) : 0;
  let dc = prevDc + dcDiff;
  store<i32>(zzOutPtr, dc);

  let k: i32 = 1;
  while (k < 64) {
    let sym = br.decodeSymbol(acMin, acMax, acVptr, acVals);
    if (sym == 0x00) {
      break; // EOB
    }
    if (sym == 0xF0) {
      k += 16; // ZRL
      continue;
    }
    let run = (sym >> 4) & 0x0F;
    let acCat = sym & 0x0F;
    k += run;
    if (k < 64) {
      let ac = acCat > 0 ? receiveExtend(br.readBits(acCat), acCat) : 0;
      store<i32>(zzOutPtr + <usize>(k << 2), ac);
    }
    k++;
  }
  return dc;
}
