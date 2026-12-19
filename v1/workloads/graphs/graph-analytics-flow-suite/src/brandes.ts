// Stage 2: Brandes' Exact Betweenness Centrality (Unweighted BFS + Weighted Dijkstra).

import {
  allocF64,
  allocI32,
  arenaMark,
  arenaRestore,
  fillF64,
  fillI32,
  getF64,
  getI32,
  mixF64,
  mixI32,
  mixU64,
  rngRange,
  rngSeed,
  setF64,
  setI32,
} from "./arena";

// Binary min-heap for weighted Brandes Dijkstra (key = dist, val = vertex).
let heapV: usize = 0;
let heapD: usize = 0;
let heapSize: i32 = 0;

@inline
function heapPush(v: i32, d: i32): void {
  let i = heapSize++;
  while (i > 0) {
    const p = (i - 1) >> 1;
    const pd = getI32(heapD, p);
    if (pd <= d) break;
    setI32(heapV, i, getI32(heapV, p));
    setI32(heapD, i, pd);
    i = p;
  }
  setI32(heapV, i, v);
  setI32(heapD, i, d);
}

@inline
function heapPopVertex(): i32 {
  const topV = getI32(heapV, 0);
  const lastIdx = --heapSize;
  const lv = getI32(heapV, lastIdx);
  const ld = getI32(heapD, lastIdx);
  let i = 0;
  while (true) {
    let l = (i << 1) + 1;
    if (l >= lastIdx) break;
    let best = l;
    let bestD = getI32(heapD, l);
    const r = l + 1;
    if (r < lastIdx) {
      const rd = getI32(heapD, r);
      if (rd < bestD) {
        best = r;
        bestD = rd;
      }
    }
    if (ld <= bestD) break;
    setI32(heapV, i, getI32(heapV, best));
    setI32(heapD, i, bestD);
    i = best;
  }
  if (lastIdx > 0) {
    setI32(heapV, i, lv);
    setI32(heapD, i, ld);
  }
  return topV;
}

