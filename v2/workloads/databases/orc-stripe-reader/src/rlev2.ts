// Apache ORC RLEv2 + Boolean RLE encoder & decoder operating on static memory arenas.

// ORC RLEv2 5-bit encoded width -> actual bit width table (32 entries)
@inline
export function decodeBitWidth(encoded: u32): u32 {
  if (encoded <= 23) return encoded + 1;
  if (encoded == 24) return 26;
  if (encoded == 25) return 28;
  if (encoded == 26) return 30;
  if (encoded == 27) return 32;
  if (encoded == 28) return 40;
  if (encoded == 29) return 48;
  if (encoded == 30) return 56;
  return 64;
}

@inline
export function encodeBitWidth(bits: u32): u32 {
  if (bits <= 1) return 0; // bit-width 1 -> code 0
  if (bits <= 24) return bits - 1;
  if (bits <= 26) return 24;
  if (bits <= 28) return 25;
  if (bits <= 30) return 26;
  if (bits <= 32) return 27;
  if (bits <= 40) return 28;
  if (bits <= 48) return 29;
  if (bits <= 56) return 30;
  return 31;
}

@inline
export function alignedBitWidth(bits: u32): u32 {
  return decodeBitWidth(encodeBitWidth(bits));
}

@inline
export function zigzagEncode(v: i64): u64 {
  return <u64>((v << 1) ^ (v >> 63));
}

@inline
export function zigzagDecode(v: u64): i64 {
  return <i64>(v >> 1) ^ -(<i64>(v & 1));
}

@inline
export function bitsRequiredU64(v: u64): u32 {
  if (v == 0) return 1;
  return 64 - <u32>clz(v);
}

// Bit writer/reader state stored in linear memory to avoid heap allocations
export const STREAM_BUF_CAP: i32 = 131072; // 128 KB stream buffer

export function writeVarintU64(bufPtr: usize, pos: i32, val: u64): i32 {
  let v = val;
  while (v >= 0x80) {
    store<u8>(bufPtr + <usize>pos, <u8>((v & 0x7f) | 0x80));
    pos++;
    v >>= 7;
  }
  store<u8>(bufPtr + <usize>pos, <u8>(v & 0x7f));
  return pos + 1;
}

export function readVarintU64(bufPtr: usize, posPtr: usize): u64 {
  let pos = load<i32>(posPtr);
  let res: u64 = 0;
  let shift: u32 = 0;
  while (true) {
    const b: u64 = <u64>load<u8>(bufPtr + <usize>pos);
    pos++;
    res |= (b & 0x7f) << shift;
    if ((b & 0x80) == 0) break;
    shift += 7;
  }
  store<i32>(posPtr, pos);
  return res;
}

// Encode MSB-first bit-packed unsigned values into bufPtr[pos..]
export function writeBitPacked(
  bufPtr: usize,
  pos: i32,
  valsPtr: usize,
  count: i32,
  bitWidth: u32
): i32 {
  let curByte: u32 = 0;
  let bitsInByte: u32 = 0;
  for (let i = 0; i < count; i++) {
    const v: u64 = load<u64>(valsPtr + <usize>(i * 8));
    let rem: u32 = bitWidth;
    while (rem > 0) {
      const space: u32 = 8 - bitsInByte;
      const take: u32 = rem < space ? rem : space;
      const shift: u32 = rem - take;
      const chunk: u32 = <u32>((v >> shift) & ((<u64>1 << take) - 1));
      curByte = (curByte << take) | chunk;
      bitsInByte += take;
      rem -= take;
      if (bitsInByte == 8) {
        store<u8>(bufPtr + <usize>pos, <u8>curByte);
        pos++;
        curByte = 0;
        bitsInByte = 0;
      }
    }
  }
  if (bitsInByte > 0) {
    curByte <<= (8 - bitsInByte);
    store<u8>(bufPtr + <usize>pos, <u8>curByte);
    pos++;
  }
  return pos;
}

// Decode MSB-first bit-packed unsigned values from bufPtr[pos..]
export function readBitPacked(
  bufPtr: usize,
  pos: i32,
  outPtr: usize,
  count: i32,
  bitWidth: u32
): i32 {
  let curByte: u32 = 0;
  let bitsLeft: u32 = 0;
  for (let i = 0; i < count; i++) {
    let acc: u64 = 0;
    let rem: u32 = bitWidth;
    while (rem > 0) {
      if (bitsLeft == 0) {
        curByte = <u32>load<u8>(bufPtr + <usize>pos);
        pos++;
        bitsLeft = 8;
      }
      const take: u32 = rem < bitsLeft ? rem : bitsLeft;
      const shift: u32 = bitsLeft - take;
      const chunk: u32 = (curByte >> shift) & ((1 << take) - 1);
      acc = (acc << take) | <u64>chunk;
      bitsLeft -= take;
      rem -= take;
    }
    store<u64>(outPtr + <usize>(i * 8), acc);
  }
  return pos;
}

