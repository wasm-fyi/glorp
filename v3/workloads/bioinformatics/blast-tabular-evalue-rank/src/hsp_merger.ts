import { BlastStore, kaEvalHsp, kaEvalueLog10Q, MAX_PROTS } from "./blast_types";

function compareHsp(store: BlastStore, a: i32, b: i32): i32 {
  const d = store.hspDir[a] - store.hspDir[b];
  if (d != 0) return d;
  const q = store.hspQ[a] - store.hspQ[b];
  if (q != 0) return q;
  const s = store.hspS[a] - store.hspS[b];
  if (s != 0) return s;
  return store.hspQStart[a] - store.hspQStart[b];
}

// Sort HSP indices by (dir, q, s, qStart) using bottom-up merge/insertion sort
function sortHspIndices(store: BlastStore, order: StaticArray<i32>, n: i32): void {
  for (let i = 1; i < n; i++) {
    const key = order[i];
    let j = i - 1;
    while (j >= 0 && compareHsp(store, order[j], key) > 0) {
      order[j + 1] = order[j];
      j--;
    }
    order[j + 1] = key;
  }
}

export function aggregateAndFilterHsps(
  store: BlastStore,
  order: StaticArray<i32>
): void {
  const n = store.hspCount;
  for (let i = 0; i < n; i++) {
    order[i] = i;
  }
  sortHspIndices(store, order, n);

  let i = 0;
  while (i < n) {
    const first = order[i];
    const dir = store.hspDir[first];
    const q = store.hspQ[first];
    const s = store.hspS[first];

    let grpEnd = i + 1;
    while (grpEnd < n) {
      const idx = order[grpEnd];
      if (store.hspDir[idx] != dir || store.hspQ[idx] != q || store.hspS[idx] != s) {
        break;
      }
      grpEnd++;
    }

    // Merge overlapping/adjacent collinear HSPs for this (dir, q, s)
    let curQS = store.hspQStart[first];
    let curQE = store.hspQEnd[first];
    let curSS = store.hspSStart[first];
    let curSE = store.hspSEnd[first];
    let bestBits = store.hspBits[first];
    let totalCovBp = curQE - curQS + 1;
    let totalPidWeighted = store.hspPident[first] * f64(totalCovBp);

    let chainBits = bestBits;
    let bestChainBits = bestBits;
    let bestChainSpan = totalCovBp;
    let bestChainPidW = totalPidWeighted;

    for (let k = i + 1; k < grpEnd; k++) {
      const idx = order[k];
      const qs = store.hspQStart[idx];
      const qe = store.hspQEnd[idx];
      const ss = store.hspSStart[idx];
      const se = store.hspSEnd[idx];
      const bits = store.hspBits[idx];
      const pid = store.hspPident[idx];
      const hspLen = qe - qs + 1;

      const qGap = qs - curQE;
      const sGap = ss - curSE;
      const isCollinear = qGap <= 48 && sGap <= 48 && ss >= curSS - 32 && se > curSE - 24;

      if (isCollinear) {
        const qOverlap = curQE >= qs ? curQE - qs + 1 : 0;
        const nonOvlFrac = hspLen > 0 ? f64(hspLen - qOverlap) / f64(hspLen) : 0.0;
        const clampedFrac = nonOvlFrac > 0.0 ? nonOvlFrac : 0.0;
        chainBits += bits * clampedFrac;
        if (qe > curQE) {
          const addedBp = qe - curQE;
          totalCovBp += addedBp;
          totalPidWeighted += pid * f64(addedBp);
          curQE = qe;
        }
        if (se > curSE) curSE = se;
        if (chainBits > bestChainBits) {
          bestChainBits = chainBits;
          bestChainSpan = totalCovBp;
          bestChainPidW = totalPidWeighted;
        }
      } else {
        // Start a disjoint chain if non-collinear (e.g. inverted domain)
        curQS = qs;
        curQE = qe;
        curSS = ss;
        curSE = se;
        chainBits = bits;
        totalCovBp = hspLen;
        totalPidWeighted = pid * f64(hspLen);
        if (chainBits > bestChainBits) {
          bestChainBits = chainBits;
          bestChainSpan = totalCovBp;
          bestChainPidW = totalPidWeighted;
        }
      }
    }

    const qlen = dir == 0 ? store.protLenA[q] : store.protLenB[q];
    const qcov = qlen > 0 ? f64(bestChainSpan) / f64(qlen) : 0.0;
    const meanPid = bestChainSpan > 0 ? bestChainPidW / f64(bestChainSpan) : 0.0;
    const adjScore = kaEvalHsp(bestChainBits, qcov, meanPid);

    if (adjScore > 0.0) {
      const pidx = store.pairCount;
      const elog = kaEvalueLog10Q(bestChainBits);
      if (elog <= -50) { // E <= 1e-5
        store.pairDir[pidx] = dir;
        store.pairQ[pidx] = q;
        store.pairS[pidx] = s;
        store.pairBits[pidx] = bestChainBits;
        store.pairAdjScore[pidx] = adjScore;
        store.pairQcov[pidx] = qcov;
        store.pairPident[pidx] = meanPid;
        store.pairElog10Q[pidx] = elog;
        store.pairCount = pidx + 1;
      }
    }

    i = grpEnd;
  }

  // Rank best hit per query in A->B and B->A
  for (let p = 0; p < store.pairCount; p++) {
    const dir = store.pairDir[p];
    const q = store.pairQ[p];
    const s = store.pairS[p];
    const bits = store.pairBits[p];
    const elog = store.pairElog10Q[p];

    if (dir == 0) {
      const prevBits = store.bestABBits[q];
      if (bits > prevBits || (bits == prevBits && (elog < store.bestABElog10[q] || s < store.bestAB[q]))) {
        store.bestAB[q] = s;
        store.bestABBits[q] = bits;
        store.bestABElog10[q] = elog;
      }
    } else {
      const prevBits = store.bestBABits[q];
      if (bits > prevBits || (bits == prevBits && (elog < store.bestBAElog10[q] || s < store.bestBA[q]))) {
        store.bestBA[q] = s;
        store.bestBABits[q] = bits;
        store.bestBAElog10[q] = elog;
      }
    }
  }
}

export function extractRbhChecksum(store: BlastStore, seedDigest: u64): u64 {
  let h = seedDigest;
  let rbhCount: i32 = 0;
  for (let a = 0; a < MAX_PROTS; a++) {
    const b = store.bestAB[a];
    if (b >= 0 && store.bestBA[b] == a) {
      rbhCount++;
      h = (h ^ u64(a * 131 + b)) * 1099511628211;
      h = (h ^ u64(i32(store.bestABBits[a] * 100.0))) * 1099511628211;
      h = (h ^ u64(store.bestABElog10[a] & 0xffff)) * 1099511628211;
    }
  }
  h = (h ^ u64(rbhCount)) * 1099511628211;
  return h;
}
