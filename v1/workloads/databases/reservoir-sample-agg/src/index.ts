// Streaming uniform (Algorithm R) & weighted (A-Res) reservoir sampling TABLESAMPLE operator.
// Pure Wasm 1.0 MVP, zero host imports, 100% idempotent.

import { prngSeed } from "./prng";
import {
  UNIFORM_BUF_PTR,
  UNIFORM_STRIDE,
  WEIGHTED_BUF_PTR,
  WEIGHTED_STRIDE,
  uFilled,
  uniformFeed,
  uniformReset,
  wFilled,
  wReplacements,
  weightedFeed,
  weightedReset,
  weightedVerifyHeap
} from "./reservoir";

@inline
function fnv1aU64(h: u64, v: u64): u64 {
  let x = h ^ v;
  x *= 1099511628211;
  return x;
}

export function benchmark(): u64 {
  let hash: u64 = 14695981039346656037;

  for (let pass: i32 = 0; pass < 4; pass++) {
    const k: i32 = 16 << pass; // 16, 32, 64, 128
    const n: u32 = 2000 + <u32>pass * 3000;

    prngSeed(0x5A17000000000001 + <u64>pass * 0x9E3779B97F4A7C15);
    uniformReset(k);
    weightedReset(k);

    for (let i: u32 = 0; i < n; i++) {
      const group: u32 = i & 7;
      const val: i64 = <i64>((i * 37 + <u32>pass * 13) % 1009) - 250;
      const weight: f64 = <f64>(1 + group * group);
      uniformFeed(i, group, val);
      weightedFeed(i, group, val, weight);
    }

    if (uFilled != k || wFilled != k) {
      return 0xDEAD000100000000 | <u64>pass;
    }
    if (!weightedVerifyHeap()) {
      return 0xDEAD000200000000 | <u64>pass;
    }

    // Aggregate uniform sample: SUM, MIN, MAX
    let uSum: i64 = 0;
    let uMin: i64 = 0x7FFFFFFFFFFFFFFF;
    let uMax: i64 = -0x7FFFFFFFFFFFFFFF;
    for (let i: i32 = 0; i < k; i++) {
      const ptr = UNIFORM_BUF_PTR + <usize>i * UNIFORM_STRIDE;
      const rowId = load<u32>(ptr);
      const grp = load<u32>(ptr + 4);
      const val = load<i64>(ptr + 8);
      uSum += val;
      if (val < uMin) uMin = val;
      if (val > uMax) uMax = val;
      hash = fnv1aU64(hash, (<u64>rowId << 32) | <u64>grp);
    }
    hash = fnv1aU64(hash, <u64>uSum);
    hash = fnv1aU64(hash, <u64>(uMax - uMin));

    // Aggregate weighted A-Res sample and check heavy-group bias
    let wSum: i64 = 0;
    let heavyCount: u64 = 0;
    for (let i: i32 = 0; i < k; i++) {
      const ptr = WEIGHTED_BUF_PTR + <usize>i * WEIGHTED_STRIDE;
      const val = load<i64>(ptr + 8);
      const rowId = load<u32>(ptr + 16);
      const grp = load<u32>(ptr + 20);
      wSum += val;
      if (grp >= 5) heavyCount += 1;
      hash = fnv1aU64(hash, (<u64>rowId << 32) | <u64>grp);
    }
    hash = fnv1aU64(hash, <u64>wSum);
    hash = fnv1aU64(hash, heavyCount);
    hash = fnv1aU64(hash, wReplacements);
  }

  return hash;
}
