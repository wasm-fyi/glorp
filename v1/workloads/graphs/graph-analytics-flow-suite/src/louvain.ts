// Stage 3: Multi-Level Louvain Modularity Optimization Clustering
// Exact integer-arithmetic modularity gain (Delta Q * (2m)^2) + hierarchical super-node aggregation.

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

// CSR weighted directed-half-edge graph (undirected edge {u,v} w stored as u->v w and v->u w;
// self-loop of total weight s on super-node u stored as u->u with weight s).
export function runLouvainStage(digest: u64): u64 {
  const mark = arenaMark();
  const n0 = 384;
  const plantedComms = 12;
  const commSize = n0 / plantedComms; // 32 nodes per planted community
  const maxHalfEdges = 16384;

  // Edge list buffers for building CSR
  const eu = allocI32(maxHalfEdges);
  const ev = allocI32(maxHalfEdges);
  const ew = allocI32(maxHalfEdges);
  let eCnt = 0;

  rngSeed(0x1007A14055AA33CC ^ digest);

  // Build planted-partition weighted graph (dense intra-community + sparse inter-community bridges)
  for (let c = 0; c < plantedComms; c++) {
    const base = c * commSize;
    for (let i = 0; i < commSize; i++) {
      const u = base + i;
      // Local dense neighborhood inside community
      for (let d = 1; d <= 5; d++) {
        const v = base + ((i + d) % commSize);
        if (u < v) {
          const w = 6 + rngRange(14);
          setI32(eu, eCnt, u);
          setI32(ev, eCnt, v);
          setI32(ew, eCnt, w);
          eCnt++;
          setI32(eu, eCnt, v);
          setI32(ev, eCnt, u);
          setI32(ew, eCnt, w);
          eCnt++;
        }
      }
      // Random intra-community chords
      for (let k = 0; k < 2; k++) {
        const v = base + rngRange(commSize);
        if (u != v) {
          const w = 5 + rngRange(10);
          setI32(eu, eCnt, u);
          setI32(ev, eCnt, v);
          setI32(ew, eCnt, w);
          eCnt++;
          setI32(eu, eCnt, v);
          setI32(ev, eCnt, u);
          setI32(ew, eCnt, w);
          eCnt++;
        }
      }
      // Sparse noisy inter-community links
      if ((i & 3) == 0) {
        const otherC = (c + 1 + rngRange(plantedComms - 1)) % plantedComms;
        const v = otherC * commSize + rngRange(commSize);
        const w = 1 + rngRange(3);
        setI32(eu, eCnt, u);
        setI32(ev, eCnt, v);
        setI32(ew, eCnt, w);
        eCnt++;
        setI32(eu, eCnt, v);
        setI32(ev, eCnt, u);
        setI32(ew, eCnt, w);
        eCnt++;
      }
    }
  }

  // CSR arrays (reused across hierarchy levels)
  const rowPtr = allocI32(n0 + 1);
  const colIdx = allocI32(maxHalfEdges);
  const colWgt = allocI32(maxHalfEdges);
  const cursor = allocI32(n0);

  // Build initial CSR
  fillI32(rowPtr, n0 + 1, 0);
  for (let i = 0; i < eCnt; i++) {
    const u = getI32(eu, i);
    setI32(rowPtr, u + 1, getI32(rowPtr, u + 1) + 1);
  }
  for (let i = 0; i < n0; i++) {
    setI32(rowPtr, i + 1, getI32(rowPtr, i + 1) + getI32(rowPtr, i));
    setI32(cursor, i, getI32(rowPtr, i));
  }
  for (let i = 0; i < eCnt; i++) {
    const u = getI32(eu, i);
    const pos = getI32(cursor, u);
    setI32(cursor, u, pos + 1);
    setI32(colIdx, pos, getI32(ev, i));
    setI32(colWgt, pos, getI32(ew, i));
  }

  // Louvain state arrays
  const comm = allocI32(n0);
  const origComm = allocI32(n0);
  const deg = allocI64(n0);
  const sigmaTot = allocI64(n0);
  const neighWgt = allocI64(n0);
  const neighStamp = allocI32(n0);
  const neighList = allocI32(n0);
  const remap = allocI32(n0);
  const nextRowPtr = allocI32(n0 + 1);
  const nextColIdx = allocI32(maxHalfEdges);
  const nextColWgt = allocI32(maxHalfEdges);

  for (let i = 0; i < n0; i++) {
    setI32(origComm, i, i);
  }

  let curN = n0;
  let levels = 0;
  let totalMoves = 0;
  let twoM: i64 = 0;
  let stamp = 0;

  // Compute total weight 2m once (invariant across aggregations)
  for (let i = 0; i < eCnt; i++) {
    twoM += <i64>getI32(ew, i);
  }

  while (levels < 8) {
    // Initialize each node in its own community
    for (let u = 0; u < curN; u++) {
      setI32(comm, u, u);
      let d: i64 = 0;
      const start = getI32(rowPtr, u);
      const end = getI32(rowPtr, u + 1);
      for (let e = start; e < end; e++) {
        d += <i64>getI32(colWgt, e);
      }
      setI64(deg, u, d);
      setI64(sigmaTot, u, d);
    }

    fillI32(neighStamp, curN, 0);
    stamp = 0;

    // Phase 1: Greedy local modularity moves
    let levelMoved = false;
    for (let pass = 0; pass < 24; pass++) {
      let movedThisPass = false;
      for (let u = 0; u < curN; u++) {
        const oldC = getI32(comm, u);
        const ku = getI64(deg, u);
        setI64(sigmaTot, oldC, getI64(sigmaTot, oldC) - ku);

        stamp++;
        let nCount = 0;
        // Always include oldC as a candidate
        setI32(neighStamp, oldC, stamp);
        setI64(neighWgt, oldC, 0);
        setI32(neighList, nCount++, oldC);

        const start = getI32(rowPtr, u);
        const end = getI32(rowPtr, u + 1);
        for (let e = start; e < end; e++) {
          const v = getI32(colIdx, e);
          if (v == u) continue; // exclude self-loop from inter-node weight k_{u,c}
          const cv = getI32(comm, v);
          const w = <i64>getI32(colWgt, e);
          if (getI32(neighStamp, cv) != stamp) {
            setI32(neighStamp, cv, stamp);
            setI64(neighWgt, cv, w);
            setI32(neighList, nCount++, cv);
          } else {
            setI64(neighWgt, cv, getI64(neighWgt, cv) + w);
          }
        }

        // Choose community maximizing exact numerator: twoM * k_{u,c} - ku * sigmaTot[c]
        let bestC = oldC;
        let bestScore: i64 = twoM * getI64(neighWgt, oldC) - ku * getI64(sigmaTot, oldC);
        for (let k = 0; k < nCount; k++) {
          const cand = getI32(neighList, k);
          const score = twoM * getI64(neighWgt, cand) - ku * getI64(sigmaTot, cand);
          if (score > bestScore || (score == bestScore && cand < bestC)) {
            bestScore = score;
            bestC = cand;
          }
        }

        setI32(comm, u, bestC);
        setI64(sigmaTot, bestC, getI64(sigmaTot, bestC) + ku);
        if (bestC != oldC) {
          movedThisPass = true;
          levelMoved = true;
          totalMoves++;
        }
      }
      if (!movedThisPass) break;
    }

    if (!levelMoved) break;
    levels++;

    // Renumber active communities contiguously 0..newN-1
    fillI32(remap, curN, -1);
    let newN = 0;
    for (let u = 0; u < curN; u++) {
      const c = getI32(comm, u);
      if (getI32(remap, c) == -1) {
        setI32(remap, c, newN++);
      }
    }
    for (let u = 0; u < curN; u++) {
      setI32(comm, u, getI32(remap, getI32(comm, u)));
    }
    // Propagate mapping to original n0 vertices
    for (let i = 0; i < n0; i++) {
      setI32(origComm, i, getI32(comm, getI32(origComm, i)));
    }

    if (newN == curN) break;

    // Phase 2: Aggregate graph into newN super-nodes (merging parallel edges)
    // Group current nodes by their new community id using cursor/nextRowPtr
    fillI32(nextRowPtr, newN + 1, 0);
    for (let u = 0; u < curN; u++) {
      const nc = getI32(comm, u);
      setI32(nextRowPtr, nc + 1, getI32(nextRowPtr, nc + 1) + 1);
    }
    for (let c = 0; c < newN; c++) {
      setI32(nextRowPtr, c + 1, getI32(nextRowPtr, c + 1) + getI32(nextRowPtr, c));
      setI32(cursor, c, getI32(nextRowPtr, c));
    }
    // Use eu[] temporarily as member list grouped by super-node
    for (let u = 0; u < curN; u++) {
      const nc = getI32(comm, u);
      const pos = getI32(cursor, nc);
      setI32(cursor, nc, pos + 1);
      setI32(eu, pos, u);
    }

    // Build merged CSR safely into (ev as newRowPtr, nextColIdx, nextColWgt)
    fillI32(neighStamp, newN, 0);
    stamp = 0;
    let outEdges = 0;
    setI32(ev, 0, 0);
    for (let c = 0; c < newN; c++) {
      stamp++;
      let nCount = 0;
      const mStart = getI32(nextRowPtr, c);
      const mEnd = getI32(nextRowPtr, c + 1);
      for (let mi = mStart; mi < mEnd; mi++) {
        const u = getI32(eu, mi);
        const eStart = getI32(rowPtr, u);
        const eEnd = getI32(rowPtr, u + 1);
        for (let e = eStart; e < eEnd; e++) {
          const tc = getI32(comm, getI32(colIdx, e));
          const w = <i64>getI32(colWgt, e);
          if (getI32(neighStamp, tc) != stamp) {
            setI32(neighStamp, tc, stamp);
            setI64(neighWgt, tc, w);
            setI32(neighList, nCount++, tc);
          } else {
            setI64(neighWgt, tc, getI64(neighWgt, tc) + w);
          }
        }
      }
      for (let k = 0; k < nCount; k++) {
        const tc = getI32(neighList, k);
        setI32(nextColIdx, outEdges, tc);
        setI32(nextColWgt, outEdges, <i32>getI64(neighWgt, tc));
        outEdges++;
      }
      setI32(ev, c + 1, outEdges);
    }

    // Copy aggregated CSR back into (rowPtr, colIdx, colWgt)
    for (let i = 0; i <= newN; i++) {
      setI32(rowPtr, i, getI32(ev, i));
    }
    for (let i = 0; i < outEdges; i++) {
      setI32(colIdx, i, getI32(nextColIdx, i));
      setI32(colWgt, i, getI32(nextColWgt, i));
    }
    curN = newN;
  }

  // Compute exact final modularity Q = (1 / 2m) * sum_c (in_c - tot_c^2 / 2m)
  // Using integer scaled Q_ppm = floor(Q * 1_000_000)
  let sumIn: i64 = 0;
  let sumTotSq: i64 = 0;
  for (let c = 0; c < curN; c++) {
    let inC: i64 = 0;
    let totC: i64 = 0;
    const start = getI32(rowPtr, c);
    const end = getI32(rowPtr, c + 1);
    for (let e = start; e < end; e++) {
      const w = <i64>getI32(colWgt, e);
      totC += w;
      if (getI32(colIdx, e) == c) {
        inC += w;
      }
    }
    sumIn += inC;
    sumTotSq += totC * totC;
  }

  const qFloat: f64 = (<f64>sumIn) / (<f64>twoM) - (<f64>sumTotSq) / (<f64>twoM * <f64>twoM);
  const qScaled: i32 = <i32>Math.round(qFloat * 1000000.0);

  // Verify Louvain discovered strong modular structure (Q > 0.50, reasonable community count)
  if (qScaled < 500000 || curN < 4 || curN > 40 || levels < 1) {
    arenaRestore(mark);
    return 0xDEAD3001;
  }

  digest = mixI32(digest, levels);
  digest = mixI32(digest, curN);
  digest = mixI32(digest, totalMoves);
  digest = mixI32(digest, qScaled);
  digest = mixI64(digest, twoM);
  for (let i = 0; i < n0; i++) {
    digest = mixI32(digest, getI32(origComm, i));
  }

  arenaRestore(mark);
  return mixU64(digest, 0x51A6E003);
}