// ORC Boolean Byte RLE encoder (packs booleans MSB-first into bytes, then Byte-RLE encodes)
export function encodeBoolStream(
  flagsPtr: usize, // u8[numRows], 0 or 1
  numRows: i32,
  outBuf: usize,
  scratchBytes: usize
): i32 {
  const numBytes = (numRows + 7) >> 3;
  for (let b = 0; b < numBytes; b++) {
    let byteVal: u8 = 0;
    const base = b << 3;
    for (let k = 0; k < 8; k++) {
      const idx = base + k;
      if (idx < numRows && load<u8>(flagsPtr + <usize>idx) != 0) {
        byteVal = <u8>(<u32>byteVal | (<u32>1 << <u32>(7 - k)));
      }
    }
    store<u8>(scratchBytes + <usize>b, byteVal);
  }

  let outPos = 0;
  let i = 0;
  while (i < numBytes) {
    const val = load<u8>(scratchBytes + <usize>i);
    let run = 1;
    while (i + run < numBytes && run < 130 && load<u8>(scratchBytes + <usize>(i + run)) == val) {
      run++;
    }
    if (run >= 3) {
      store<u8>(outBuf + <usize>outPos, <u8>(run - 3));
      store<u8>(outBuf + <usize>(outPos + 1), val);
      outPos += 2;
      i += run;
    } else {
      // Literal block up to 128 bytes
      let litStart = i;
      let litLen = 0;
      while (i < numBytes && litLen < 128) {
        const cur = load<u8>(scratchBytes + <usize>i);
        let r = 1;
        while (i + r < numBytes && r < 3 && load<u8>(scratchBytes + <usize>(i + r)) == cur) {
          r++;
        }
        if (r >= 3) break;
        i++;
        litLen++;
      }
      store<u8>(outBuf + <usize>outPos, <u8>(<i8>(-litLen)));
      outPos++;
      for (let k = 0; k < litLen; k++) {
        store<u8>(outBuf + <usize>outPos, load<u8>(scratchBytes + <usize>(litStart + k)));
        outPos++;
      }
    }
  }
  return outPos;
}

// ORC Boolean Byte RLE decoder: outputs packed bitmask bytes (MSB-first) and byte flags (0/1)
export function decodeBoolStream(
  inBuf: usize,
  inLen: i32,
  numRows: i32,
  outFlags: usize,
  outMaskBytes: usize
): i32 {
  let inPos = 0;
  let byteIdx = 0;
  const targetBytes = (numRows + 7) >> 3;

  while (inPos < inLen && byteIdx < targetBytes) {
    const hdr = <i32>load<i8>(inBuf + <usize>inPos);
    inPos++;
    if (hdr >= 0) {
      const runLen = hdr + 3;
      const val = load<u8>(inBuf + <usize>inPos);
      inPos++;
      for (let k = 0; k < runLen && byteIdx < targetBytes; k++) {
        store<u8>(outMaskBytes + <usize>byteIdx, val);
        byteIdx++;
      }
    } else {
      const litLen = -hdr;
      for (let k = 0; k < litLen && byteIdx < targetBytes; k++) {
        store<u8>(outMaskBytes + <usize>byteIdx, load<u8>(inBuf + <usize>inPos));
        inPos++;
        byteIdx++;
      }
    }
  }

  for (let r = 0; r < numRows; r++) {
    const b = load<u8>(outMaskBytes + <usize>(r >> 3));
    const bit = (b >> <u8>(7 - (r & 7))) & 1;
    store<u8>(outFlags + <usize>r, bit);
  }
  return byteIdx;
}

// Encode a Short Repeat RLEv2 run (3..10 identical values)
export function encodeShortRepeat(
  outBuf: usize,
  pos: i32,
  val: i64,
  count: i32,
  signedVal: bool
): i32 {
  const encVal: u64 = signedVal ? zigzagEncode(val) : <u64>val;
  const bits = bitsRequiredU64(encVal);
  const byteWidth: u32 = (bits + 7) >> 3;
  const header: u8 = <u8>(((byteWidth - 1) << 3) | <u32>(count - 3));
  store<u8>(outBuf + <usize>pos, header);
  pos++;
  for (let b = <i32>byteWidth - 1; b >= 0; b--) {
    store<u8>(outBuf + <usize>pos, <u8>((encVal >> <u32>(b * 8)) & 0xff));
    pos++;
  }
  return pos;
}

