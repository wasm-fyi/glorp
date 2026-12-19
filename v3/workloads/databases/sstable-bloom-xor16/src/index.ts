import "./abort";
import {
  FINGERPRINTS_PTR,
  KEYS_PTR,
  buildXor16,
  gArrayLen,
  gSeed,
  simdHashKeyPair,
  xor16ContainsBatch4,
} from "./xor16";

function mix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

/**
 * Pure, idempotent SSTable Xor16 filter construction & lookup benchmark.
 * Builds 4 static Xor16 filters over 2,048 SSTable keys each, verifies
 * 100% true-positive recall (0 false negatives), and measures empirical FP rate
 * over 16,384 non-member probe keys using relaxed-SIMD 4-way batch probing.
 */
export function benchmark(): u64 {
  let checksum: u64 = 0xCBF29CE484222325;
  let totalAttempts: u32 = 0;
  let totalFalsePositives: u32 = 0;
  let totalTruePositives: u32 = 0;

  const NUM_KEYS: i32 = 2048;

  for (let sstId: u32 = 0; sstId < 4; sstId++) {
    // Generate deterministic SSTable keys using relaxed-SIMD key mixer
    for (let i: i32 = 0; i < NUM_KEYS; i++) {
      const k = simdHashKeyPair(<u64>sstId + 1, <u64>i * 0x9E3779B97F4A7C15);
      store<u64>(KEYS_PTR + <usize>(i << 3), k);
    }

    const attempts = buildXor16(NUM_KEYS, 0x20261218_00000001 + <u64>sstId * 1337);
    totalAttempts += attempts;

    // Verify zero false negatives across all inserted keys (4 at a time via relaxed-SIMD)
    for (let i: i32 = 0; i < NUM_KEYS; i += 4) {
      const m = xor16ContainsBatch4(
        load<u64>(KEYS_PTR + <usize>(i << 3)),
        load<u64>(KEYS_PTR + <usize>((i + 1) << 3)),
        load<u64>(KEYS_PTR + <usize>((i + 2) << 3)),
        load<u64>(KEYS_PTR + <usize>((i + 3) << 3))
      );
      if (m != 0xF) unreachable();
      totalTruePositives += 4;
    }

    // Probe 4,096 non-member keys per SSTable (16,384 total non-members)
    for (let p: i32 = 0; p < 4096; p += 4) {
      const q0 = simdHashKeyPair(<u64>sstId + 100, <u64>(p + 0) ^ 0xCAFEBABE);
      const q1 = simdHashKeyPair(<u64>sstId + 100, <u64>(p + 1) ^ 0xCAFEBABE);
      const q2 = simdHashKeyPair(<u64>sstId + 100, <u64>(p + 2) ^ 0xCAFEBABE);
      const q3 = simdHashKeyPair(<u64>sstId + 100, <u64>(p + 3) ^ 0xCAFEBABE);
      const m = xor16ContainsBatch4(q0, q1, q2, q3);
      totalFalsePositives += <u32>popcnt<i32>(m);
    }

    // Fold constructed fingerprint array into checksum
    for (let j: u32 = 0; j < gArrayLen; j += 4) {
      const w = load<u64>(FINGERPRINTS_PTR + <usize>(j << 1));
      checksum = mix64(checksum, w);
    }
    checksum = mix64(checksum, gSeed ^ <u64>gArrayLen);
  }

  checksum = mix64(checksum, (<u64>totalTruePositives << 32) | <u64>totalFalsePositives);
  checksum = mix64(checksum, <u64>totalAttempts);
  return checksum;
}
