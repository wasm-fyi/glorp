// XXH3-64 implementation with 192-byte default secret key, 64x64->128 folded multiply,
// short/midsize specializations, and 64-byte striped 8-lane accumulator pipeline.

import {
  XXH_PRIME64_1,
  XXH_PRIME64_2,
  XXH_PRIME64_3,
  XXH_PRIME64_4,
  XXH_PRIME64_5,
  xxh64Avalanche,
} from "./xxhash64";

const XXH_PRIME32_1: u64 = 0x9E3779B1;
const XXH_PRIME32_2: u64 = 0x85EBCA77;
const XXH_PRIME32_3: u64 = 0xC2B2AE3D;

const PRIME_MX1: u64 = 0x165667919E3779F9;
const PRIME_MX2: u64 = 0x9FB21C651E98DF25;

export const XXH_SECRET_DEFAULT_SIZE: i32 = 192;
export const XXH3_SECRET_SIZE_MIN: i32 = 136;
const XXH3_MIDSIZE_MAX: i32 = 240;
const XXH3_MIDSIZE_STARTOFFSET: i32 = 3;
const XXH3_MIDSIZE_LASTOFFSET: i32 = 17;
const XXH_STRIPE_LEN: i32 = 64;
const XXH_SECRET_CONSUME_RATE: i32 = 8;
const XXH_SECRET_LASTACC_START: i32 = 7;
const XXH_SECRET_MERGEACCS_START: i32 = 11;

// Official 192-byte FARSH pseudorandom default secret key (XXH3_kSecret).
export const XXH3_KSECRET: usize = memory.data<u8>([
  0xb8, 0xfe, 0x6c, 0x39, 0x23, 0xa4, 0x4b, 0xbe, 0x7c, 0x01, 0x81, 0x2c, 0xf7, 0x21, 0xad, 0x1c,
  0xde, 0xd4, 0x6d, 0xe9, 0x83, 0x90, 0x97, 0xdb, 0x72, 0x40, 0xa4, 0xa4, 0xb7, 0xb3, 0x67, 0x1f,
  0xcb, 0x79, 0xe6, 0x4e, 0xcc, 0xc0, 0xe5, 0x78, 0x82, 0x5a, 0xd0, 0x7d, 0xcc, 0xff, 0x72, 0x21,
  0xb8, 0x08, 0x46, 0x74, 0xf7, 0x43, 0x24, 0x8e, 0xe0, 0x35, 0x90, 0xe6, 0x81, 0x3a, 0x26, 0x4c,
  0x3c, 0x28, 0x52, 0xbb, 0x91, 0xc3, 0x00, 0xcb, 0x88, 0xd0, 0x65, 0x8b, 0x1b, 0x53, 0x2e, 0xa3,
  0x71, 0x64, 0x48, 0x97, 0xa2, 0x0d, 0xf9, 0x4e, 0x38, 0x19, 0xef, 0x46, 0xa9, 0xde, 0xac, 0xd8,
  0xa8, 0xfa, 0x76, 0x3f, 0xe3, 0x9c, 0x34, 0x3f, 0xf9, 0xdc, 0xbb, 0xc7, 0xc7, 0x0b, 0x4f, 0x1d,
  0x8a, 0x51, 0xe0, 0x4b, 0xcd, 0xb4, 0x59, 0x31, 0xc8, 0x9f, 0x7e, 0xc9, 0xd9, 0x78, 0x73, 0x64,
  0xea, 0xc5, 0xac, 0x83, 0x34, 0xd3, 0xeb, 0xc3, 0xc5, 0x81, 0xa0, 0xff, 0xfa, 0x13, 0x63, 0xeb,
  0x17, 0x0d, 0xdd, 0x51, 0xb7, 0xf0, 0xda, 0x49, 0xd3, 0x16, 0x55, 0x26, 0x29, 0xd4, 0x68, 0x9e,
  0x2b, 0x16, 0xbe, 0x58, 0x7d, 0x47, 0xa1, 0xfc, 0x8f, 0xf8, 0xb8, 0xd1, 0x7a, 0xd0, 0x31, 0xce,
  0x45, 0xcb, 0x3a, 0x8f, 0x95, 0x16, 0x04, 0x28, 0xaf, 0xd7, 0xfb, 0xca, 0xbb, 0x4b, 0x40, 0x7e,
]);

