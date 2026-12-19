// Stage 5: Heavy-Light Decomposition (HLD) + Lazy-Propagation Segment Tree
// Supports path range-add, subtree range-add, path sum, and path max queries on a 2048-node tree,
// cross-checked against an independent naive parent-walk oracle.

import {
  allocI32,
  allocI64,
  arenaMark,
  arenaRestore,
  fillI32,
  fillI64,
  getI32,
  getI64,
  mixI32,
  mixI64,
  mixU64,
  rngRange,
  rngSeed,
  setI32,
  setI64,
} from "./arena";

const NEG_INF: i64 = -4611686018427387904;

let segN: i32 = 0;
let segSum: usize = 0;
let segMax: usize = 0;
let segLazy: usize = 0;

function segBuild(node: i32, l: i32, r: i32, baseVal: usize, invPos: usize): void {
  setI64(segLazy, node, 0);
  if (l == r) {
    const v = getI64(baseVal, getI32(invPos, l));
    setI64(segSum, node, v);
    setI64(segMax, node, v);
    return;
  }
  const mid = (l + r) >> 1;
  const lc = node << 1;
  const rc = lc | 1;
  segBuild(lc, l, mid, baseVal, invPos);
  segBuild(rc, mid + 1, r, baseVal, invPos);
  setI64(segSum, node, getI64(segSum, lc) + getI64(segSum, rc));
  const ml = getI64(segMax, lc);
  const mr = getI64(segMax, rc);
  setI64(segMax, node, ml > mr ? ml : mr);
}

@inline
function segPush(node: i32, l: i32, r: i32): void {
  const lz = getI64(segLazy, node);
  if (lz == 0) return;
  const mid = (l + r) >> 1;
  const lc = node << 1;
  const rc = lc | 1;
  setI64(segSum, lc, getI64(segSum, lc) + lz * <i64>(mid - l + 1));
  setI64(segMax, lc, getI64(segMax, lc) + lz);
  setI64(segLazy, lc, getI64(segLazy, lc) + lz);

  setI64(segSum, rc, getI64(segSum, rc) + lz * <i64>(r - mid));
  setI64(segMax, rc, getI64(segMax, rc) + lz);
  setI64(segLazy, rc, getI64(segLazy, rc) + lz);

  setI64(segLazy, node, 0);
}

function segRangeAdd(node: i32, l: i32, r: i32, ql: i32, qr: i32, delta: i64): void {
  if (ql <= l && r <= qr) {
    setI64(segSum, node, getI64(segSum, node) + delta * <i64>(r - l + 1));
    setI64(segMax, node, getI64(segMax, node) + delta);
    setI64(segLazy, node, getI64(segLazy, node) + delta);
    return;
  }
  segPush(node, l, r);
  const mid = (l + r) >> 1;
  const lc = node << 1;
  const rc = lc | 1;
  if (ql <= mid) segRangeAdd(lc, l, mid, ql, qr, delta);
  if (qr > mid) segRangeAdd(rc, mid + 1, r, ql, qr, delta);
  setI64(segSum, node, getI64(segSum, lc) + getI64(segSum, rc));
  const ml = getI64(segMax, lc);
  const mr = getI64(segMax, rc);
  setI64(segMax, node, ml > mr ? ml : mr);
}

function segQuerySum(node: i32, l: i32, r: i32, ql: i32, qr: i32): i64 {
  if (ql <= l && r <= qr) return getI64(segSum, node);
  segPush(node, l, r);
  const mid = (l + r) >> 1;
  let res: i64 = 0;
  if (ql <= mid) res += segQuerySum(node << 1, l, mid, ql, qr);
  if (qr > mid) res += segQuerySum((node << 1) | 1, mid + 1, r, ql, qr);
  return res;
}

function segQueryMax(node: i32, l: i32, r: i32, ql: i32, qr: i32): i64 {
  if (ql <= l && r <= qr) return getI64(segMax, node);
  segPush(node, l, r);
  const mid = (l + r) >> 1;
  let res: i64 = NEG_INF;
  if (ql <= mid) {
    const v = segQueryMax(node << 1, l, mid, ql, qr);
    if (v > res) res = v;
  }
  if (qr > mid) {
    const v = segQueryMax((node << 1) | 1, mid + 1, r, ql, qr);
    if (v > res) res = v;
  }
  return res;
}

// HLD arrays
let hParent: usize = 0;
let hDepth: usize = 0;
let hSize: usize = 0;
let hHeavy: usize = 0;
let hHead: usize = 0;
let hPos: usize = 0;
let hInvPos: usize = 0;

