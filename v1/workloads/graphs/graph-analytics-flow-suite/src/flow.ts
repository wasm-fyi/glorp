// Stage 1: Unified Max-Flow Engine — Dinic's Algorithm (current-arc + min-cut)
// cross-checked against Highest-Label Preflow-Push (HLPP with gap & global relabeling).

import {
  allocI32,
  allocI64,
  allocU8,
  arenaMark,
  arenaRestore,
  fillI32,
  fillI64,
  fillU8,
  getI32,
  getI64,
  getU8,
  mixI32,
  mixI64,
  mixU64,
  rngRange,
  rngSeed,
  setI32,
  setI64,
  setU8,
} from "./arena";

// Residual graph edge list (even index = forward arc, odd = reverse arc, twin = e ^ 1).
let gN: i32 = 0;
let gEdgeCount: i32 = 0;
let gHead: usize = 0;
let gTo: usize = 0;
let gCap: usize = 0;
let gOrigCap: usize = 0;
let gNext: usize = 0;

function resetGraph(n: i32, maxDirectedArcs: i32): void {
  gN = n;
  gEdgeCount = 0;
  gHead = allocI32(n);
  gTo = allocI32(maxDirectedArcs);
  gCap = allocI32(maxDirectedArcs);
  gOrigCap = allocI32(maxDirectedArcs);
  gNext = allocI32(maxDirectedArcs);
  fillI32(gHead, n, -1);
}

@inline
function addArc(u: i32, v: i32, cap: i32): void {
  const eFwd = gEdgeCount;
  setI32(gTo, eFwd, v);
  setI32(gCap, eFwd, cap);
  setI32(gOrigCap, eFwd, cap);
  setI32(gNext, eFwd, getI32(gHead, u));
  setI32(gHead, u, eFwd);

  const eRev = eFwd + 1;
  setI32(gTo, eRev, u);
  setI32(gCap, eRev, 0);
  setI32(gOrigCap, eRev, 0);
  setI32(gNext, eRev, getI32(gHead, v));
  setI32(gHead, v, eRev);

  gEdgeCount = eFwd + 2;
}

function restoreCapacities(): void {
  for (let e = 0; e < gEdgeCount; e++) {
    setI32(gCap, e, getI32(gOrigCap, e));
  }
}

// Builds a rich layered capacitated network with cross-layer bottlenecks & reverse bypasses.
function buildFlowNetwork(layers: i32, width: i32, seed: u64): i32 {
  const n = 2 + layers * width; // 0 = source, n-1 = sink
  const maxArcs = (width * 2 + layers * width * 10) * 2 + 64;
  resetGraph(n, maxArcs);
  rngSeed(seed);

  const sink = n - 1;
  // Source -> layer 0
  for (let j = 0; j < width; j++) {
    const cap = 40 + rngRange(160);
    addArc(0, 1 + j, cap);
  }

  // Layer L -> Layer L+1 + intra-layer + skip-layer chords
  for (let l = 0; l < layers; l++) {
    const base = 1 + l * width;
    for (let j = 0; j < width; j++) {
      const u = base + j;
      if (l + 1 < layers) {
        const nextBase = 1 + (l + 1) * width;
        // 3 forward neighbors + 1 random jump to next layer
        for (let d = -1; d <= 1; d++) {
          const nj = (j + d + width) % width;
          const cap = 15 + rngRange(85);
          addArc(u, nextBase + nj, cap);
        }
        const rj = rngRange(width);
        addArc(u, nextBase + rj, 10 + rngRange(50));
      }
      // Intra-layer bidirectional circulation edge
      const peer = base + ((j + 1) % width);
      addArc(u, peer, 8 + rngRange(35));
      // Skip-2-layer bypass for rich augmenting paths
      if (l + 2 < layers && (j & 1) == 0) {
        const skipBase = 1 + (l + 2) * width;
        addArc(u, skipBase + rngRange(width), 12 + rngRange(45));
      }
      // Backward feedback edge to test non-DAG residual graphs
      if (l > 0 && rngRange(4) == 0) {
        const prevBase = 1 + (l - 1) * width;
        addArc(u, prevBase + rngRange(width), 5 + rngRange(25));
      }
    }
  }

  // Last layer -> sink
  const lastBase = 1 + (layers - 1) * width;
  for (let j = 0; j < width; j++) {
    addArc(lastBase + j, sink, 40 + rngRange(160));
  }
  return sink;
}

// --- Engine 1A: Dinic's Algorithm with current-arc pointers + Min-Cut Verification ---
let dinicLevel: usize = 0;
let dinicIter: usize = 0;
let dinicQueue: usize = 0;

function dinicBFS(s: i32, t: i32): bool {
  fillI32(dinicLevel, gN, -1);
  setI32(dinicLevel, s, 0);
  let qHead = 0;
  let qTail = 0;
  setI32(dinicQueue, qTail++, s);

  while (qHead < qTail) {
    const u = getI32(dinicQueue, qHead++);
    const nextLvl = getI32(dinicLevel, u) + 1;
    let e = getI32(gHead, u);
    while (e != -1) {
      if (getI32(gCap, e) > 0) {
        const v = getI32(gTo, e);
        if (getI32(dinicLevel, v) < 0) {
          setI32(dinicLevel, v, nextLvl);
          setI32(dinicQueue, qTail++, v);
        }
      }
      e = getI32(gNext, e);
    }
  }
  return getI32(dinicLevel, t) >= 0;
}