// Scratch buffers for custom seeded secret and 8-lane 64-bit accumulator vector.
const XXH3_CUSTOM_SECRET: usize = memory.data(192);
const XXH3_ACC: usize = memory.data(64);

@inline
function swap32(x: u32): u32 {
  return (
    ((x & 0x000000FF) << 24) |
    ((x & 0x0000FF00) << 8) |
    ((x >>> 8) & 0x0000FF00) |
    (x >>> 24)
  );
}

@inline
function swap64(x: u64): u64 {
  return (<u64>swap32(<u32>x) << 32) | <u64>swap32(<u32>(x >>> 32));
}

@inline
function mul128Fold64(lhs: u64, rhs: u64): u64 {
  const lhsLo: u64 = lhs & 0xFFFFFFFF;
  const lhsHi: u64 = lhs >>> 32;
  const rhsLo: u64 = rhs & 0xFFFFFFFF;
  const rhsHi: u64 = rhs >>> 32;

  const lo_lo: u64 = lhsLo * rhsLo;
  const hi_lo: u64 = lhsHi * rhsLo;
  const lo_hi: u64 = lhsLo * rhsHi;
  const hi_hi: u64 = lhsHi * rhsHi;

  const cross: u64 = (lo_lo >>> 32) + (hi_lo & 0xFFFFFFFF) + lo_hi;
  const upper: u64 = (hi_lo >>> 32) + (cross >>> 32) + hi_hi;
  const lower: u64 = (cross << 32) | (lo_lo & 0xFFFFFFFF);
  return lower ^ upper;
}

@inline
function xxh3Avalanche(h64: u64): u64 {
  h64 ^= h64 >>> 37;
  h64 *= PRIME_MX1;
  h64 ^= h64 >>> 32;
  return h64;
}

@inline
function xxh3Rrmxmx(h64: u64, len: u64): u64 {
  h64 ^= rotl<u64>(h64, 49) ^ rotl<u64>(h64, 24);
  h64 *= PRIME_MX2;
  h64 ^= (h64 >>> 35) + len;
  h64 *= PRIME_MX2;
  return h64 ^ (h64 >>> 28);
}

@inline
function len1to3_64b(input: usize, len: i32, secret: usize, seed: u64): u64 {
  const c1: u32 = <u32>load<u8>(input);
  const c2: u32 = <u32>load<u8>(input + <usize>(len >> 1));
  const c3: u32 = <u32>load<u8>(input + <usize>(len - 1));
  const combined: u32 = (c1 << 16) | (c2 << 24) | c3 | (<u32>len << 8);
  const bitflip: u64 = <u64>(load<u32>(secret) ^ load<u32>(secret + 4)) + seed;
  const keyed: u64 = <u64>combined ^ bitflip;
  return xxh64Avalanche(keyed);
}

@inline
function len4to8_64b(input: usize, len: i32, secret: usize, seed: u64): u64 {
  const s: u64 = seed ^ (<u64>swap32(<u32>seed) << 32);
  const input1: u64 = <u64>load<u32>(input);
  const input2: u64 = <u64>load<u32>(input + <usize>(len - 4));
  const bitflip: u64 = (load<u64>(secret + 8) ^ load<u64>(secret + 16)) - s;
  const input64: u64 = input2 + (input1 << 32);
  return xxh3Rrmxmx(input64 ^ bitflip, <u64><u32>len);
}

@inline
function len9to16_64b(input: usize, len: i32, secret: usize, seed: u64): u64 {
  const bitflip1: u64 = (load<u64>(secret + 24) ^ load<u64>(secret + 32)) + seed;
  const bitflip2: u64 = (load<u64>(secret + 40) ^ load<u64>(secret + 48)) - seed;
  const inputLo: u64 = load<u64>(input) ^ bitflip1;
  const inputHi: u64 = load<u64>(input + <usize>(len - 8)) ^ bitflip2;
  const acc: u64 = <u64><u32>len + swap64(inputLo) + inputHi + mul128Fold64(inputLo, inputHi);
  return xxh3Avalanche(acc);
}

function len0to16_64b(input: usize, len: i32, secret: usize, seed: u64): u64 {
  if (len > 8) return len9to16_64b(input, len, secret, seed);
  if (len >= 4) return len4to8_64b(input, len, secret, seed);
  if (len > 0) return len1to3_64b(input, len, secret, seed);
  return xxh64Avalanche(seed ^ (load<u64>(secret + 56) ^ load<u64>(secret + 64)));
}

