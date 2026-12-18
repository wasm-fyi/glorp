// Official xxHash v0.8.2 sanity-vector verification and SMHasher strict avalanche testing.

import { xxh64, xxh64Reset, xxh64Update, xxh64Digest } from "./xxhash64";
import { XXH3_SECRET_SIZE_MIN, xxh3_64, xxh3_64_withSecret, xxh3_64_withSeed } from "./xxh3";

const TEST_PRIME32: u64 = 2654435761;
const TEST_PRIME64: u64 = 11400714785074694797;

export const SANITY_BUF_SIZE: i32 = 2367;
const AVALANCHE_OUT_COUNTS: usize = memory.data(64 * 4);

/** Fills buffer with xxHash's canonical PRNG byte sequence from xsum_sanity_check.c. */
export function fillTestBuffer(buf: usize, len: i32): void {
  let byteGen: u64 = TEST_PRIME32;
  for (let i: i32 = 0; i < len; i++) {
    store<u8>(buf + <usize>i, <u8>(byteGen >>> 56));
    byteGen *= TEST_PRIME64;
  }
}

const XXH64_VEC_COUNT: i32 = 9;
const XXH64_VECS_LEN: usize = memory.data<i32>([0, 0, 1, 1, 4, 14, 14, 222, 222]);
const XXH64_VECS_SEED: usize = memory.data<u64>([
  0, TEST_PRIME32, 0, TEST_PRIME32, 0, 0, TEST_PRIME32, 0, TEST_PRIME32,
]);
const XXH64_VECS_EXP: usize = memory.data<u64>([
  0xEF46DB3751D8E999, 0xAC75FDA2929B17EF, 0xE934A84ADB052768,
  0x5014607643A9B4C3, 0x9136A0DCA57457EE, 0x8282DCC4994E35C8,
  0xC3BD6BF63DEB6DF0, 0xB641AE8CB691C174, 0x20CB8AB7AE10C14A,
]);

const XXH3_VEC_COUNT: i32 = 28;
const XXH3_VECS_LEN: usize = memory.data<i32>([
  0, 0, 1, 1, 6, 6, 12, 12, 24, 24, 48, 48, 80, 80, 195, 195,
  403, 403, 512, 512, 2048, 2048, 2099, 2099, 2240, 2240, 2367, 2367,
]);
const XXH3_VECS_SEED: usize = memory.data<u64>([
  0, TEST_PRIME64, 0, TEST_PRIME64, 0, TEST_PRIME64, 0, TEST_PRIME64,
  0, TEST_PRIME64, 0, TEST_PRIME64, 0, TEST_PRIME64, 0, TEST_PRIME64,
  0, TEST_PRIME64, 0, TEST_PRIME64, 0, TEST_PRIME64, 0, TEST_PRIME64,
  0, TEST_PRIME64, 0, TEST_PRIME64,
]);
const XXH3_VECS_EXP: usize = memory.data<u64>([
  0x2D06800538D394C2, 0xA8A6B918B2F0364A,
  0xC44BDFF4074EECDB, 0x032BE332DD766EF8,
  0x27B56A84CD2D7325, 0x84589C116AB59AB9,
  0xA713DAF0DFBB77E7, 0xE7303E1B2336DE0E,
  0xA3FE70BF9D3510EB, 0x850E80FC35BDD690,
  0x397DA259ECBA1F11, 0xADC2CBAA44ACC616,
  0xBCDEFBBB2C47C90A, 0xC6DD0CB699532E73,
  0xCD94217EE362EC3A, 0xBA68003D370CB3D9,
  0xCDEB804D65C6DEA4, 0x6259F6ECFD6443FD,
  0x617E49599013CB6B, 0x3CE457DE14C27708,
  0xDD59E2C3A5F038E0, 0x66F81670669ABABC,
  0xC6B9D9B3FC9AC765, 0x184F316843663974,
  0x6E73A90539CF2948, 0x757BA8487D1B5247,
  0xCB37AEB9E5D361ED, 0xD2DB3415B942B42A,
]);

