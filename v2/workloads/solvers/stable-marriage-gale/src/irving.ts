import { simdFillI32 } from "./gale_shapley";

// Irving's Stable Roommates (Phase 1 proposal-rejection + Phase 2 rotation elimination)
export const IR_MAX_N: i32 = 64;
const IR_STRIDE: i32 = 64;
const IR_MAT_BYTES: i32 = IR_MAX_N * IR_STRIDE * 4;
const IR_VEC_BYTES: i32 = IR_MAX_N * 4;

export const IR_PREF: usize = memory.data(IR_MAT_BYTES);   // IR_PREF[i, pos] (0 <= pos < n - 1)
export const IR_RANK: usize = memory.data(IR_MAT_BYTES);   // IR_RANK[i, j] = pos (or -1 for self)
export const IR_ACTIVE: usize = memory.data(IR_MAT_BYTES); // 1 if j still in i's reduced list

export const IR_FIRST: usize = memory.data(IR_VEC_BYTES);  // leftmost active pos in i's list
export const IR_LAST: usize = memory.data(IR_VEC_BYTES);   // rightmost active pos in i's list
export const IR_COUNT: usize = memory.data(IR_VEC_BYTES);  // active entries count in i's list
export const IR_HOLDER: usize = memory.data(IR_VEC_BYTES); // current proposer held by i
export const IR_PARTNER: usize = memory.data(IR_VEC_BYTES);
export const IR_P_CHAIN: usize = memory.data(IR_VEC_BYTES);
export const IR_Q_CHAIN: usize = memory.data(IR_VEC_BYTES);
export const IR_VISITED: usize = memory.data(IR_VEC_BYTES);

@inline
export function irIdx(row: i32, col: i32): usize {
  return (<usize>(row * IR_STRIDE + col)) << 2;
}

export class IrvingResult {
  solvable: bool = false;
  stable: bool = false;
  rotationsEliminated: i32 = 0;
  phase1Proposals: i32 = 0;
  totalRank: i32 = 0;
}

@inline
function isActive(i: i32, pos: i32): bool {
  return load<i32>(IR_ACTIVE + irIdx(i, pos)) != 0;
}

function advanceFirst(i: i32, n: i32): i32 {
  let f = load<i32>(IR_FIRST + (<usize>i << 2));
  while (f < n - 1 && !isActive(i, f)) f++;
  store<i32>(IR_FIRST + (<usize>i << 2), f);
  return f;
}

function retreatLast(i: i32): i32 {
  let l = load<i32>(IR_LAST + (<usize>i << 2));
  while (l >= 0 && !isActive(i, l)) l--;
  store<i32>(IR_LAST + (<usize>i << 2), l);
  return l;
}

function deletePair(a: i32, b: i32): bool {
  const posB = load<i32>(IR_RANK + irIdx(a, b));
  if (posB >= 0 && isActive(a, posB)) {
    store<i32>(IR_ACTIVE + irIdx(a, posB), 0);
    const ca = load<i32>(IR_COUNT + (<usize>a << 2)) - 1;
    store<i32>(IR_COUNT + (<usize>a << 2), ca);
    if (ca <= 0) return false;
  }
  const posA = load<i32>(IR_RANK + irIdx(b, a));
  if (posA >= 0 && isActive(b, posA)) {
    store<i32>(IR_ACTIVE + irIdx(b, posA), 0);
    const cb = load<i32>(IR_COUNT + (<usize>b << 2)) - 1;
    store<i32>(IR_COUNT + (<usize>b << 2), cb);
    if (cb <= 0) return false;
  }
  return true;
}

function getFirstPerson(i: i32, n: i32): i32 {
  const f = advanceFirst(i, n);
  return load<i32>(IR_PREF + irIdx(i, f));
}

function getSecondPerson(i: i32, n: i32): i32 {
  let p = advanceFirst(i, n) + 1;
  while (p < n - 1 && !isActive(i, p)) p++;
  return load<i32>(IR_PREF + irIdx(i, p));
}

function getLastPerson(i: i32): i32 {
  const l = retreatLast(i);
  return load<i32>(IR_PREF + irIdx(i, l));
}