@inline
function mix16B(input: usize, secret: usize, seed64: u64): u64 {
  const inputLo: u64 = load<u64>(input);
  const inputHi: u64 = load<u64>(input + 8);
  return mul128Fold64(
    inputLo ^ (load<u64>(secret) + seed64),
    inputHi ^ (load<u64>(secret + 8) - seed64)
  );
}

function len17to128_64b(input: usize, len: i32, secret: usize, seed: u64): u64 {
  let acc: u64 = <u64><u32>len * XXH_PRIME64_1;
  if (len > 32) {
    if (len > 64) {
      if (len > 96) {
        acc += mix16B(input + 48, secret + 96, seed);
        acc += mix16B(input + <usize>(len - 64), secret + 112, seed);
      }
      acc += mix16B(input + 32, secret + 64, seed);
      acc += mix16B(input + <usize>(len - 48), secret + 80, seed);
    }
    acc += mix16B(input + 16, secret + 32, seed);
    acc += mix16B(input + <usize>(len - 32), secret + 48, seed);
  }
  acc += mix16B(input, secret, seed);
  acc += mix16B(input + <usize>(len - 16), secret + 16, seed);
  return xxh3Avalanche(acc);
}

function len129to240_64b(input: usize, len: i32, secret: usize, seed: u64): u64 {
  let acc: u64 = <u64><u32>len * XXH_PRIME64_1;
  const nbRounds: i32 = len / 16;

  for (let i: i32 = 0; i < 8; i++) {
    acc += mix16B(input + <usize>(16 * i), secret + <usize>(16 * i), seed);
  }

  let accEnd: u64 = mix16B(
    input + <usize>(len - 16),
    secret + <usize>(XXH3_SECRET_SIZE_MIN - XXH3_MIDSIZE_LASTOFFSET),
    seed
  );
  acc = xxh3Avalanche(acc);

  for (let i: i32 = 8; i < nbRounds; i++) {
    accEnd += mix16B(
      input + <usize>(16 * i),
      secret + <usize>(16 * (i - 8) + XXH3_MIDSIZE_STARTOFFSET),
      seed
    );
  }

  return xxh3Avalanche(acc + accEnd);
}

@inline
function accumulate512(acc: usize, input: usize, secret: usize): void {
  for (let lane: i32 = 0; lane < 8; lane++) {
    const off: usize = <usize>(lane << 3);
    const dataVal: u64 = load<u64>(input + off);
    const dataKey: u64 = dataVal ^ load<u64>(secret + off);
    const swapOff: usize = <usize>((lane ^ 1) << 3);
    store<u64>(acc + swapOff, load<u64>(acc + swapOff) + dataVal);
    const mulAdd: u64 =
      (<u64><u32>dataKey) * (<u64><u32>(dataKey >>> 32)) + load<u64>(acc + off);
    store<u64>(acc + off, mulAdd);
  }
}

function accumulate(acc: usize, input: usize, secret: usize, nbStripes: i32): void {
  for (let n: i32 = 0; n < nbStripes; n++) {
    accumulate512(
      acc,
      input + <usize>(n * XXH_STRIPE_LEN),
      secret + <usize>(n * XXH_SECRET_CONSUME_RATE)
    );
  }
}

function scrambleAcc(acc: usize, secret: usize): void {
  for (let lane: i32 = 0; lane < 8; lane++) {
    const off: usize = <usize>(lane << 3);
    const key64: u64 = load<u64>(secret + off);
    let acc64: u64 = load<u64>(acc + off);
    acc64 ^= acc64 >>> 47;
    acc64 ^= key64;
    acc64 *= XXH_PRIME32_1;
    store<u64>(acc + off, acc64);
  }
}

function initCustomSecret(customSecret: usize, seed64: u64): void {
  const nbRounds: i32 = XXH_SECRET_DEFAULT_SIZE / 16;
  for (let i: i32 = 0; i < nbRounds; i++) {
    const off: usize = <usize>(16 * i);
    const lo: u64 = load<u64>(XXH3_KSECRET + off) + seed64;
    const hi: u64 = load<u64>(XXH3_KSECRET + off + 8) - seed64;
    store<u64>(customSecret + off, lo);
    store<u64>(customSecret + off + 8, hi);
  }
}

