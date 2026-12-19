// Stage 4: Edmonds' Blossom Algorithm for Maximum Cardinality Matching in General Graphs
// Handles nested odd cycles (blossoms) via alternating forest BFS, LCA contraction, and path augmentation.

import {
  allocI32,
  allocU8,
  arenaMark,
  arenaRestore,
  fillI32,
  fillU8,
  getI32,
  getU8,
  mixI32,
  mixU64,
  rngRange,
  rngSeed,
  setI32,
  setU8,
} from "./arena";

let bN: i32 = 0;
let bHead: usize = 0;
let bTo: usize = 0;
let bNext: usize = 0;
let bEdgeCnt: i32 = 0;

let bMatch: usize = 0;
let bParent: usize = 0;
let bBase: usize = 0;
let bQueue: usize = 0;
let bUsed: usize = 0;
let bBlossom: usize = 0;
let bLcaUsed: usize = 0;

function bResetGraph(n: i32, maxDirEdges: i32): void {
  bN = n;
  bEdgeCnt = 0;
  bHead = allocI32(n);
  bTo = allocI32(maxDirEdges);
  bNext = allocI32(maxDirEdges);
  fillI32(bHead, n, -1);
}

@inline
function bAddUndirectedEdge(u: i32, v: i32): void {
  if (u == v) return;
  setI32(bTo, bEdgeCnt, v);
  setI32(bNext, bEdgeCnt, getI32(bHead, u));
  setI32(bHead, u, bEdgeCnt++);

  setI32(bTo, bEdgeCnt, u);
  setI32(bNext, bEdgeCnt, getI32(bHead, v));
  setI32(bHead, v, bEdgeCnt++);
}

function bHasEdge(u: i32, v: i32): bool {
  let e = getI32(bHead, u);
  while (e != -1) {
    if (getI32(bTo, e) == v) return true;
    e = getI32(bNext, e);
  }
  return false;
}

function findLCA(a: i32, b: i32): i32 {
  fillU8(bLcaUsed, bN, 0);
  while (true) {
    a = getI32(bBase, a);
    setU8(bLcaUsed, a, 1);
    const ma = getI32(bMatch, a);
    if (ma == -1) break;
    a = getI32(bParent, ma);
  }
  while (true) {
    b = getI32(bBase, b);
    if (getU8(bLcaUsed, b) != 0) return b;
    b = getI32(bParent, getI32(bMatch, b));
  }
}

function markPath(v: i32, b: i32, children: i32): void {
  while (getI32(bBase, v) != b) {
    setU8(bBlossom, getI32(bBase, v), 1);
    const mv = getI32(bMatch, v);
    setU8(bBlossom, getI32(bBase, mv), 1);
    setI32(bParent, v, children);
    children = mv;
    v = getI32(bParent, mv);
  }
}

function findAugmentingPath(root: i32): i32 {
  fillU8(bUsed, bN, 0);
  fillI32(bParent, bN, -1);
  for (let i = 0; i < bN; i++) {
    setI32(bBase, i, i);
  }

  setU8(bUsed, root, 1);
  let qHead = 0;
  let qTail = 0;
  setI32(bQueue, qTail++, root);

  while (qHead < qTail) {
    const v = getI32(bQueue, qHead++);
    let e = getI32(bHead, v);
    while (e != -1) {
      const to = getI32(bTo, e);
      if (getI32(bBase, v) == getI32(bBase, to) || getI32(bMatch, v) == to) {
        e = getI32(bNext, e);
        continue;
      }
      if (to == root || (getI32(bMatch, to) != -1 && getI32(bParent, getI32(bMatch, to)) != -1)) {
        // Odd cycle blossom detected! Contract into LCA base.
        const curBase = findLCA(v, to);
        fillU8(bBlossom, bN, 0);
        markPath(v, curBase, to);
        markPath(to, curBase, v);
        for (let i = 0; i < bN; i++) {
          if (getU8(bBlossom, getI32(bBase, i)) != 0) {
            setI32(bBase, i, curBase);
            if (getU8(bUsed, i) == 0) {
              setU8(bUsed, i, 1);
              setI32(bQueue, qTail++, i);
            }
          }
        }
      } else if (getI32(bParent, to) == -1) {
        setI32(bParent, to, v);
        const mTo = getI32(bMatch, to);
        if (mTo == -1) {
          return to;
        }
        setU8(bUsed, mTo, 1);
        setI32(bQueue, qTail++, mTo);
      }
      e = getI32(bNext, e);
    }
  }
  return -1;
}