function hldPathAdd(u: i32, v: i32, delta: i64): void {
  while (getI32(hHead, u) != getI32(hHead, v)) {
    if (getI32(hDepth, getI32(hHead, u)) < getI32(hDepth, getI32(hHead, v))) {
      const tmp = u;
      u = v;
      v = tmp;
    }
    const hu = getI32(hHead, u);
    segRangeAdd(1, 0, segN - 1, getI32(hPos, hu), getI32(hPos, u), delta);
    u = getI32(hParent, hu);
  }
  if (getI32(hDepth, u) > getI32(hDepth, v)) {
    const tmp = u;
    u = v;
    v = tmp;
  }
  segRangeAdd(1, 0, segN - 1, getI32(hPos, u), getI32(hPos, v), delta);
}

function hldPathSum(u: i32, v: i32): i64 {
  let ans: i64 = 0;
  while (getI32(hHead, u) != getI32(hHead, v)) {
    if (getI32(hDepth, getI32(hHead, u)) < getI32(hDepth, getI32(hHead, v))) {
      const tmp = u;
      u = v;
      v = tmp;
    }
    const hu = getI32(hHead, u);
    ans += segQuerySum(1, 0, segN - 1, getI32(hPos, hu), getI32(hPos, u));
    u = getI32(hParent, hu);
  }
  if (getI32(hDepth, u) > getI32(hDepth, v)) {
    const tmp = u;
    u = v;
    v = tmp;
  }
  ans += segQuerySum(1, 0, segN - 1, getI32(hPos, u), getI32(hPos, v));
  return ans;
}

function hldPathMax(u: i32, v: i32): i64 {
  let ans: i64 = NEG_INF;
  while (getI32(hHead, u) != getI32(hHead, v)) {
    if (getI32(hDepth, getI32(hHead, u)) < getI32(hDepth, getI32(hHead, v))) {
      const tmp = u;
      u = v;
      v = tmp;
    }
    const hu = getI32(hHead, u);
    const val = segQueryMax(1, 0, segN - 1, getI32(hPos, hu), getI32(hPos, u));
    if (val > ans) ans = val;
    u = getI32(hParent, hu);
  }
  if (getI32(hDepth, u) > getI32(hDepth, v)) {
    const tmp = u;
    u = v;
    v = tmp;
  }
  const val = segQueryMax(1, 0, segN - 1, getI32(hPos, u), getI32(hPos, v));
  if (val > ans) ans = val;
  return ans;
}

