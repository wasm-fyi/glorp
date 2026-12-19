import { arenaAllocF32, arenaAllocI32, arenaRestore, arenaSave } from "./arena";

export class SymGraphCSR {
  n: i32;
  numEdges: i32;
  rowPtr: usize; // i32[n + 1]
  colIdx: usize; // i32[numEdges]
  pVal: usize;   // f32[numEdges]
  avgPerpErr: f32;

  constructor(n: i32, numEdges: i32, rowPtr: usize, colIdx: usize, pVal: usize, avgPerpErr: f32) {
    this.n = n;
    this.numEdges = numEdges;
    this.rowPtr = rowPtr;
    this.colIdx = colIdx;
    this.pVal = pVal;
    this.avgPerpErr = avgPerpErr;
  }
}

@inline
function sqDistVec4(aPtr: usize, bPtr: usize, d: i32): f32 {
  let acc = f32x4.splat(0.0);
  let k: i32 = 0;
  for (; k + 4 <= d; k += 4) {
    const off = <usize>(k << 2);
    const va = v128.load(aPtr + off);
    const vb = v128.load(bPtr + off);
    const diff = f32x4.sub(va, vb);
    acc = f32x4.relaxed_madd(diff, diff, acc);
  }
  let sum: f32 =
    f32x4.extract_lane(acc, 0) +
    f32x4.extract_lane(acc, 1) +
    f32x4.extract_lane(acc, 2) +
    f32x4.extract_lane(acc, 3);
  for (; k < d; k++) {
    const off = <usize>(k << 2);
    const diff = load<f32>(aPtr + off) - load<f32>(bPtr + off);
    sum += diff * diff;
  }
  return sum;
}

/**
 * Builds the k-NN perplexity-calibrated symmetric affinity graph P_ij = (P_{j|i} + P_{i|j}) / (2N)
 * using 36-iteration binary search on Gaussian precision beta_i = 1 / (2 * sigma_i^2).
 */
