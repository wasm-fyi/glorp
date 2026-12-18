// xxHash64 one-shot and streaming implementation with a static 4-lane 64-bit accumulator vector.

export const XXH_PRIME64_1: u64 = 0x9E3779B185EBCA87;
export const XXH_PRIME64_2: u64 = 0xC2B2AE3D27D4EB4F;
export const XXH_PRIME64_3: u64 = 0x165667B19E3779F9;
export const XXH_PRIME64_4: u64 = 0x85EBCA77C2B2AE63;
export const XXH_PRIME64_5: u64 = 0x27D4EB2F165667C5;

// Static 4-lane 64-bit accumulator vector (v1, v2, v3, v4) and 32-byte staging buffer.
const XXH64_ACC_VEC: usize = memory.data(4 * 8);
const XXH64_MEM64: usize = memory.data(32);
let xxh64TotalLen: u64 = 0;
let xxh64MemSize: i32 = 0;

@inline
export function copyBytes(dst: usize, src: usize, len: i32): void {
  for (let i: i32 = 0; i < len; i++) {
    store<u8>(dst + <usize>i, load<u8>(src + <usize>i));
  }
}

@inline
export function xxh64Round(acc: u64, input: u64): u64 {
  acc += input * XXH_PRIME64_2;
  acc = rotl<u64>(acc, 31);
  acc *= XXH_PRIME64_1;
  return acc;
}

@inline
export function xxh64MergeRound(acc: u64, val: u64): u64 {
  val = xxh64Round(0, val);
  acc ^= val;
  acc = acc * XXH_PRIME64_1 + XXH_PRIME64_4;
  return acc;
}

@inline
export function xxh64Avalanche(hash: u64): u64 {
  hash ^= hash >>> 33;
  hash *= XXH_PRIME64_2;
  hash ^= hash >>> 29;
  hash *= XXH_PRIME64_3;
  hash ^= hash >>> 32;
  return hash;
}

function xxh64Finalize(hash: u64, ptr: usize, len: i32): u64 {
  let rem: i32 = len & 31;
  let p: usize = ptr;

  while (rem >= 8) {
    const k1: u64 = xxh64Round(0, load<u64>(p));
    p += 8;
    hash ^= k1;
    hash = rotl<u64>(hash, 27) * XXH_PRIME64_1 + XXH_PRIME64_4;
    rem -= 8;
  }
  if (rem >= 4) {
    hash ^= <u64>load<u32>(p) * XXH_PRIME64_1;
    p += 4;
    hash = rotl<u64>(hash, 23) * XXH_PRIME64_2 + XXH_PRIME64_3;
    rem -= 4;
  }
  while (rem > 0) {
    hash ^= <u64>load<u8>(p) * XXH_PRIME64_5;
    p += 1;
    hash = rotl<u64>(hash, 11) * XXH_PRIME64_1;
    rem -= 1;
  }
  return xxh64Avalanche(hash);
}

/** One-shot 64-bit xxHash64 over linear-memory buffer. */
export function xxh64(input: usize, len: i32, seed: u64): u64 {
  let p: usize = input;
  let h64: u64;

  if (len >= 32) {
    const bEnd: usize = p + <usize>len;
    const limit: usize = bEnd - 31;
    let v1: u64 = seed + XXH_PRIME64_1 + XXH_PRIME64_2;
    let v2: u64 = seed + XXH_PRIME64_2;
    let v3: u64 = seed;
    let v4: u64 = seed - XXH_PRIME64_1;

    do {
      v1 = xxh64Round(v1, load<u64>(p));
      v2 = xxh64Round(v2, load<u64>(p + 8));
      v3 = xxh64Round(v3, load<u64>(p + 16));
      v4 = xxh64Round(v4, load<u64>(p + 24));
      p += 32;
    } while (p < limit);

    h64 = rotl<u64>(v1, 1) + rotl<u64>(v2, 7) + rotl<u64>(v3, 12) + rotl<u64>(v4, 18);
    h64 = xxh64MergeRound(h64, v1);
    h64 = xxh64MergeRound(h64, v2);
    h64 = xxh64MergeRound(h64, v3);
    h64 = xxh64MergeRound(h64, v4);
  } else {
    h64 = seed + XXH_PRIME64_5;
  }

  h64 += <u64><u32>len;
  return xxh64Finalize(h64, p, len);
}