export function solveIrvingRoommates(n: i32): IrvingResult {
  const res = new IrvingResult();

  // Build inverse rank table and initialize active lists
  for (let i: i32 = 0; i < n; i++) {
    store<i32>(IR_RANK + irIdx(i, i), -1);
    for (let pos: i32 = 0; pos < n - 1; pos++) {
      const j = load<i32>(IR_PREF + irIdx(i, pos));
      store<i32>(IR_RANK + irIdx(i, j), pos);
      store<i32>(IR_ACTIVE + irIdx(i, pos), 1);
    }
    store<i32>(IR_FIRST + (<usize>i << 2), 0);
    store<i32>(IR_LAST + (<usize>i << 2), n - 2);
    store<i32>(IR_COUNT + (<usize>i << 2), n - 1);
  }
  simdFillI32(IR_HOLDER, -1, n);

  // Phase 1: Proposal-rejection
  for (let i: i32 = 0; i < n; i++) {
    let cur = i;
    while (cur >= 0) {
      if (load<i32>(IR_COUNT + (<usize>cur << 2)) <= 0) return res;
      const fPos = advanceFirst(cur, n);
      if (fPos >= n - 1) return res;
      const target = load<i32>(IR_PREF + irIdx(cur, fPos));
      res.phase1Proposals++;

      const prev = load<i32>(IR_HOLDER + (<usize>target << 2));
      if (prev < 0) {
        store<i32>(IR_HOLDER + (<usize>target << 2), cur);
        cur = -1;
      } else {
        const rCur = load<i32>(IR_RANK + irIdx(target, cur));
        const rPrev = load<i32>(IR_RANK + irIdx(target, prev));
        if (rCur < rPrev) {
          store<i32>(IR_HOLDER + (<usize>target << 2), cur);
          if (!deletePair(target, prev)) return res;
          cur = prev;
        } else {
          if (!deletePair(target, cur)) return res;
        }
      }
    }
  }

  // Phase 1 trimming: for each y holding x, delete all entries strictly worse than x in y's list
  for (let y: i32 = 0; y < n; y++) {
    const x = load<i32>(IR_HOLDER + (<usize>y << 2));
    if (x < 0) return res;
    const xPos = load<i32>(IR_RANK + irIdx(y, x));
    for (let pos: i32 = xPos + 1; pos < n - 1; pos++) {
      if (isActive(y, pos)) {
        const z = load<i32>(IR_PREF + irIdx(y, pos));
        if (!deletePair(y, z)) return res;
      }
    }
  }

  // Phase 2: All-or-nothing rotation elimination
  while (true) {
    let start: i32 = -1;
    for (let i: i32 = 0; i < n; i++) {
      const c = load<i32>(IR_COUNT + (<usize>i << 2));
      if (c <= 0) return res;
      if (c >= 2) {
        start = i;
        break;
      }
    }
    if (start < 0) break;

    simdFillI32(IR_VISITED, -1, n);
    let len: i32 = 0;
    let p = start;
    let cycleStart: i32 = -1;

    while (true) {
      const vis = load<i32>(IR_VISITED + (<usize>p << 2));
      if (vis >= 0) {
        cycleStart = vis;
        break;
      }
      store<i32>(IR_VISITED + (<usize>p << 2), len);
      const q = getSecondPerson(p, n);
      store<i32>(IR_P_CHAIN + (<usize>len << 2), p);
      store<i32>(IR_Q_CHAIN + (<usize>len << 2), q);
      len++;
      p = getLastPerson(q);
    }

    res.rotationsEliminated++;
    // Eliminate rotation (p_k, q_k) for k in cycleStart .. len - 1:
    // q_k rejects everything strictly worse than p_k (including p_{k+1})
    for (let k: i32 = cycleStart; k < len; k++) {
      const pk = load<i32>(IR_P_CHAIN + (<usize>k << 2));
      const qk = load<i32>(IR_Q_CHAIN + (<usize>k << 2));
      const pkPos = load<i32>(IR_RANK + irIdx(qk, pk));
      for (let pos: i32 = pkPos + 1; pos < n - 1; pos++) {
        if (isActive(qk, pos)) {
          const z = load<i32>(IR_PREF + irIdx(qk, pos));
          if (!deletePair(qk, z)) return res;
        }
      }
    }
  }

  // Extract matching and verify zero blocking pairs
  let rankSum: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    if (load<i32>(IR_COUNT + (<usize>i << 2)) != 1) return res;
    const partner = getFirstPerson(i, n);
    store<i32>(IR_PARTNER + (<usize>i << 2), partner);
  }

  let stable = true;
  for (let i: i32 = 0; i < n; i++) {
    const pi = load<i32>(IR_PARTNER + (<usize>i << 2));
    if (pi < 0 || pi >= n || pi == i || load<i32>(IR_PARTNER + (<usize>pi << 2)) != i) {
      stable = false;
      break;
    }
    const ri = load<i32>(IR_RANK + irIdx(i, pi));
    rankSum += ri;
    for (let pos: i32 = 0; pos < ri; pos++) {
      const j = load<i32>(IR_PREF + irIdx(i, pos));
      const pj = load<i32>(IR_PARTNER + (<usize>j << 2));
      if (load<i32>(IR_RANK + irIdx(j, i)) < load<i32>(IR_RANK + irIdx(j, pj))) {
        stable = false;
        break;
      }
    }
    if (!stable) break;
  }

  res.solvable = true;
  res.stable = stable;
  res.totalRank = rankSum;
  return res;
}
