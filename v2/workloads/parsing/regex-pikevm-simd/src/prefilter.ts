import { PREFIX_BUF } from "./compiler";

// simd128 literal-prefix prefilter using i8x16.eq & i8x16.bitmask

@inline
export function simdFindByte(hayPtr: usize, hayLen: i32, start: i32, needle: u8): i32 {
  let i = start;
  const splat = i8x16.splat(<i8>needle);

  while (i + 16 <= hayLen) {
    const chunk = v128.load(hayPtr + <usize>i);
    const eq = i8x16.eq(chunk, splat);
    const mask = i8x16.bitmask(eq);
    if (mask != 0) {
      return i + ctz<i32>(mask);
    }
    i += 16;
  }

  while (i < hayLen) {
    if (load<u8>(hayPtr + <usize>i) == needle) {
      return i;
    }
    i += 1;
  }
  return -1;
}

export function simdFindPrefix(hayPtr: usize, hayLen: i32, start: i32, prefixLen: i32): i32 {
  if (prefixLen <= 0) return start;
  const b0 = load<u8>(PREFIX_BUF);
  if (prefixLen == 1) {
    return simdFindByte(hayPtr, hayLen, start, b0);
  }

  const lastIdx = prefixLen - 1;
  const bLast = load<u8>(PREFIX_BUF + <usize>lastIdx);
  const v0 = i8x16.splat(<i8>b0);
  const vLast = i8x16.splat(<i8>bLast);

  let i = start;
  const limit = hayLen - lastIdx;

  while (i + 16 <= limit) {
    const c0 = v128.load(hayPtr + <usize>i);
    const cL = v128.load(hayPtr + <usize>(i + lastIdx));
    const hits = v128.and(i8x16.eq(c0, v0), i8x16.eq(cL, vLast));
    let mask = i8x16.bitmask(hits);
    while (mask != 0) {
      const bit = ctz<i32>(mask);
      const cand = i + bit;
      let ok = true;
      for (let k = 1; k < lastIdx; k++) {
        if (load<u8>(hayPtr + <usize>(cand + k)) != load<u8>(PREFIX_BUF + <usize>k)) {
          ok = false;
          break;
        }
      }
      if (ok) return cand;
      mask &= mask - 1;
    }
    i += 16;
  }

  while (i < limit) {
    if (load<u8>(hayPtr + <usize>i) == b0 && load<u8>(hayPtr + <usize>(i + lastIdx)) == bLast) {
      let ok = true;
      for (let k = 1; k < lastIdx; k++) {
        if (load<u8>(hayPtr + <usize>(i + k)) != load<u8>(PREFIX_BUF + <usize>k)) {
          ok = false;
          break;
        }
      }
      if (ok) return i;
    }
    i += 1;
  }
  return -1;
}