export function runBrandesStage(digest: u64): u64 {
  const mark = arenaMark();
  const n = 192;
  const communities = 8;
  const commSize = n / communities; // 24 nodes per community
  const maxDirEdges = 4096;

  const head = allocI32(n);
  const to = allocI32(maxDirEdges);
  const wgt = allocI32(maxDirEdges);
  const next = allocI32(maxDirEdges);
  fillI32(head, n, -1);
  let eCnt = 0;

  rngSeed(0xB8A4DE5012345678 ^ digest);

  // Helper inline via loop: build a multi-cluster weighted graph with bridge hubs.
  for (let c = 0; c < communities; c++) {
    const base = c * commSize;
    // Intra-community ring + chords
    for (let i = 0; i < commSize; i++) {
      const u = base + i;
      for (let step = 1; step <= 2; step++) {
        const v = base + ((i + step) % commSize);
        const w = 2 + rngRange(10);
        setI32(to, eCnt, v);
        setI32(wgt, eCnt, w);
        setI32(next, eCnt, getI32(head, u));
        setI32(head, u, eCnt++);
        setI32(to, eCnt, u);
        setI32(wgt, eCnt, w);
        setI32(next, eCnt, getI32(head, v));
        setI32(head, v, eCnt++);
      }
      if ((i & 3) == 0) {
        const v = base + ((i + 7) % commSize);
        const w = 3 + rngRange(8);
        setI32(to, eCnt, v);
        setI32(wgt, eCnt, w);
        setI32(next, eCnt, getI32(head, u));
        setI32(head, u, eCnt++);
        setI32(to, eCnt, u);
        setI32(wgt, eCnt, w);
        setI32(next, eCnt, getI32(head, v));
        setI32(head, v, eCnt++);
      }
    }
    // Bridge edges to next community + skip community
    const nextBase = ((c + 1) % communities) * commSize;
    for (let b = 0; b < 3; b++) {
      const u = base + b * 3;
      const v = nextBase + b * 5;
      const w = 5 + rngRange(12);
      setI32(to, eCnt, v);
      setI32(wgt, eCnt, w);
      setI32(next, eCnt, getI32(head, u));
      setI32(head, u, eCnt++);
      setI32(to, eCnt, u);
      setI32(wgt, eCnt, w);
      setI32(next, eCnt, getI32(head, v));
      setI32(head, v, eCnt++);
    }
    const skipBase = ((c + 3) % communities) * commSize;
    const su = base + 1;
    const sv = skipBase + 2;
    const sw = 7 + rngRange(10);
    setI32(to, eCnt, sv);
    setI32(wgt, eCnt, sw);
    setI32(next, eCnt, getI32(head, su));
    setI32(head, su, eCnt++);
    setI32(to, eCnt, su);
    setI32(wgt, eCnt, sw);
    setI32(next, eCnt, getI32(head, sv));
    setI32(head, sv, eCnt++);
  }

  // Workspace for Brandes
  const cbUnweighted = allocF64(n);
  const cbWeighted = allocF64(n);
  const sigma = allocF64(n);
  const delta = allocF64(n);
  const dist = allocI32(n);
  const stack = allocI32(n);
  const queue = allocI32(n);
  const predHead = allocI32(n);
  const predTo = allocI32(maxDirEdges);
  const predNext = allocI32(maxDirEdges);
  heapV = allocI32(maxDirEdges);
  heapD = allocI32(maxDirEdges);

  fillF64(cbUnweighted, n, 0.0);
  fillF64(cbWeighted, n, 0.0);

  // --- Pass 2A: Exact Unweighted Brandes (BFS) ---
  for (let s = 0; s < n; s++) {
    fillI32(dist, n, -1);
    fillF64(sigma, n, 0.0);
    fillI32(predHead, n, -1);
    let predCnt = 0;
    let sTop = 0;
    let qHead = 0;
    let qTail = 0;

    setI32(dist, s, 0);
    setF64(sigma, s, 1.0);
    setI32(queue, qTail++, s);

    while (qHead < qTail) {
      const v = getI32(queue, qHead++);
      setI32(stack, sTop++, v);
      const dv = getI32(dist, v);
      const sigV = getF64(sigma, v);

      let e = getI32(head, v);
      while (e != -1) {
        const w = getI32(to, e);
        const dw = getI32(dist, w);
        if (dw < 0) {
          setI32(dist, w, dv + 1);
          setI32(queue, qTail++, w);
          setF64(sigma, w, sigV);
          setI32(predTo, predCnt, v);
          setI32(predNext, predCnt, getI32(predHead, w));
          setI32(predHead, w, predCnt++);
        } else if (dw == dv + 1) {
          setF64(sigma, w, getF64(sigma, w) + sigV);
          setI32(predTo, predCnt, v);
          setI32(predNext, predCnt, getI32(predHead, w));
          setI32(predHead, w, predCnt++);
        }
        e = getI32(next, e);
      }
    }

    fillF64(delta, n, 0.0);
    while (sTop > 0) {
      const w = getI32(stack, --sTop);
      const coeff = (1.0 + getF64(delta, w)) / getF64(sigma, w);
      let pe = getI32(predHead, w);
      while (pe != -1) {
        const v = getI32(predTo, pe);
        setF64(delta, v, getF64(delta, v) + getF64(sigma, v) * coeff);
        pe = getI32(predNext, pe);
      }
      if (w != s) {
        setF64(cbUnweighted, w, getF64(cbUnweighted, w) + getF64(delta, w));
      }
    }
  }

  // --- Pass 2B: Exact Weighted Brandes (Dijkstra) ---
  const INF = 0x3FFFFFFF;
  for (let s = 0; s < n; s++) {
    fillI32(dist, n, INF);
    fillF64(sigma, n, 0.0);
    fillI32(predHead, n, -1);
    let predCnt = 0;
    let sTop = 0;
    heapSize = 0;

    setI32(dist, s, 0);
    setF64(sigma, s, 1.0);
    heapPush(s, 0);

    while (heapSize > 0) {
      const dTop = getI32(heapD, 0);
      const v = heapPopVertex();
      if (dTop > getI32(dist, v)) continue;
      setI32(stack, sTop++, v);
      const sigV = getF64(sigma, v);

      let e = getI32(head, v);
      while (e != -1) {
        const w = getI32(to, e);
        const nd = dTop + getI32(wgt, e);
        const dw = getI32(dist, w);
        if (nd < dw) {
          setI32(dist, w, nd);
          setF64(sigma, w, sigV);
          setI32(predHead, w, -1);
          setI32(predTo, predCnt, v);
          setI32(predNext, predCnt, -1);
          setI32(predHead, w, predCnt++);
          heapPush(w, nd);
        } else if (nd == dw) {
          setF64(sigma, w, getF64(sigma, w) + sigV);
          setI32(predTo, predCnt, v);
          setI32(predNext, predCnt, getI32(predHead, w));
          setI32(predHead, w, predCnt++);
        }
        e = getI32(next, e);
      }
    }

    fillF64(delta, n, 0.0);
    while (sTop > 0) {
      const w = getI32(stack, --sTop);
      const coeff = (1.0 + getF64(delta, w)) / getF64(sigma, w);
      let pe = getI32(predHead, w);
      while (pe != -1) {
        const v = getI32(predTo, pe);
        setF64(delta, v, getF64(delta, v) + getF64(sigma, v) * coeff);
        pe = getI32(predNext, pe);
      }
      if (w != s) {
        setF64(cbWeighted, w, getF64(cbWeighted, w) + getF64(delta, w));
      }
    }
  }

  // Verify non-trivial centrality & find top-4 bridge hubs.
  let maxUnw: f64 = 0.0;
  let maxWgt: f64 = 0.0;
  let bestUnwNode = -1;
  let bestWgtNode = -1;
  for (let i = 0; i < n; i++) {
    const cu = getF64(cbUnweighted, i) * 0.5;
    const cw = getF64(cbWeighted, i) * 0.5;
    if (cu > maxUnw) {
      maxUnw = cu;
      bestUnwNode = i;
    }
    if (cw > maxWgt) {
      maxWgt = cw;
      bestWgtNode = i;
    }
    // Quantize to 1e-6 integer ticks for rock-solid cross-engine digest
    digest = mixI32(digest, <i32>Math.round(cu * 1000.0));
    digest = mixI32(digest, <i32>Math.round(cw * 1000.0));
  }

  if (bestUnwNode < 0 || bestWgtNode < 0 || maxUnw <= 10.0 || maxWgt <= 10.0) {
    arenaRestore(mark);
    return 0xDEAD2001;
  }

  digest = mixI32(digest, bestUnwNode);
  digest = mixI32(digest, bestWgtNode);
  digest = mixF64(digest, Math.floor(maxUnw));
  digest = mixF64(digest, Math.floor(maxWgt));

  arenaRestore(mark);
  return mixU64(digest, 0x51A6E002);
}
