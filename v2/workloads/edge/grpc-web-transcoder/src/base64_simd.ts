// SIMD128-accelerated Base64 codec for application/grpc-web-text streams

const B64_ENC_TABLE: string = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
export const b64EncLut: usize = memory.data(64);
export const b64DecLut: usize = memory.data(256);

let tablesReady: bool = false;

export function initBase64Tables(): void {
  if (tablesReady) return;
  for (let i = 0; i < 64; i++) {
    store<u8>(b64EncLut + <usize>i, <u8>B64_ENC_TABLE.charCodeAt(i));
  }
  memory.fill(b64DecLut, 0xFF, 256);
  for (let i = 0; i < 26; i++) {
    store<u8>(b64DecLut + <usize>(65 + i), <u8>i);       // A-Z
    store<u8>(b64DecLut + <usize>(97 + i), <u8>(26 + i)); // a-z
  }
  for (let i = 0; i < 10; i++) {
    store<u8>(b64DecLut + <usize>(48 + i), <u8>(52 + i)); // 0-9
  }
  store<u8>(b64DecLut + 43, 62); // '+'
  store<u8>(b64DecLut + 47, 63); // '/'
  tablesReady = true;
}

// SIMD128 16-byte Base64 ASCII -> 6-bit sextet mapping
// Returns -1 if any byte in the 16-byte block is non-alphabet (e.g. '=', whitespace, invalid)
@inline
function simdMap16Base64(inPtr: usize): v128 {
  const v = v128.load(inPtr);

  // Ranges:
  // 'A'..'Z' (65..90) -> sub 65
  // 'a'..'z' (97..122) -> sub 71
  // '0'..'9' (48..57) -> add 4
  // '+' (43) -> 62 (+19)
  // '/' (47) -> 63 (+16)
  const isUpper = v128.and(i8x16.ge_u(v, i8x16.splat(65)), i8x16.le_u(v, i8x16.splat(90)));
  const isLower = v128.and(i8x16.ge_u(v, i8x16.splat(97)), i8x16.le_u(v, i8x16.splat(122)));
  const isDigit = v128.and(i8x16.ge_u(v, i8x16.splat(48)), i8x16.le_u(v, i8x16.splat(57)));
  const isPlus  = i8x16.eq(v, i8x16.splat(43));
  const isSlash = i8x16.eq(v, i8x16.splat(47));

  const valid = v128.or(v128.or(isUpper, isLower), v128.or(isDigit, v128.or(isPlus, isSlash)));
  if (i8x16.bitmask(valid) != 0xFFFF) {
    return i8x16.splat(-1);
  }

  let off = v128.and(isUpper, i8x16.splat(<i8>-65));
  off = v128.or(off, v128.and(isLower, i8x16.splat(<i8>-71)));
  off = v128.or(off, v128.and(isDigit, i8x16.splat(4)));
  off = v128.or(off, v128.and(isPlus, i8x16.splat(19)));
  off = v128.or(off, v128.and(isSlash, i8x16.splat(16)));
  return i8x16.add(v, off);
}

// Streaming Base64 decoder state preserving partial 4-char quantum across chunks
export class Base64StreamDecoder {
  q0: u8 = 0;
  q1: u8 = 0;
  q2: u8 = 0;
  q3: u8 = 0;
  qCount: i32 = 0;
  padCount: i32 = 0;
  error: bool = false;

  reset(): void {
    this.qCount = 0;
    this.padCount = 0;
    this.error = false;
  }