export function buildPerplexityGraph(
  xPtr: usize,
  n: i32,
  d: i32,
  perplexity: f32,
  kNeighbors: i32
): SymGraphCSR {
  const k = kNeighbors < n - 1 ? kNeighbors : n - 1;
  const knnIdx = arenaAllocI32(n * k);
  const knnProb = arenaAllocF32(n * k);
  const rowCounts = arenaAllocI32(n);

  const mark = arenaSave();
  const rowD2 = arenaAllocF32(n);
  const topD2 = arenaAllocF32(k);
  const topIdx = arenaAllocI32(k);

  const targetH: f32 = Mathf.log(perplexity);
  let totalPerpErr: f32 = 0.0;

  for (let i: i32 = 0; i < n; i++) {
    const xiPtr = xPtr + <usize>(i * d << 2);
    for (let j: i32 = 0; j < n; j++) {
      if (i == j) {
        store<f32>(rowD2 + <usize>(j << 2), 1.0e30);
      } else {
        const xjPtr = xPtr + <usize>(j * d << 2);
        store<f32>(rowD2 + <usize>(j << 2), sqDistVec4(xiPtr, xjPtr, d));
      }
    }

    // Maintain fixed-size sorted top-k smallest distances via partial insertion
    for (let m: i32 = 0; m < k; m++) {
      store<f32>(topD2 + <usize>(m << 2), 1.0e30);
      store<i32>(topIdx + <usize>(m << 2), -1);
    }
    let worstD2: f32 = 1.0e30;
    for (let j: i32 = 0; j < n; j++) {
      if (j == i) continue;
      const dist2 = load<f32>(rowD2 + <usize>(j << 2));
      if (dist2 < worstD2) {
        let pos: i32 = k - 1;
        while (pos > 0 && load<f32>(topD2 + <usize>((pos - 1) << 2)) > dist2) {
          store<f32>(topD2 + <usize>(pos << 2), load<f32>(topD2 + <usize>((pos - 1) << 2)));
          store<i32>(topIdx + <usize>(pos << 2), load<i32>(topIdx + <usize>((pos - 1) << 2)));
          pos--;
        }
        store<f32>(topD2 + <usize>(pos << 2), dist2);
        store<i32>(topIdx + <usize>(pos << 2), j);
        worstD2 = load<f32>(topD2 + <usize>((k - 1) << 2));
      }
    }

    // Binary search on precision beta = 1 / (2 * sigma^2)
    let beta: f32 = 1.0;
    let betaMin: f32 = -1.0;
    let betaMax: f32 = -1.0;
    let lastH: f32 = 0.0;

    for (let iter: i32 = 0; iter < 36; iter++) {
      let sumP: f32 = 0.0;
      let sumPD: f32 = 0.0;
      const minD = load<f32>(topD2);
      for (let m: i32 = 0; m < k; m++) {
        const d2 = load<f32>(topD2 + <usize>(m << 2));
        const w = Mathf.exp(-beta * (d2 - minD));
        sumP += w;
        sumPD += w * (d2 - minD);
      }
      if (sumP < 1.0e-20) sumP = 1.0e-20;
      const h = Mathf.log(sumP) + beta * (sumPD / sumP);
      lastH = h;
      const diff = h - targetH;
      if (Mathf.abs(diff) < 1.0e-5) break;

      if (diff > 0.0) {
        betaMin = beta;
        beta = betaMax < 0.0 ? beta * 2.0 : 0.5 * (beta + betaMax);
      } else {
        betaMax = beta;
        beta = betaMin < 0.0 ? beta * 0.5 : 0.5 * (beta + betaMin);
      }
    }
    totalPerpErr += Mathf.abs(lastH - targetH);

    // Store normalized conditional probabilities P_{j|i}
    const minD = load<f32>(topD2);
    let sumP: f32 = 0.0;
    for (let m: i32 = 0; m < k; m++) {
      const d2 = load<f32>(topD2 + <usize>(m << 2));
      const w = Mathf.exp(-beta * (d2 - minD));
      sumP += w;
      store<f32>(knnProb + <usize>((i * k + m) << 2), w);
      store<i32>(knnIdx + <usize>((i * k + m) << 2), load<i32>(topIdx + <usize>(m << 2)));
    }
    const invSum: f32 = <f32>1.0 / (sumP > <f32>1.0e-20 ? sumP : <f32>1.0e-20);
    for (let m: i32 = 0; m < k; m++) {
      const pPtr = knnProb + <usize>((i * k + m) << 2);
      store<f32>(pPtr, load<f32>(pPtr) * invSum);
    }
  }

  arenaRestore(mark);

  // Symmetrize P_{ij} = (P_{j|i} + P_{i|j}) / (2 * N) into deduplicated CSR
  // First count undirected edges per node (at most 2*k per row)
  const maxEdgesPerRow = 2 * k;
  const tempCol = arenaAllocI32(n * maxEdgesPerRow);
  const tempVal = arenaAllocF32(n * maxEdgesPerRow);
  const inv2N: f32 = <f32>0.5 / <f32>n;

  for (let i: i32 = 0; i < n; i++) {
    for (let m: i32 = 0; m < k; m++) {
      const j = load<i32>(knnIdx + <usize>((i * k + m) << 2));
      const pij = load<f32>(knnProb + <usize>((i * k + m) << 2)) * inv2N;
      addSymEdge(i, j, pij, maxEdgesPerRow, rowCounts, tempCol, tempVal);
      addSymEdge(j, i, pij, maxEdgesPerRow, rowCounts, tempCol, tempVal);
    }
  }

  let totalEdges: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    totalEdges += load<i32>(rowCounts + <usize>(i << 2));
  }

  const rowPtr = arenaAllocI32(n + 1);
  const colIdx = arenaAllocI32(totalEdges);
  const pVal = arenaAllocF32(totalEdges);

  let cursor: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    store<i32>(rowPtr + <usize>(i << 2), cursor);
    const cnt = load<i32>(rowCounts + <usize>(i << 2));
    const srcBase = i * maxEdgesPerRow;
    for (let e: i32 = 0; e < cnt; e++) {
      store<i32>(colIdx + <usize>(cursor << 2), load<i32>(tempCol + <usize>((srcBase + e) << 2)));
      store<f32>(pVal + <usize>(cursor << 2), load<f32>(tempVal + <usize>((srcBase + e) << 2)));
      cursor++;
    }
  }
  store<i32>(rowPtr + <usize>(n << 2), cursor);

  return new SymGraphCSR(n, totalEdges, rowPtr, colIdx, pVal, totalPerpErr / <f32>n);
}

function addSymEdge(
  u: i32,
  v: i32,
  w: f32,
  stride: i32,
  rowCounts: usize,
  tempCol: usize,
  tempVal: usize
): void {
  const cntPtr = rowCounts + <usize>(u << 2);
  const cnt = load<i32>(cntPtr);
  const base = u * stride;
  for (let e: i32 = 0; e < cnt; e++) {
    if (load<i32>(tempCol + <usize>((base + e) << 2)) == v) {
      const vp = tempVal + <usize>((base + e) << 2);
      store<f32>(vp, load<f32>(vp) + w);
      return;
    }
  }
  if (cnt < stride) {
    store<i32>(tempCol + <usize>((base + cnt) << 2), v);
    store<f32>(tempVal + <usize>((base + cnt) << 2), w);
    store<i32>(cntPtr, cnt + 1);
  }
}
