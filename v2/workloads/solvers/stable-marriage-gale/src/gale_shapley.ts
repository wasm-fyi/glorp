// Bipartite Gale-Shapley Stable Marriage solver + SIMD rank/stability verifier
export const GS_MAX_N: i32 = 64;
const GS_STRIDE: i32 = 64;
const GS_MAT_BYTES: i32 = GS_MAX_N * GS_STRIDE * 4;
const GS_VEC_BYTES: i32 = GS_MAX_N * 4;

export const MEN_PREF: usize = memory.data(GS_MAT_BYTES);
export const WOMEN_PREF: usize = memory.data(GS_MAT_BYTES);
export const MEN_RANK: usize = memory.data(GS_MAT_BYTES);
export const WOMEN_RANK: usize = memory.data(GS_MAT_BYTES);

export const MAN_PARTNER: usize = memory.data(GS_VEC_BYTES);
export const WOMAN_PARTNER: usize = memory.data(GS_VEC_BYTES);
export const NEXT_PROP: usize = memory.data(GS_VEC_BYTES);
export const FREE_STACK: usize = memory.data(GS_VEC_BYTES);

@inline
export function gsIdx(row: i32, col: i32): usize {
  return (<usize>(row * GS_STRIDE + col)) << 2;
}

export class GsResult {
  proposals: i32 = 0;
  totalProposerRank: i32 = 0;
  totalReceiverRank: i32 = 0;
  stable: bool = false;
}

export function simdFillI32(ptr: usize, val: i32, count: i32): void {
  const v = i32x4.splat(val);
  const c4 = (count + 3) & ~3;
  for (let i: i32 = 0; i < c4; i += 4) {
    v128.store(ptr + (<usize>i << 2), v);
  }
}

export function buildRankTables(n: i32): void {
  for (let i: i32 = 0; i < n; i++) {
    for (let r: i32 = 0; r < n; r++) {
      const w = load<i32>(MEN_PREF + gsIdx(i, r));
      store<i32>(MEN_RANK + gsIdx(i, w), r);
      const m = load<i32>(WOMEN_PREF + gsIdx(i, r));
      store<i32>(WOMEN_RANK + gsIdx(i, m), r);
    }
  }
}

// Run Gale-Shapley with `propPref`, `recvRank`, `propPartner`, `recvPartner`.
export function solveGaleShapley(
  n: i32,
  propPref: usize,
  propRank: usize,
  recvRank: usize,
  propPartner: usize,
  recvPartner: usize
): GsResult {
  const res = new GsResult();
  simdFillI32(propPartner, -1, n);
  simdFillI32(recvPartner, -1, n);
  simdFillI32(NEXT_PROP, 0, n);

  let top: i32 = n;
  for (let i: i32 = 0; i < n; i++) {
    store<i32>(FREE_STACK + (<usize>i << 2), n - 1 - i);
  }

  while (top > 0) {
    top--;
    const p = load<i32>(FREE_STACK + (<usize>top << 2));
    const pPos = load<i32>(NEXT_PROP + (<usize>p << 2));
    if (pPos >= n) break;
    store<i32>(NEXT_PROP + (<usize>p << 2), pPos + 1);

    const r = load<i32>(propPref + gsIdx(p, pPos));
    res.proposals++;

    const cur = load<i32>(recvPartner + (<usize>r << 2));
    if (cur < 0) {
      store<i32>(recvPartner + (<usize>r << 2), p);
      store<i32>(propPartner + (<usize>p << 2), r);
    } else {
      const rankNew = load<i32>(recvRank + gsIdx(r, p));
      const rankCur = load<i32>(recvRank + gsIdx(r, cur));
      if (rankNew < rankCur) {
        store<i32>(recvPartner + (<usize>r << 2), p);
        store<i32>(propPartner + (<usize>p << 2), r);
        store<i32>(propPartner + (<usize>cur << 2), -1);
        store<i32>(FREE_STACK + (<usize>top << 2), cur);
        top++;
      } else {
        store<i32>(FREE_STACK + (<usize>top << 2), p);
        top++;
      }
    }
  }

  // Verify bijection & zero blocking pairs
  let ok = true;
  let sumPropRank: i32 = 0;
  let sumRecvRank: i32 = 0;
  for (let p: i32 = 0; p < n; p++) {
    const r = load<i32>(propPartner + (<usize>p << 2));
    if (r < 0 || r >= n || load<i32>(recvPartner + (<usize>r << 2)) != p) {
      ok = false;
      break;
    }
    const pr = load<i32>(propRank + gsIdx(p, r));
    const rr = load<i32>(recvRank + gsIdx(r, p));
    sumPropRank += pr;
    sumRecvRank += rr;

    // Check every receiver `r2` strictly preferred by `p` over `r`
    for (let pos: i32 = 0; pos < pr; pos++) {
      const r2 = load<i32>(propPref + gsIdx(p, pos));
      const p2 = load<i32>(recvPartner + (<usize>r2 << 2));
      if (load<i32>(recvRank + gsIdx(r2, p)) < load<i32>(recvRank + gsIdx(r2, p2))) {
        ok = false;
        break;
      }
    }
    if (!ok) break;
  }

  res.stable = ok;
  res.totalProposerRank = sumPropRank;
  res.totalReceiverRank = sumRecvRank;
  return res;
}