  feed(inPtr: usize, inLen: i32, outPtr: usize, outCap: i32): i32 {
    initBase64Tables();
    let outLen: i32 = 0;
    let i: i32 = 0;

    while (i < inLen) {
      // Fast SIMD128 path when aligned on empty quantum and >= 16 bytes remain
      if (this.qCount == 0 && this.padCount == 0 && i + 16 <= inLen && outLen + 12 <= outCap) {
        const sextets = simdMap16Base64(inPtr + <usize>i);
        // Check sentinel (-1 in lane 0)
        if (i8x16.extract_lane_s(sextets, 0) >= 0) {
          // Pack 4x4 sextets -> 3x4 bytes
          const w0: u32 = (<u32>i8x16.extract_lane_u(sextets, 0) << 18) |
                          (<u32>i8x16.extract_lane_u(sextets, 1) << 12) |
                          (<u32>i8x16.extract_lane_u(sextets, 2) << 6)  |
                           <u32>i8x16.extract_lane_u(sextets, 3);
          store<u8>(outPtr + <usize>(outLen + 0), <u8>(w0 >> 16));
          store<u8>(outPtr + <usize>(outLen + 1), <u8>(w0 >> 8));
          store<u8>(outPtr + <usize>(outLen + 2), <u8>w0);

          const w1: u32 = (<u32>i8x16.extract_lane_u(sextets, 4) << 18) |
                          (<u32>i8x16.extract_lane_u(sextets, 5) << 12) |
                          (<u32>i8x16.extract_lane_u(sextets, 6) << 6)  |
                           <u32>i8x16.extract_lane_u(sextets, 7);
          store<u8>(outPtr + <usize>(outLen + 3), <u8>(w1 >> 16));
          store<u8>(outPtr + <usize>(outLen + 4), <u8>(w1 >> 8));
          store<u8>(outPtr + <usize>(outLen + 5), <u8>w1);

          const w2: u32 = (<u32>i8x16.extract_lane_u(sextets, 8)  << 18) |
                          (<u32>i8x16.extract_lane_u(sextets, 9)  << 12) |
                          (<u32>i8x16.extract_lane_u(sextets, 10) << 6)  |
                           <u32>i8x16.extract_lane_u(sextets, 11);
          store<u8>(outPtr + <usize>(outLen + 6), <u8>(w2 >> 16));
          store<u8>(outPtr + <usize>(outLen + 7), <u8>(w2 >> 8));
          store<u8>(outPtr + <usize>(outLen + 8), <u8>w2);

          const w3: u32 = (<u32>i8x16.extract_lane_u(sextets, 12) << 18) |
                          (<u32>i8x16.extract_lane_u(sextets, 13) << 12) |
                          (<u32>i8x16.extract_lane_u(sextets, 14) << 6)  |
                           <u32>i8x16.extract_lane_u(sextets, 15);
          store<u8>(outPtr + <usize>(outLen + 9),  <u8>(w3 >> 16));
          store<u8>(outPtr + <usize>(outLen + 10), <u8>(w3 >> 8));
          store<u8>(outPtr + <usize>(outLen + 11), <u8>w3);

          outLen += 12;
          i += 16;
          continue;
        }
      }

      const ch = load<u8>(inPtr + <usize>i);
      i++;
      if (ch == 32 || ch == 9 || ch == 10 || ch == 13) continue; // skip HTTP whitespace

      if (ch == 61) { // '='
        this.padCount++;
        if (this.qCount == 0) this.q0 = 0;
        else if (this.qCount == 1) this.q1 = 0;
        else if (this.qCount == 2) this.q2 = 0;
        else this.q3 = 0;
        this.qCount++;
      } else {
        if (this.padCount > 0) {
          this.error = true;
          return outLen;
        }
        const v = load<u8>(b64DecLut + <usize>ch);
        if (v == 0xFF) {
          this.error = true;
          return outLen;
        }
        if (this.qCount == 0) this.q0 = v;
        else if (this.qCount == 1) this.q1 = v;
        else if (this.qCount == 2) this.q2 = v;
        else this.q3 = v;
        this.qCount++;
      }

      if (this.qCount == 4) {
        const w: u32 = (<u32>this.q0 << 18) | (<u32>this.q1 << 12) | (<u32>this.q2 << 6) | <u32>this.q3;
        if (outLen < outCap) store<u8>(outPtr + <usize>(outLen++), <u8>(w >> 16));
        if (this.padCount < 2 && outLen < outCap) store<u8>(outPtr + <usize>(outLen++), <u8>(w >> 8));
        if (this.padCount == 0 && outLen < outCap) store<u8>(outPtr + <usize>(outLen++), <u8>w);
        this.qCount = 0;
        this.padCount = 0;
      }
    }
    return outLen;
  }
}

export function encodeBase64(inPtr: usize, inLen: i32, outPtr: usize, outCap: i32): i32 {
  initBase64Tables();
  let i: i32 = 0;
  let o: i32 = 0;
  while (i + 3 <= inLen && o + 4 <= outCap) {
    const b0 = <u32>load<u8>(inPtr + <usize>i);
    const b1 = <u32>load<u8>(inPtr + <usize>(i + 1));
    const b2 = <u32>load<u8>(inPtr + <usize>(i + 2));
    const w = (b0 << 16) | (b1 << 8) | b2;
    store<u8>(outPtr + <usize>(o + 0), load<u8>(b64EncLut + <usize>((w >> 18) & 63)));
    store<u8>(outPtr + <usize>(o + 1), load<u8>(b64EncLut + <usize>((w >> 12) & 63)));
    store<u8>(outPtr + <usize>(o + 2), load<u8>(b64EncLut + <usize>((w >> 6) & 63)));
    store<u8>(outPtr + <usize>(o + 3), load<u8>(b64EncLut + <usize>(w & 63)));
    i += 3;
    o += 4;
  }
  const rem = inLen - i;
  if (rem == 1 && o + 4 <= outCap) {
    const w = <u32>load<u8>(inPtr + <usize>i) << 16;
    store<u8>(outPtr + <usize>(o + 0), load<u8>(b64EncLut + <usize>((w >> 18) & 63)));
    store<u8>(outPtr + <usize>(o + 1), load<u8>(b64EncLut + <usize>((w >> 12) & 63)));
    store<u8>(outPtr + <usize>(o + 2), 61);
    store<u8>(outPtr + <usize>(o + 3), 61);
    o += 4;
  } else if (rem == 2 && o + 4 <= outCap) {
    const w = (<u32>load<u8>(inPtr + <usize>i) << 16) | (<u32>load<u8>(inPtr + <usize>(i + 1)) << 8);
    store<u8>(outPtr + <usize>(o + 0), load<u8>(b64EncLut + <usize>((w >> 18) & 63)));
    store<u8>(outPtr + <usize>(o + 1), load<u8>(b64EncLut + <usize>((w >> 12) & 63)));
    store<u8>(outPtr + <usize>(o + 2), load<u8>(b64EncLut + <usize>((w >> 6) & 63)));
    store<u8>(outPtr + <usize>(o + 3), 61);
    o += 4;
  }
  return o;
}