// Encode a Direct RLEv2 run (1..512 values)
export function encodeDirect(
  outBuf: usize,
  pos: i32,
  valsPtr: usize,
  count: i32,
  signedVal: bool,
  tmpU64: usize
): i32 {
  let maxBits: u32 = 1;
  for (let i = 0; i < count; i++) {
    const raw = load<i64>(valsPtr + <usize>(i * 8));
    const u = signedVal ? zigzagEncode(raw) : <u64>raw;
    store<u64>(tmpU64 + <usize>(i * 8), u);
    const b = bitsRequiredU64(u);
    if (b > maxBits) maxBits = b;
  }
  const fbCode = encodeBitWidth(maxBits);
  const fb = decodeBitWidth(fbCode);
  const lenM1 = count - 1;
  store<u8>(outBuf + <usize>pos, <u8>(0x40 | (fbCode << 1) | <u32>((lenM1 >> 8) & 1)));
  store<u8>(outBuf + <usize>(pos + 1), <u8>(lenM1 & 0xff));
  return writeBitPacked(outBuf, pos + 2, tmpU64, count, fb);
}

// Encode a Delta RLEv2 run (1..512 monotonic values)
export function encodeDelta(
  outBuf: usize,
  pos: i32,
  valsPtr: usize,
  count: i32,
  signedVal: bool,
  tmpU64: usize
): i32 {
  const v0 = load<i64>(valsPtr);
  const v1 = count > 1 ? load<i64>(valsPtr + 8) : v0;
  const deltaBase: i64 = v1 - v0;
  const isNeg: bool = deltaBase < 0;

  let isFixedDelta = true;
  let maxDeltaBits: u32 = 1;
  for (let i = 2; i < count; i++) {
    const d = load<i64>(valsPtr + <usize>(i * 8)) - load<i64>(valsPtr + <usize>((i - 1) * 8));
    if (d != deltaBase) isFixedDelta = false;
    const mag: u64 = isNeg ? <u64>(-d) : <u64>d;
    store<u64>(tmpU64 + <usize>((i - 2) * 8), mag);
    const b = bitsRequiredU64(mag);
    if (b > maxDeltaBits) maxDeltaBits = b;
  }

  let fbCode: u32 = 0;
  let fb: u32 = 0;
  if (!isFixedDelta && count > 2) {
    fbCode = encodeBitWidth(maxDeltaBits);
    fb = decodeBitWidth(fbCode);
  }
  const lenM1 = count - 1;
  store<u8>(outBuf + <usize>pos, <u8>(0xC0 | (fbCode << 1) | <u32>((lenM1 >> 8) & 1)));
  store<u8>(outBuf + <usize>(pos + 1), <u8>(lenM1 & 0xff));
  pos += 2;

  const baseEnc: u64 = signedVal ? zigzagEncode(v0) : <u64>v0;
  pos = writeVarintU64(outBuf, pos, baseEnc);
  pos = writeVarintU64(outBuf, pos, zigzagEncode(deltaBase));

  if (fb > 0 && count > 2) {
    pos = writeBitPacked(outBuf, pos, tmpU64, count - 2, fb);
  }
  return pos;
}

