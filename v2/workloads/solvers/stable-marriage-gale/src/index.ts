import "./abort";
import {
  MAN_PARTNER,
  MEN_PREF,
  MEN_RANK,
  WOMAN_PARTNER,
  WOMEN_PREF,
  WOMEN_RANK,
  buildRankTables,
  gsIdx,
  solveGaleShapley,
} from "./gale_shapley";
import { IR_PARTNER, IR_PREF, irIdx, solveIrvingRoommates } from "./irving";

@inline
function mix64(h: u64, v: u64): u64 {
  let x = h ^ v;
  x *= 1099511628211;
  return x;
}

function nextRand(state: u64): u64 {
  let z = state + 0x9e3779b97f4a7c15;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

// SIMD-assisted checksum over an i32 array of length n
function simdHashI32Vec(h: u64, ptr: usize, n: i32): u64 {
  let acc = i32x4.splat(0);
  const mult = i32x4.splat(0x45d9f3b);
  const n4 = n & ~3;
  for (let i: i32 = 0; i < n4; i += 4) {
    const v = v128.load(ptr + (<usize>i << 2));
    acc = i32x4.add(i32x4.mul(acc, mult), v);
  }
  let res = h;
  res = mix64(res, <u64><u32>i32x4.extract_lane(acc, 0));
  res = mix64(res, <u64><u32>i32x4.extract_lane(acc, 1));
  res = mix64(res, <u64><u32>i32x4.extract_lane(acc, 2));
  res = mix64(res, <u64><u32>i32x4.extract_lane(acc, 3));
  for (let i: i32 = n4; i < n; i++) {
    res = mix64(res, <u64><u32>load<i32>(ptr + (<usize>i << 2)));
  }
  return res;
}

function genBipartitePrefs(n: i32, seed: u64): void {
  let rng = seed;
  for (let side: i32 = 0; side < 2; side++) {
    const base = side == 0 ? MEN_PREF : WOMEN_PREF;
    for (let i: i32 = 0; i < n; i++) {
      for (let j: i32 = 0; j < n; j++) {
        store<i32>(base + gsIdx(i, j), j);
      }
      for (let j: i32 = n - 1; j > 0; j--) {
        rng = nextRand(rng);
        const k = <i32>(rng % <u64>(j + 1));
        const a = load<i32>(base + gsIdx(i, j));
        const b = load<i32>(base + gsIdx(i, k));
        store<i32>(base + gsIdx(i, j), b);
        store<i32>(base + gsIdx(i, k), a);
      }
    }
  }
  buildRankTables(n);
}

function genRoommatePrefs(n: i32, seed: u64): void {
  let rng = seed;
  for (let i: i32 = 0; i < n; i++) {
    let pos: i32 = 0;
    for (let j: i32 = 0; j < n; j++) {
      if (j == i) continue;
      store<i32>(IR_PREF + irIdx(i, pos), j);
      pos++;
    }
    for (let j: i32 = n - 2; j > 0; j--) {
      rng = nextRand(rng);
      const k = <i32>(rng % <u64>(j + 1));
      const a = load<i32>(IR_PREF + irIdx(i, j));
      const b = load<i32>(IR_PREF + irIdx(i, k));
      store<i32>(IR_PREF + irIdx(i, j), b);
      store<i32>(IR_PREF + irIdx(i, k), a);
    }
  }
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  // 1. Self-check: Classic 4-person UNSOLVABLE roommate instance
  // 0: 1,2,3 | 1: 2,0,3 | 2: 0,1,3 | 3: 0,1,2 -> odd cycle, no stable matching
  {
    const unsolv: i32[] = [
      1, 2, 3,
      2, 0, 3,
      0, 1, 3,
      0, 1, 2,
    ];
    for (let i: i32 = 0; i < 4; i++) {
      for (let p: i32 = 0; p < 3; p++) {
        store<i32>(IR_PREF + irIdx(i, p), unsolv[i * 3 + p]);
      }
    }
    const r = solveIrvingRoommates(4);
    if (r.solvable) return 0xDEAD0001;
    h = mix64(h, <u64>r.phase1Proposals);
  }

  // 2. Self-check: Classic 6-person SOLVABLE roommate instance
  {
    const solv6: i32[] = [
      3, 5, 1, 4, 2,
      5, 2, 4, 0, 3,
      4, 3, 5, 1, 0,
      1, 5, 2, 0, 4,
      5, 2, 3, 1, 0,
      0, 4, 3, 2, 1,
    ];
    for (let i: i32 = 0; i < 6; i++) {
      for (let p: i32 = 0; p < 5; p++) {
        store<i32>(IR_PREF + irIdx(i, p), solv6[i * 5 + p]);
      }
    }
    const r = solveIrvingRoommates(6);
    if (!r.solvable || !r.stable) return 0xDEAD0002;
    h = mix64(h, <u64>r.totalRank);
    h = simdHashI32Vec(h, IR_PARTNER, 6);
  }

  // 3. Bipartite Gale-Shapley across N = 24, 48, 64 (both men-optimal & women-optimal)
  const gsSizes: i32[] = [24, 48, 64];
  for (let s: i32 = 0; s < gsSizes.length; s++) {
    const n = gsSizes[s];
    genBipartitePrefs(n, 0x47535F4249504152 + <u64>s * 0x10001);

    const menOpt = solveGaleShapley(n, MEN_PREF, MEN_RANK, WOMEN_RANK, MAN_PARTNER, WOMAN_PARTNER);
    if (!menOpt.stable) return 0xDEAD0010 + <u64>s;
    h = mix64(h, <u64>menOpt.proposals);
    h = mix64(h, <u64>menOpt.totalProposerRank);
    h = simdHashI32Vec(h, MAN_PARTNER, n);

    const womenOpt = solveGaleShapley(n, WOMEN_PREF, WOMEN_RANK, MEN_RANK, WOMAN_PARTNER, MAN_PARTNER);
    if (!womenOpt.stable) return 0xDEAD0020 + <u64>s;
    // Lattice property: men-optimal must give men <= total rank compared to women-optimal
    if (menOpt.totalProposerRank > womenOpt.totalReceiverRank) return 0xDEAD0030 + <u64>s;
    h = mix64(h, <u64>womenOpt.proposals);
    h = mix64(h, <u64>womenOpt.totalProposerRank);
    h = simdHashI32Vec(h, WOMAN_PARTNER, n);
  }

  // 4. Non-bipartite Irving Stable Roommates sweep (8 deterministic instances of sizes 16..48)
  const irSizes: i32[] = [16, 20, 24, 28, 32, 36, 40, 48];
  for (let s: i32 = 0; s < irSizes.length; s++) {
    const n = irSizes[s];
    genRoommatePrefs(n, 0x495256494E475F31 + <u64>s * 0x9E3779B97F4A7C15);
    const r = solveIrvingRoommates(n);
    if (r.solvable && !r.stable) return 0xDEAD0040 + <u64>s;
    h = mix64(h, r.solvable ? 1 : 0);
    h = mix64(h, <u64>r.phase1Proposals);
    h = mix64(h, <u64>r.rotationsEliminated);
    if (r.solvable) {
      h = mix64(h, <u64>r.totalRank);
      h = simdHashI32Vec(h, IR_PARTNER, n);
    }
  }

  return h;
}