/** Reset streaming xxHash64 state using the 4-lane accumulator vector. */
export function xxh64Reset(seed: u64): void {
  xxh64TotalLen = 0;
  xxh64MemSize = 0;
  store<u64>(XXH64_ACC_VEC + 0, seed + XXH_PRIME64_1 + XXH_PRIME64_2);
  store<u64>(XXH64_ACC_VEC + 8, seed + XXH_PRIME64_2);
  store<u64>(XXH64_ACC_VEC + 16, seed);
  store<u64>(XXH64_ACC_VEC + 24, seed - XXH_PRIME64_1);
}

/** Feed a slice into streaming xxHash64 state. */
export function xxh64Update(input: usize, len: i32): void {
  if (len <= 0) return;

  let p: usize = input;
  const bEnd: usize = p + <usize>len;
  xxh64TotalLen += <u64><u32>len;

  if (xxh64MemSize + len < 32) {
    copyBytes(XXH64_MEM64 + <usize>xxh64MemSize, p, len);
    xxh64MemSize += len;
    return;
  }

  let v1: u64 = load<u64>(XXH64_ACC_VEC + 0);
  let v2: u64 = load<u64>(XXH64_ACC_VEC + 8);
  let v3: u64 = load<u64>(XXH64_ACC_VEC + 16);
  let v4: u64 = load<u64>(XXH64_ACC_VEC + 24);

  if (xxh64MemSize > 0) {
    const fill: i32 = 32 - xxh64MemSize;
    copyBytes(XXH64_MEM64 + <usize>xxh64MemSize, p, fill);
    v1 = xxh64Round(v1, load<u64>(XXH64_MEM64 + 0));
    v2 = xxh64Round(v2, load<u64>(XXH64_MEM64 + 8));
    v3 = xxh64Round(v3, load<u64>(XXH64_MEM64 + 16));
    v4 = xxh64Round(v4, load<u64>(XXH64_MEM64 + 24));
    p += <usize>fill;
    xxh64MemSize = 0;
  }

  if (p + 32 <= bEnd) {
    const limit: usize = bEnd - 32;
    do {
      v1 = xxh64Round(v1, load<u64>(p));
      v2 = xxh64Round(v2, load<u64>(p + 8));
      v3 = xxh64Round(v3, load<u64>(p + 16));
      v4 = xxh64Round(v4, load<u64>(p + 24));
      p += 32;
    } while (p <= limit);
  }

  store<u64>(XXH64_ACC_VEC + 0, v1);
  store<u64>(XXH64_ACC_VEC + 8, v2);
  store<u64>(XXH64_ACC_VEC + 16, v3);
  store<u64>(XXH64_ACC_VEC + 24, v4);

  if (p < bEnd) {
    const tailLen: i32 = <i32>(bEnd - p);
    copyBytes(XXH64_MEM64, p, tailLen);
    xxh64MemSize = tailLen;
  }
}

/** Finalize streaming xxHash64 digest without mutating the accumulator state. */
export function xxh64Digest(): u64 {
  let h64: u64;
  if (xxh64TotalLen >= 32) {
    const v1: u64 = load<u64>(XXH64_ACC_VEC + 0);
    const v2: u64 = load<u64>(XXH64_ACC_VEC + 8);
    const v3: u64 = load<u64>(XXH64_ACC_VEC + 16);
    const v4: u64 = load<u64>(XXH64_ACC_VEC + 24);
    h64 = rotl<u64>(v1, 1) + rotl<u64>(v2, 7) + rotl<u64>(v3, 12) + rotl<u64>(v4, 18);
    h64 = xxh64MergeRound(h64, v1);
    h64 = xxh64MergeRound(h64, v2);
    h64 = xxh64MergeRound(h64, v3);
    h64 = xxh64MergeRound(h64, v4);
  } else {
    h64 = load<u64>(XXH64_ACC_VEC + 16) + XXH_PRIME64_5;
  }

  h64 += xxh64TotalLen;
  return xxh64Finalize(h64, XXH64_MEM64, <i32>(xxh64TotalLen & 31));
}