// Encode a Patched Base RLEv2 run (values mostly within small range above minBase, with outlier patches)
export function encodePatchedBase(
  outBuf: usize,
  pos: i32,
  valsPtr: usize,
  count: i32,
  baseBitsLimit: u32,
  tmpU64: usize,
  patchScratch: usize
): i32 {
  let minVal = load<i64>(valsPtr);
  for (let i = 1; i < count; i++) {
    const v = load<i64>(valsPtr + <usize>(i * 8));
    if (v < minVal) minVal = v;
  }

  const fbCode = encodeBitWidth(baseBitsLimit);
  const fb = decodeBitWidth(fbCode);
  const lowMask: u64 = (<u64>1 << fb) - 1;

  let patchCount = 0;
  let maxPatchVal: u64 = 0;
  let prevIdx = 0;
  let maxGap: u32 = 1;

  for (let i = 0; i < count; i++) {
    const diff: u64 = <u64>(load<i64>(valsPtr + <usize>(i * 8)) - minVal);
    store<u64>(tmpU64 + <usize>(i * 8), diff & lowMask);
    const high: u64 = diff >> fb;
    if (high != 0) {
      const gap = <u32>(i - prevIdx);
      if (gap > maxGap) maxGap = gap;
      if (high > maxPatchVal) maxPatchVal = high;
      store<u32>(patchScratch + <usize>(patchCount * 16), gap);
      store<u64>(patchScratch + <usize>(patchCount * 16 + 8), high);
      patchCount++;
      prevIdx = i;
    }
  }

  const pgw: u32 = bitsRequiredU64(<u64>maxGap);
  const pwCode: u32 = encodeBitWidth(bitsRequiredU64(maxPatchVal));
  const pw: u32 = decodeBitWidth(pwCode);

  const isNegBase = minVal < 0;
  const baseMag: u64 = isNegBase ? <u64>(-minVal) : <u64>minVal;
  // Need 1 extra bit for sign in ORC signed-magnitude base
  const bw: u32 = (bitsRequiredU64(baseMag) + 1 + 7) >> 3;

  const lenM1 = count - 1;
  store<u8>(outBuf + <usize>pos, <u8>(0x80 | (fbCode << 1) | <u32>((lenM1 >> 8) & 1)));
  store<u8>(outBuf + <usize>(pos + 1), <u8>(lenM1 & 0xff));
  store<u8>(outBuf + <usize>(pos + 2), <u8>(((bw - 1) << 5) | pwCode));
  store<u8>(outBuf + <usize>(pos + 3), <u8>(((pgw - 1) << 5) | <u32>patchCount));
  pos += 4;

  for (let b = <i32>bw - 1; b >= 0; b--) {
    let byteOut: u8 = <u8>((baseMag >> <u32>(b * 8)) & 0xff);
    if (b == <i32>bw - 1 && isNegBase) {
      byteOut |= 0x80;
    }
    store<u8>(outBuf + <usize>pos, byteOut);
    pos++;
  }

  pos = writeBitPacked(outBuf, pos, tmpU64, count, fb);

  // Pack patches: each patch is (gap: pgw bits) followed by (patchVal: pw bits)
  const pWidth = pgw + pw;
  for (let p = 0; p < patchCount; p++) {
    const gap = <u64>load<u32>(patchScratch + <usize>(p * 16));
    const pval = load<u64>(patchScratch + <usize>(p * 16 + 8));
    store<u64>(tmpU64 + <usize>(p * 8), (gap << pw) | pval);
  }
  if (patchCount > 0) {
    pos = writeBitPacked(outBuf, pos, tmpU64, patchCount, pWidth);
  }
  return pos;
}

