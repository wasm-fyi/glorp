import { EDGES_U, gNU, gNV, MAX_U, MAX_V, OFF_U, simdFillI32 } from "./graph";

const INF_DIST: i32 = 0x3FFFFFFF;

export const PAIR_U: usize = memory.data(MAX_U * 4);
export const PAIR_V: usize = memory.data(MAX_V * 4);
const DIST_U: usize = memory.data(MAX_U * 4);
const QUEUE: usize = memory.data(MAX_U * 4);
const ITER_U: usize = memory.data(MAX_U * 4);

function hkBfs(nU: i32): bool {
  simdFillI32(DIST_U, nU, INF_DIST);

  let head: i32 = 0;
  let tail: i32 = 0;
  for (let u: i32 = 0; u < nU; u++) {
    if (load<i32>(PAIR_U + (<usize>u << 2)) == -1) {
      store<i32>(DIST_U + (<usize>u << 2), 0);
      store<i32>(QUEUE + (<usize>tail << 2), u);
      tail++;
    }
  }

  let foundAug: bool = false;
  let minAugDist: i32 = INF_DIST;

  while (head < tail) {
    const u = load<i32>(QUEUE + (<usize>head << 2));
    head++;
    const du = load<i32>(DIST_U + (<usize>u << 2));
    if (du >= minAugDist) continue;

    const start = load<i32>(OFF_U + (<usize>u << 2));
    const end = load<i32>(OFF_U + (<usize>(u + 1) << 2));
    for (let e: i32 = start; e < end; e++) {
      const v = load<i32>(EDGES_U + (<usize>e << 2));
      const pu = load<i32>(PAIR_V + (<usize>v << 2));
      if (pu == -1) {
        if (du + 1 < minAugDist) minAugDist = du + 1;
        foundAug = true;
      } else if (load<i32>(DIST_U + (<usize>pu << 2)) == INF_DIST) {
        store<i32>(DIST_U + (<usize>pu << 2), du + 1);
        store<i32>(QUEUE + (<usize>tail << 2), pu);
        tail++;
      }
    }
  }

  return foundAug;
}

function hkDfs(u: i32): bool {
  const du = load<i32>(DIST_U + (<usize>u << 2));
  const end = load<i32>(OFF_U + (<usize>(u + 1) << 2));

  while (true) {
    const e = load<i32>(ITER_U + (<usize>u << 2));
    if (e >= end) break;
    store<i32>(ITER_U + (<usize>u << 2), e + 1);

    const v = load<i32>(EDGES_U + (<usize>e << 2));
    const pu = load<i32>(PAIR_V + (<usize>v << 2));
    if (pu == -1 || (load<i32>(DIST_U + (<usize>pu << 2)) == du + 1 && hkDfs(pu))) {
      store<i32>(PAIR_V + (<usize>v << 2), u);
      store<i32>(PAIR_U + (<usize>u << 2), v);
      return true;
    }
  }

  store<i32>(DIST_U + (<usize>u << 2), INF_DIST);
  return false;
}

export function simdCountMatched(ptr: usize, count: i32): i32 {
  const negOne = i32x4.splat(-1);
  const ones = i32x4.splat(1);
  const zeros = i32x4.splat(0);
  let acc = i32x4.splat(0);

  let i: i32 = 0;
  for (; i + 4 <= count; i += 4) {
    const v = v128.load(ptr + (<usize>i << 2));
    const isFree = i32x4.eq(v, negOne);
    acc = i32x4.add(acc, v128.bitselect(zeros, ones, isFree));
  }
  let total =
    i32x4.extract_lane(acc, 0) +
    i32x4.extract_lane(acc, 1) +
    i32x4.extract_lane(acc, 2) +
    i32x4.extract_lane(acc, 3);
  for (; i < count; i++) {
    if (load<i32>(ptr + (<usize>i << 2)) != -1) total++;
  }
  return total;
}

export function solveHopcroftKarp(): i32 {
  const nU = gNU;
  const nV = gNV;
  simdFillI32(PAIR_U, nU, -1);
  simdFillI32(PAIR_V, nV, -1);

  let matching: i32 = 0;
  while (hkBfs(nU)) {
    memory.copy(ITER_U, OFF_U, <usize>nU << 2);
    for (let u: i32 = 0; u < nU; u++) {
      if (load<i32>(PAIR_U + (<usize>u << 2)) == -1) {
        if (hkDfs(u)) matching++;
      }
    }
  }

  const cU = simdCountMatched(PAIR_U, nU);
  const cV = simdCountMatched(PAIR_V, nV);
  if (cU != matching || cV != matching) return -1;
  return matching;
}