const SEC_VEC_COUNT: i32 = 13;
const SEC_VECS_LEN: usize = memory.data<i32>([0, 1, 6, 12, 24, 48, 80, 195, 403, 512, 2048, 2367, 64 * 10 * 3]);
const SEC_VECS_EXP: usize = memory.data<u64>([
  0x3559D64878C5C66C, 0x8A52451418B2DA4D, 0x82C90AB0519369AD,
  0x14631E773B78EC57, 0xCDD5542E4A9D9FE8, 0x33ABD54D094B2534,
  0xE687BA1684965297, 0xA057273F5EECFB20, 0x14546019124D43B8,
  0x7564693DD526E28D, 0xD32E975821D6519F, 0x293FA8E5173BB5E7,
  0x751D2EC54BC6038B,
]);

const AVALANCHE_KEY_COUNT: i32 = 6;
const AVALANCHE_KEY_LENS: usize = memory.data<i32>([8, 16, 64, 160, 256, 512]);

/** Verifies XXH64 (one-shot + streaming) and XXH3-64 against official v0.8.2 test vectors. */
export function verifyReferenceVectors(buf: usize): u64 {
  let digest: u64 = 0x9E3779B97F4A7C15;

  // 1. XXH64 official vectors (unseeded & seeded with PRIME32)
  for (let i: i32 = 0; i < XXH64_VEC_COUNT; i++) {
    const len: i32 = load<i32>(XXH64_VECS_LEN + <usize>(i << 2));
    const seed: u64 = load<u64>(XXH64_VECS_SEED + <usize>(i << 3));
    const exp: u64 = load<u64>(XXH64_VECS_EXP + <usize>(i << 3));

    const got: u64 = xxh64(buf, len, seed);
    if (got != exp) return 0xDEAD010000000000 | <u64><u32>i;

    // Verify streaming single-shot and byte-by-byte equivalence
    xxh64Reset(seed);
    xxh64Update(buf, len);
    if (xxh64Digest() != exp) return 0xDEAD020000000000 | <u64><u32>i;

    xxh64Reset(seed);
    for (let pos: i32 = 0; pos < len; pos++) {
      xxh64Update(buf + <usize>pos, 1);
    }
    if (xxh64Digest() != exp) return 0xDEAD030000000000 | <u64><u32>i;

    digest = rotl<u64>(digest ^ got, 7) * 0x9E3779B185EBCA87;
  }

  // 2. XXH3-64 official vectors (all length regimes: 0, 1..3, 4..8, 9..16, 17..128, 129..240, >240)
  for (let i: i32 = 0; i < XXH3_VEC_COUNT; i++) {
    const len: i32 = load<i32>(XXH3_VECS_LEN + <usize>(i << 2));
    const seed: u64 = load<u64>(XXH3_VECS_SEED + <usize>(i << 3));
    const exp: u64 = load<u64>(XXH3_VECS_EXP + <usize>(i << 3));

    const got: u64 = seed == 0 ? xxh3_64(buf, len) : xxh3_64_withSeed(buf, len, seed);
    if (got != exp) return 0xDEAD040000000000 | <u64><u32>i;
    if (xxh3_64_withSeed(buf, len, seed) != exp) return 0xDEAD050000000000 | <u64><u32>i;

    digest = rotl<u64>(digest ^ got, 11) + 0xC2B2AE3D27D4EB4F;
  }

  // 3. XXH3-64 custom secret vectors (secret = buf + 7, secretSize = 136 + 11 = 147)
  const customSecret: usize = buf + 7;
  const customSecretSize: i32 = XXH3_SECRET_SIZE_MIN + 11;

  for (let i: i32 = 0; i < SEC_VEC_COUNT; i++) {
    const len: i32 = load<i32>(SEC_VECS_LEN + <usize>(i << 2));
    const exp: u64 = load<u64>(SEC_VECS_EXP + <usize>(i << 3));
    const got: u64 = xxh3_64_withSecret(buf, len, customSecret, customSecretSize);
    if (got != exp) return 0xDEAD060000000000 | <u64><u32>i;
    digest ^= rotl<u64>(got, (i * 5) & 63);
  }

  return digest;
}