function solveBlossom(): i32 {
  bMatch = allocI32(bN);
  bParent = allocI32(bN);
  bBase = allocI32(bN);
  bQueue = allocI32(bN);
  bUsed = allocU8(bN);
  bBlossom = allocU8(bN);
  bLcaUsed = allocU8(bN);

  fillI32(bMatch, bN, -1);

  // Greedy initial maximal matching warm-start
  for (let u = 0; u < bN; u++) {
    if (getI32(bMatch, u) != -1) continue;
    let e = getI32(bHead, u);
    while (e != -1) {
      const v = getI32(bTo, e);
      if (getI32(bMatch, v) == -1) {
        setI32(bMatch, u, v);
        setI32(bMatch, v, u);
        break;
      }
      e = getI32(bNext, e);
    }
  }

  for (let i = 0; i < bN; i++) {
    if (getI32(bMatch, i) == -1) {
      let v = findAugmentingPath(i);
      while (v != -1) {
        const pv = getI32(bParent, v);
        const ppv = getI32(bMatch, pv);
        setI32(bMatch, v, pv);
        setI32(bMatch, pv, v);
        v = ppv;
      }
    }
  }

  // Independent verification of matching invariants
  let matchedEdges = 0;
  for (let u = 0; u < bN; u++) {
    const v = getI32(bMatch, u);
    if (v != -1) {
      if (v < 0 || v >= bN || v == u) return -1;
      if (getI32(bMatch, v) != u) return -1;
      if (!bHasEdge(u, v)) return -1;
      if (u < v) matchedEdges++;
    }
  }
  return matchedEdges;
}

export function runBlossomStage(digest: u64): u64 {
  const mark = arenaMark();
  rngSeed(0xB105504E77112233 ^ digest);

  // Instance 1: Chained odd-blossom flower graph (24 nested 5-cycles + 7-cycles + stems, 168 vertices)
  {
    const subMark = arenaMark();
    const n = 168;
    bResetGraph(n, 2048);
    // 24 blocks of 7 vertices each: a 5-cycle + triangle + stem bridges (classic blossom stress case)
    for (let blk = 0; blk < 24; blk++) {
      const b = blk * 7;
      // 5-cycle: b+0..b+4
      for (let i = 0; i < 5; i++) {
        bAddUndirectedEdge(b + i, b + ((i + 1) % 5));
      }
      // Triangle attached to b+2: (b+2, b+5, b+6)
      bAddUndirectedEdge(b + 2, b + 5);
      bAddUndirectedEdge(b + 5, b + 6);
      bAddUndirectedEdge(b + 6, b + 2);
      // Cross-block odd-cycle couplers
      if (blk + 1 < 24) {
        const nb = (blk + 1) * 7;
        bAddUndirectedEdge(b + 4, nb + 0);
        bAddUndirectedEdge(b + 6, nb + 3);
      }
      if (blk + 3 < 24) {
        const sb = (blk + 3) * 7;
        bAddUndirectedEdge(b + 1, sb + 5);
      }
    }
    const m1 = solveBlossom();
    if (m1 <= 60) {
      arenaRestore(mark);
      return 0xDEAD4001;
    }
    digest = mixI32(digest, m1);
    for (let i = 0; i < n; i++) {
      digest = mixI32(digest, getI32(bMatch, i));
    }
    arenaRestore(subMark);
  }

  // Instance 2: Sparse random non-bipartite general graph (256 vertices, embedded odd cycles)
  {
    const subMark = arenaMark();
    const n = 256;
    bResetGraph(n, 4096);
    // Embed 32 disjoint 5-cycles to force dense blossom contractions
    for (let k = 0; k < 32; k++) {
      const base = k * 8;
      for (let i = 0; i < 5; i++) {
        bAddUndirectedEdge(base + i, base + ((i + 1) % 5));
      }
      bAddUndirectedEdge(base + 0, base + 5);
      bAddUndirectedEdge(base + 2, base + 6);
      bAddUndirectedEdge(base + 4, base + 7);
    }
    // Add 340 deterministic random chords across the graph
    for (let e = 0; e < 340; e++) {
      const u = rngRange(n);
      const v = rngRange(n);
      if (u != v && !bHasEdge(u, v)) {
        bAddUndirectedEdge(u, v);
      }
    }
    const m2 = solveBlossom();
    if (m2 <= 90) {
      arenaRestore(mark);
      return 0xDEAD4002;
    }
    digest = mixI32(digest, m2);
    for (let i = 0; i < n; i++) {
      digest = mixI32(digest, getI32(bMatch, i));
    }
    arenaRestore(subMark);
  }

  arenaRestore(mark);
  return mixU64(digest, 0x51A6E004);
}