function dinicDFS(u: i32, t: i32, pushed: i32): i32 {
  if (pushed == 0 || u == t) return pushed;
  const nextLvl = getI32(dinicLevel, u) + 1;
  let e = getI32(dinicIter, u);
  while (e != -1) {
    setI32(dinicIter, u, e);
    const cap = getI32(gCap, e);
    if (cap > 0) {
      const v = getI32(gTo, e);
      if (getI32(dinicLevel, v) == nextLvl) {
        const tr = dinicDFS(v, t, pushed < cap ? pushed : cap);
        if (tr > 0) {
          setI32(gCap, e, cap - tr);
          setI32(gCap, e ^ 1, getI32(gCap, e ^ 1) + tr);
          return tr;
        }
      }
    }
    e = getI32(gNext, e);
  }
  setI32(dinicIter, u, -1);
  return 0;
}

function runDinic(s: i32, t: i32, outCutCapPtr: usize): i64 {
  const mark = arenaMark();
  dinicLevel = allocI32(gN);
  dinicIter = allocI32(gN);
  dinicQueue = allocI32(gN);

  let totalFlow: i64 = 0;
  while (dinicBFS(s, t)) {
    for (let i = 0; i < gN; i++) {
      setI32(dinicIter, i, getI32(gHead, i));
    }
    while (true) {
      const pushed = dinicDFS(s, t, 0x3FFFFFFF);
      if (pushed == 0) break;
      totalFlow += <i64>pushed;
    }
  }

  // Min-Cut theorem verification: compute sum of original forward capacities crossing (S, V \ S).
  let minCut: i64 = 0;
  for (let u = 0; u < gN; u++) {
    if (getI32(dinicLevel, u) < 0) continue;
    let e = getI32(gHead, u);
    while (e != -1) {
      if ((e & 1) == 0) {
        const v = getI32(gTo, e);
        if (getI32(dinicLevel, v) < 0) {
          minCut += <i64>getI32(gOrigCap, e);
        }
      }
      e = getI32(gNext, e);
    }
  }
  store<i64>(outCutCapPtr, minCut);
  arenaRestore(mark);
  return totalFlow;
}

// --- Engine 1B: Highest-Label Preflow-Push (HLPP) with Gap + Global Relabeling ---
let hlHeight: usize = 0;
let hlExcess: usize = 0;
let hlCount: usize = 0;
let hlBucketHead: usize = 0;
let hlBucketNext: usize = 0;
let hlInBucket: usize = 0;
let hlQueue: usize = 0;
let hlMaxActiveH: i32 = 0;

@inline
function hlPushActive(v: i32, s: i32, t: i32): void {
  if (v == s || v == t) return;
  if (getU8(hlInBucket, v) != 0) return;
  const h = getI32(hlHeight, v);
  if (h >= gN) return;
  setU8(hlInBucket, v, 1);
  setI32(hlBucketNext, v, getI32(hlBucketHead, h));
  setI32(hlBucketHead, h, v);
  if (h > hlMaxActiveH) hlMaxActiveH = h;
}

function hlGlobalRelabel(s: i32, t: i32): void {
  fillI32(hlHeight, gN, gN);
  fillI32(hlCount, 2 * gN + 2, 0);
  fillI32(hlBucketHead, gN + 1, -1);
  fillU8(hlInBucket, gN, 0);
  hlMaxActiveH = -1;

  setI32(hlHeight, t, 0);
  setI32(hlCount, 0, 1);
  let qHead = 0;
  let qTail = 0;
  setI32(hlQueue, qTail++, t);

  while (qHead < qTail) {
    const u = getI32(hlQueue, qHead++);
    const nextH = getI32(hlHeight, u) + 1;
    let e = getI32(gHead, u);
    while (e != -1) {
      // Reverse residual edge e^1 has residual capacity from v -> u
      if (getI32(gCap, e ^ 1) > 0) {
        const v = getI32(gTo, e);
        if (v != s && getI32(hlHeight, v) == gN) {
          setI32(hlHeight, v, nextH);
          setI32(hlCount, nextH, getI32(hlCount, nextH) + 1);
          setI32(hlQueue, qTail++, v);
        }
      }
      e = getI32(gNext, e);
    }
  }

  for (let v = 0; v < gN; v++) {
    if (v != s && v != t && getI64(hlExcess, v) > 0 && getI32(hlHeight, v) < gN) {
      hlPushActive(v, s, t);
    }
  }
}