function testAvalancheForAlgorithm(buf: usize, useXxh3: bool): u64 {
  for (let b: i32 = 0; b < 64; b++) {
    store<u32>(AVALANCHE_OUT_COUNTS + <usize>(b << 2), 0);
  }

  // Test across small keys (8, 16, 64), midsize key (160), and striped keys (256, 512).
  let totalFlips: u32 = 0;
  let totalHamming: u64 = 0;
  let minHamming: u32 = 64;
  let maxHamming: u32 = 0;
  let accXor: u64 = 0;

  for (let k: i32 = 0; k < AVALANCHE_KEY_COUNT; k++) {
    const len: i32 = load<i32>(AVALANCHE_KEY_LENS + <usize>(k << 2));
    const seed: u64 = 0x517CC1B727220A95 ^ (<u64>k * 0x9E3779B185EBCA87);
    const baseHash: u64 = useXxh3
      ? xxh3_64_withSeed(buf, len, seed)
      : xxh64(buf, len, seed);

    for (let byteIdx: i32 = 0; byteIdx < len; byteIdx++) {
      const addr: usize = buf + <usize>byteIdx;
      const origByte: u8 = load<u8>(addr);

      for (let bitIdx: i32 = 0; bitIdx < 8; bitIdx++) {
        const mask: u8 = <u8>((<i32>1) << bitIdx);
        store<u8>(addr, origByte ^ mask);

        const flippedHash: u64 = useXxh3
          ? xxh3_64_withSeed(buf, len, seed)
          : xxh64(buf, len, seed);
        const delta: u64 = baseHash ^ flippedHash;
        const hw: u32 = <u32>popcnt<u64>(delta);

        if (hw < minHamming) minHamming = hw;
        if (hw > maxHamming) maxHamming = hw;
        totalHamming += <u64>hw;
        totalFlips += 1;
        accXor ^= rotl<u64>(delta, (byteIdx + bitIdx) & 63);

        // Update per-output-bit flip counts for SAC distribution verification.
        let d: u64 = delta;
        for (let outBit: i32 = 0; outBit < 64; outBit++) {
          if ((d & 1) != 0) {
            const cAddr: usize = AVALANCHE_OUT_COUNTS + <usize>(outBit << 2);
            store<u32>(cAddr, load<u32>(cAddr) + 1);
          }
          d >>>= 1;
        }
      }

      store<u8>(addr, origByte);
    }
  }

  // Enforce SMHasher Strict Avalanche Criterion (SAC) bounds across all 8,128 bit flips:
  // average Hamming distance near 32 bits, no extreme outliers, and every output bit within [40%, 60%].
  if (minHamming < 10 || maxHamming > 54) {
    return useXxh3 ? 0xDEAD070100000000 : 0xDEAD070200000000;
  }
  const avgScaled: u64 = (totalHamming * 100) / <u64>totalFlips;
  if (avgScaled < 3100 || avgScaled > 3300) {
    return useXxh3 ? 0xDEAD070300000000 : 0xDEAD070400000000;
  }

  const lowBound: u32 = (totalFlips * 40) / 100;
  const highBound: u32 = (totalFlips * 60) / 100;
  let bitDistHash: u64 = 0x27D4EB2F165667C5;
  for (let outBit: i32 = 0; outBit < 64; outBit++) {
    const cnt: u32 = load<u32>(AVALANCHE_OUT_COUNTS + <usize>(outBit << 2));
    if (cnt < lowBound || cnt > highBound) {
      return (useXxh3 ? 0xDEAD080000000000 : 0xDEAD090000000000) | <u64><u32>outBit;
    }
    bitDistHash = rotl<u64>(bitDistHash ^ <u64>cnt, 9) * 0x9E3779B185EBCA87;
  }

  return accXor ^ bitDistHash ^ ((<u64>minHamming << 16) | <u64>maxHamming) ^ (totalHamming << 24);
}

/** Runs SMHasher avalanche suite on both xxHash64 and XXH3-64. */
export function runSmhasherAvalanche(buf: usize): u64 {
  const h64: u64 = testAvalancheForAlgorithm(buf, false);
  if ((h64 >>> 48) == 0xDEAD) return h64;

  const h3: u64 = testAvalancheForAlgorithm(buf, true);
  if ((h3 >>> 48) == 0xDEAD) return h3;

  return h64 ^ rotl<u64>(h3, 23);
}