export function runHLDStage(digest: u64): u64 {
  const mark = arenaMark();
  const n = 2048;
  segN = n;
  rngSeed(0x41D78EE009876543 ^ digest);

  // Build heterogeneous tree (deep spines + balanced subtrees + random branches)
  const childHead = allocI32(n);
  const childNext = allocI32(n);
  hParent = allocI32(n);
  hDepth = allocI32(n);
  hSize = allocI32(n);
  hHeavy = allocI32(n);
  hHead = allocI32(n);
  hPos = allocI32(n);
  hInvPos = allocI32(n);
  const initVal = allocI64(n);
  const refVal = allocI64(n); // Ground-truth array for oracle verification on sample ops

  fillI32(childHead, n, -1);
  fillI32(childNext, n, -1);
  fillI32(hHeavy, n, -1);
  setI32(hParent, 0, -1);
  setI32(hDepth, 0, 0);

  for (let i = 1; i < n; i++) {
    let p: i32;
    if (i < 160) {
      // Deep spine
      p = i - 1;
    } else if ((i & 7) == 0) {
      // Attach to deep spine / random ancestor
      p = rngRange(i);
    } else {
      // Prefer recent ancestors to create varied heavy chains
      const window = i < 64 ? i : 64;
      p = i - 1 - rngRange(window);
    }
    setI32(hParent, i, p);
    setI32(hDepth, i, getI32(hDepth, p) + 1);
    setI32(childNext, i, getI32(childHead, p));
    setI32(childHead, p, i);
  }

  for (let i = 0; i < n; i++) {
    const v: i64 = <i64>(rngRange(2000) - 1000);
    setI64(initVal, i, v);
    setI64(refVal, i, v);
  }

  // Iterative Pass 1: subtree sizes & heavy child (since parent[i] < i, reverse index order is post-order!)
  fillI32(hSize, n, 1);
  for (let i = n - 1; i >= 1; i--) {
    const p = getI32(hParent, i);
    const szI = getI32(hSize, i);
    setI32(hSize, p, getI32(hSize, p) + szI);
    const curHeavy = getI32(hHeavy, p);
    if (curHeavy == -1 || szI > getI32(hSize, curHeavy)) {
      setI32(hHeavy, p, i);
    }
  }

  // Iterative Pass 2: HLD chain decomposition using explicit stack
  const stackNode = allocI32(n);
  const stackHead = allocI32(n);
  let sp = 0;
  setI32(stackNode, sp, 0);
  setI32(stackHead, sp, 0);
  sp++;
  let timer = 0;

  while (sp > 0) {
    sp--;
    const u = getI32(stackNode, sp);
    const ch = getI32(stackHead, sp);
    setI32(hHead, u, ch);
    setI32(hPos, u, timer);
    setI32(hInvPos, timer, u);
    timer++;

    const hv = getI32(hHeavy, u);
    // Push light children first so heavy child is popped immediately next (contiguous chain positions!)
    let c = getI32(childHead, u);
    while (c != -1) {
      if (c != hv) {
        setI32(stackNode, sp, c);
        setI32(stackHead, sp, c);
        sp++;
      }
      c = getI32(childNext, c);
    }
    if (hv != -1) {
      setI32(stackNode, sp, hv);
      setI32(stackHead, sp, ch);
      sp++;
    }
  }

  if (timer != n) {
    arenaRestore(mark);
    return 0xDEAD5001;
  }

  // Build Lazy Segment Tree
  segSum = allocI64(4 * n);
  segMax = allocI64(4 * n);
  segLazy = allocI64(4 * n);
  segBuild(1, 0, n - 1, initVal, hInvPos);

  // Phase 5A: 64 updates + queries cross-checked directly against ground-truth naive parent-walk!
  for (let op = 0; op < 64; op++) {
    const u = rngRange(n);
    const v = rngRange(n);
    const delta: i64 = <i64>(rngRange(401) - 200);
    hldPathAdd(u, v, delta);

    // Apply same path update to refVal by walking parents
    let a = u;
    let b = v;
    while (a != b) {
      if (getI32(hDepth, a) > getI32(hDepth, b)) {
        setI64(refVal, a, getI64(refVal, a) + delta);
        a = getI32(hParent, a);
      } else {
        setI64(refVal, b, getI64(refVal, b) + delta);
        b = getI32(hParent, b);
      }
    }
    setI64(refVal, a, getI64(refVal, a) + delta);

    // Cross-check random query pair
    const qu = rngRange(n);
    const qv = rngRange(n);
    const gotSum = hldPathSum(qu, qv);
    const gotMax = hldPathMax(qu, qv);

    let expSum: i64 = 0;
    let expMax: i64 = NEG_INF;
    a = qu;
    b = qv;
    while (a != b) {
      if (getI32(hDepth, a) > getI32(hDepth, b)) {
        const val = getI64(refVal, a);
        expSum += val;
        if (val > expMax) expMax = val;
        a = getI32(hParent, a);
      } else {
        const val = getI64(refVal, b);
        expSum += val;
        if (val > expMax) expMax = val;
        b = getI32(hParent, b);
      }
    }
    const lcaVal = getI64(refVal, a);
    expSum += lcaVal;
    if (lcaVal > expMax) expMax = lcaVal;

    if (gotSum != expSum || gotMax != expMax) {
      arenaRestore(mark);
      return 0xDEAD5002;
    }
    digest = mixI64(digest, gotSum);
    digest = mixI64(digest, gotMax);
  }

  // Phase 5B: 2,400 mixed path-add, subtree-add, path-sum, and path-max operations
  for (let op = 0; op < 2400; op++) {
    const kind = op & 3;
    const u = rngRange(n);
    const v = rngRange(n);
    if (kind == 0) {
      const delta: i64 = <i64>(rngRange(501) - 250);
      hldPathAdd(u, v, delta);
    } else if (kind == 1) {
      const delta: i64 = <i64>(rngRange(201) - 100);
      const pu = getI32(hPos, u);
      const sz = getI32(hSize, u);
      segRangeAdd(1, 0, n - 1, pu, pu + sz - 1, delta);
    } else if (kind == 2) {
      digest = mixI64(digest, hldPathSum(u, v));
    } else {
      digest = mixI64(digest, hldPathMax(u, v));
    }
  }

  // Fold total tree sum & max at root
  digest = mixI64(digest, segQuerySum(1, 0, n - 1, 0, n - 1));
  digest = mixI64(digest, segQueryMax(1, 0, n - 1, 0, n - 1));
  digest = mixI32(digest, getI32(hSize, 0));

  arenaRestore(mark);
  return mixU64(digest, 0x51A6E005);
}