function mergeAccs(acc: usize, secret: usize, start: u64): u64 {
  let result64: u64 = start;
  for (let i: i32 = 0; i < 4; i++) {
    const aOff: usize = <usize>(i << 4);
    const sOff: usize = <usize>(i << 4);
    result64 += mul128Fold64(
      load<u64>(acc + aOff) ^ load<u64>(secret + sOff),
      load<u64>(acc + aOff + 8) ^ load<u64>(secret + sOff + 8)
    );
  }
  return xxh3Avalanche(result64);
}

function hashLong64b(input: usize, len: i32, secret: usize, secretSize: i32): u64 {
  store<u64>(XXH3_ACC + 0, XXH_PRIME32_3);
  store<u64>(XXH3_ACC + 8, XXH_PRIME64_1);
  store<u64>(XXH3_ACC + 16, XXH_PRIME64_2);
  store<u64>(XXH3_ACC + 24, XXH_PRIME64_3);
  store<u64>(XXH3_ACC + 32, XXH_PRIME64_4);
  store<u64>(XXH3_ACC + 40, XXH_PRIME32_2);
  store<u64>(XXH3_ACC + 48, XXH_PRIME64_5);
  store<u64>(XXH3_ACC + 56, XXH_PRIME32_1);

  const nbStripesPerBlock: i32 = (secretSize - XXH_STRIPE_LEN) / XXH_SECRET_CONSUME_RATE;
  const blockLen: i32 = XXH_STRIPE_LEN * nbStripesPerBlock;
  const nbBlocks: i32 = (len - 1) / blockLen;

  for (let n: i32 = 0; n < nbBlocks; n++) {
    accumulate(XXH3_ACC, input + <usize>(n * blockLen), secret, nbStripesPerBlock);
    scrambleAcc(XXH3_ACC, secret + <usize>(secretSize - XXH_STRIPE_LEN));
  }

  const nbStripes: i32 = ((len - 1) - blockLen * nbBlocks) / XXH_STRIPE_LEN;
  accumulate(XXH3_ACC, input + <usize>(nbBlocks * blockLen), secret, nbStripes);
  accumulate512(
    XXH3_ACC,
    input + <usize>(len - XXH_STRIPE_LEN),
    secret + <usize>(secretSize - XXH_STRIPE_LEN - XXH_SECRET_LASTACC_START)
  );

  return mergeAccs(
    XXH3_ACC,
    secret + XXH_SECRET_MERGEACCS_START,
    <u64><u32>len * XXH_PRIME64_1
  );
}

/** XXH3-64 unseeded (seed = 0, default 192-byte secret). */
export function xxh3_64(input: usize, len: i32): u64 {
  if (len <= 16) return len0to16_64b(input, len, XXH3_KSECRET, 0);
  if (len <= 128) return len17to128_64b(input, len, XXH3_KSECRET, 0);
  if (len <= XXH3_MIDSIZE_MAX) return len129to240_64b(input, len, XXH3_KSECRET, 0);
  return hashLong64b(input, len, XXH3_KSECRET, XXH_SECRET_DEFAULT_SIZE);
}

/** XXH3-64 with 64-bit seed. */
export function xxh3_64_withSeed(input: usize, len: i32, seed: u64): u64 {
  if (len <= 16) return len0to16_64b(input, len, XXH3_KSECRET, seed);
  if (len <= 128) return len17to128_64b(input, len, XXH3_KSECRET, seed);
  if (len <= XXH3_MIDSIZE_MAX) return len129to240_64b(input, len, XXH3_KSECRET, seed);
  if (seed == 0) return hashLong64b(input, len, XXH3_KSECRET, XXH_SECRET_DEFAULT_SIZE);
  initCustomSecret(XXH3_CUSTOM_SECRET, seed);
  return hashLong64b(input, len, XXH3_CUSTOM_SECRET, XXH_SECRET_DEFAULT_SIZE);
}

/** XXH3-64 with custom secret buffer (>= 136 bytes). */
export function xxh3_64_withSecret(
  input: usize,
  len: i32,
  secret: usize,
  secretSize: i32
): u64 {
  if (len <= 16) return len0to16_64b(input, len, secret, 0);
  if (len <= 128) return len17to128_64b(input, len, secret, 0);
  if (len <= XXH3_MIDSIZE_MAX) return len129to240_64b(input, len, secret, 0);
  return hashLong64b(input, len, secret, secretSize);
}