// Decode all four ORC RLEv2 sub-encodings into flat i64 array outVals[0..numValues-1]
export function decodeRleV2Stream(
  inBuf: usize,
  inLen: i32,
  numValues: i32,
  signedVal: bool,
  outVals: usize,
  scratchU64: usize,
  varPosPtr: usize
): i32 {
  let pos = 0;
  let outIdx = 0;

  while (pos < inLen && outIdx < numValues) {
    const b0: u32 = <u32>load<u8>(inBuf + <usize>pos);
    pos++;
    const encType: u32 = (b0 >> 6) & 0x03;

    if (encType == 0) {
      // SHORT_REPEAT
      const width: i32 = <i32>((b0 >> 3) & 0x07) + 1;
      const count: i32 = <i32>(b0 & 0x07) + 3;
      let raw: u64 = 0;
      for (let b = 0; b < width; b++) {
        raw = (raw << 8) | <u64>load<u8>(inBuf + <usize>pos);
        pos++;
      }
      const val: i64 = signedVal ? zigzagDecode(raw) : <i64>raw;
      for (let k = 0; k < count && outIdx < numValues; k++) {
        store<i64>(outVals + <usize>(outIdx * 8), val);
        outIdx++;
      }
    } else if (encType == 1) {
      // DIRECT
      const fbCode: u32 = (b0 >> 1) & 0x1F;
      const fb: u32 = decodeBitWidth(fbCode);
      const b1: u32 = <u32>load<u8>(inBuf + <usize>pos);
      pos++;
      const count: i32 = <i32>(((b0 & 0x01) << 8) | b1) + 1;
      pos = readBitPacked(inBuf, pos, scratchU64, count, fb);
      for (let k = 0; k < count && outIdx < numValues; k++) {
        const u = load<u64>(scratchU64 + <usize>(k * 8));
        const val: i64 = signedVal ? zigzagDecode(u) : <i64>u;
        store<i64>(outVals + <usize>(outIdx * 8), val);
        outIdx++;
      }
    } else if (encType == 2) {
      // PATCHED_BASE
      const fbCode: u32 = (b0 >> 1) & 0x1F;
      const fb: u32 = decodeBitWidth(fbCode);
      const b1: u32 = <u32>load<u8>(inBuf + <usize>pos);
      const b2: u32 = <u32>load<u8>(inBuf + <usize>(pos + 1));
      const b3: u32 = <u32>load<u8>(inBuf + <usize>(pos + 2));
      pos += 3;

      const count: i32 = <i32>(((b0 & 0x01) << 8) | b1) + 1;
      const bw: i32 = <i32>((b2 >> 5) & 0x07) + 1;
      const pw: u32 = decodeBitWidth(b2 & 0x1F);
      const pgw: u32 = ((b3 >> 5) & 0x07) + 1;
      const pll: i32 = <i32>(b3 & 0x1F);

      let baseMag: u64 = 0;
      let isNeg = false;
      for (let b = 0; b < bw; b++) {
        let bv: u8 = load<u8>(inBuf + <usize>pos);
        pos++;
        if (b == 0 && (bv & 0x80) != 0) {
          isNeg = true;
          bv &= 0x7F;
        }
        baseMag = (baseMag << 8) | <u64>bv;
      }
      const base: i64 = isNeg ? -(<i64>baseMag) : <i64>baseMag;

      pos = readBitPacked(inBuf, pos, scratchU64, count, fb);

      if (pll > 0) {
        const patchScratch = scratchU64 + <usize>(512 * 8);
        pos = readBitPacked(inBuf, pos, patchScratch, pll, pgw + pw);
        const pwMask: u64 = (<u64>1 << pw) - 1;
        let curIdx = 0;
        for (let p = 0; p < pll; p++) {
          const packed = load<u64>(patchScratch + <usize>(p * 8));
          const gap = <i32>(packed >> pw);
          const pval = packed & pwMask;
          curIdx += gap;
          const prev = load<u64>(scratchU64 + <usize>(curIdx * 8));
          store<u64>(scratchU64 + <usize>(curIdx * 8), prev | (pval << fb));
        }
      }

      for (let k = 0; k < count && outIdx < numValues; k++) {
        const v = base + <i64>load<u64>(scratchU64 + <usize>(k * 8));
        store<i64>(outVals + <usize>(outIdx * 8), v);
        outIdx++;
      }
    } else {
      // DELTA
      const fbCode: u32 = (b0 >> 1) & 0x1F;
      const b1: u32 = <u32>load<u8>(inBuf + <usize>pos);
      pos++;
      const count: i32 = <i32>(((b0 & 0x01) << 8) | b1) + 1;

      store<i32>(varPosPtr, pos);
      const rawBase = readVarintU64(inBuf, varPosPtr);
      const rawDelta = readVarintU64(inBuf, varPosPtr);
      pos = load<i32>(varPosPtr);

      const base: i64 = signedVal ? zigzagDecode(rawBase) : <i64>rawBase;
      const deltaBase: i64 = zigzagDecode(rawDelta);

      if (outIdx < numValues) {
        store<i64>(outVals + <usize>(outIdx * 8), base);
        outIdx++;
      }
      let prevVal = base;
      if (count > 1 && outIdx < numValues) {
        prevVal = base + deltaBase;
        store<i64>(outVals + <usize>(outIdx * 8), prevVal);
        outIdx++;
      }
      if (count > 2) {
        if (fbCode == 0) {
          for (let k = 2; k < count && outIdx < numValues; k++) {
            prevVal += deltaBase;
            store<i64>(outVals + <usize>(outIdx * 8), prevVal);
            outIdx++;
          }
        } else {
          const fb = decodeBitWidth(fbCode);
          pos = readBitPacked(inBuf, pos, scratchU64, count - 2, fb);
          const negDelta = deltaBase < 0;
          for (let k = 2; k < count && outIdx < numValues; k++) {
            const mag = load<u64>(scratchU64 + <usize>((k - 2) * 8));
            prevVal += negDelta ? -(<i64>mag) : <i64>mag;
            store<i64>(outVals + <usize>(outIdx * 8), prevVal);
            outIdx++;
          }
        }
      }
    }
  }
  return outIdx;
}