function runHLPP(s: i32, t: i32): i64 {
  const mark = arenaMark();
  hlHeight = allocI32(gN);
  hlExcess = allocI64(gN);
  hlCount = allocI32(2 * gN + 2);
  hlBucketHead = allocI32(gN + 1);
  hlBucketNext = allocI32(gN);
  hlInBucket = allocU8(gN);
  hlQueue = allocI32(gN);

  fillI64(hlExcess, gN, 0);
  hlGlobalRelabel(s, t);
  setI32(hlHeight, s, gN);

  // Saturate all outgoing edges from source s.
  let e0 = getI32(gHead, s);
  while (e0 != -1) {
    const cap = getI32(gCap, e0);
    if (cap > 0) {
      const v = getI32(gTo, e0);
      setI32(gCap, e0, 0);
      setI32(gCap, e0 ^ 1, getI32(gCap, e0 ^ 1) + cap);
      setI64(hlExcess, v, getI64(hlExcess, v) + <i64>cap);
      setI64(hlExcess, s, getI64(hlExcess, s) - <i64>cap);
      hlPushActive(v, s, t);
    }
    e0 = getI32(gNext, e0);
  }

  let relabels = 0;
  const globalRelabelThreshold = gN * 2;

  while (hlMaxActiveH >= 0) {
    const u = getI32(hlBucketHead, hlMaxActiveH);
    if (u == -1) {
      hlMaxActiveH--;
      continue;
    }
    setI32(hlBucketHead, hlMaxActiveH, getI32(hlBucketNext, u));
    setU8(hlInBucket, u, 0);

    // Discharge u
    while (getI64(hlExcess, u) > 0 && getI32(hlHeight, u) < gN) {
      const hu = getI32(hlHeight, u);
      let minNeighborH = 2 * gN;
      let e = getI32(gHead, u);
      while (e != -1 && getI64(hlExcess, u) > 0) {
        const cap = getI32(gCap, e);
        if (cap > 0) {
          const v = getI32(gTo, e);
          const hv = getI32(hlHeight, v);
          if (hu == hv + 1) {
            const ex = getI64(hlExcess, u);
            const delta = ex < <i64>cap ? <i32>ex : cap;
            setI32(gCap, e, cap - delta);
            setI32(gCap, e ^ 1, getI32(gCap, e ^ 1) + delta);
            setI64(hlExcess, u, ex - <i64>delta);
            setI64(hlExcess, v, getI64(hlExcess, v) + <i64>delta);
            hlPushActive(v, s, t);
          } else if (hv < minNeighborH) {
            minNeighborH = hv;
          }
        }
        e = getI32(gNext, e);
      }

      if (getI64(hlExcess, u) > 0) {
        // Relabel u
        const oldH = getI32(hlHeight, u);
        const newH = minNeighborH + 1;
        const cntOld = getI32(hlCount, oldH) - 1;
        setI32(hlCount, oldH, cntOld);
        setI32(hlHeight, u, newH < gN ? newH : gN);
        if (newH < gN) {
          setI32(hlCount, newH, getI32(hlCount, newH) + 1);
        }

        // Gap heuristic
        if (cntOld == 0 && oldH < gN) {
          for (let v = 0; v < gN; v++) {
            const hv = getI32(hlHeight, v);
            if (v != s && v != t && hv > oldH && hv < gN) {
              setI32(hlCount, hv, getI32(hlCount, hv) - 1);
              setI32(hlHeight, v, gN);
            }
          }
        }

        relabels++;
        if (relabels >= globalRelabelThreshold) {
          relabels = 0;
          hlGlobalRelabel(s, t);
          break;
        }
      }
    }
    if (getI64(hlExcess, u) > 0 && getI32(hlHeight, u) < gN) {
      hlPushActive(u, s, t);
    }
  }

  const maxFlow = getI64(hlExcess, t);
  arenaRestore(mark);
  return maxFlow;
}

export function runFlowStage(digest: u64): u64 {
  const mark = arenaMark();
  const cutSlot = allocI64(1);

  for (let t = 0; t < 3; t++) {
    const layers = 14 + t * 4;
    const width = 16 + t * 2;
    const seed = (<u64>0xF10B202600000001) ^ (<u64>(t + 1) * 0x9E3779B97F4A7C15);
    const sink = buildFlowNetwork(layers, width, seed);

    const flowDinic = runDinic(0, sink, cutSlot);
    const cutCap = load<i64>(cutSlot);
    if (flowDinic != cutCap || flowDinic <= 0) {
      arenaRestore(mark);
      return 0xDEAD1001;
    }

    restoreCapacities();
    const flowHLPP = runHLPP(0, sink);
    if (flowHLPP != flowDinic) {
      arenaRestore(mark);
      return 0xDEAD1002;
    }

    digest = mixI32(digest, gN);
    digest = mixI32(digest, gEdgeCount);
    digest = mixI64(digest, flowDinic);
    digest = mixI64(digest, cutCap);
    // Fold sample saturated flow edges
    for (let e = 0; e < gEdgeCount; e += 14) {
      digest = mixI32(digest, getI32(gOrigCap, e) - getI32(gCap, e));
    }
  }

  arenaRestore(mark);
  return mixU64(digest, 0x51A6E001);
}
