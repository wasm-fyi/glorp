import { getDist } from "./metrics";

export const MAX_K: i32 = 16;

// Static FastPAM workspace buffers
const PTR_MEDOIDS: usize = memory.data(16 * 4);
const PTR_IS_MED: usize = memory.data(200);
const PTR_NEAREST: usize = memory.data(200 * 4);
const PTR_SECOND: usize = memory.data(200 * 4);
const PTR_D1: usize = memory.data(200 * 8);
const PTR_D2: usize = memory.data(200 * 8);
const PTR_REMOVAL_LOSS: usize = memory.data(16 * 8);
const PTR_DELTA_TD: usize = memory.data(16 * 8);
const PTR_SUBSET: usize = memory.data(200 * 4);
const PTR_STATS_F64: usize = memory.data(16); // [0]=initialTD, [1]=finalTD
const PTR_STATS_I32: usize = memory.data(8);  // [0]=swaps, [1]=passes

@inline
export function getMedoid(m: i32): i32 {
  return load<i32>(PTR_MEDOIDS + (<usize>m << 2));
}

@inline
export function setMedoid(m: i32, pt: i32): void {
  store<i32>(PTR_MEDOIDS + (<usize>m << 2), pt);
}

@inline
export function getNearest(j: i32): i32 {
  return load<i32>(PTR_NEAREST + (<usize>j << 2));
}

@inline
export function getSubsetIdx(pos: i32): i32 {
  return load<i32>(PTR_SUBSET + (<usize>pos << 2));
}

@inline
export function setSubsetIdx(pos: i32, val: i32): void {
  store<i32>(PTR_SUBSET + (<usize>pos << 2), val);
}

@inline
export function statsInitialTD(): f64 { return load<f64>(PTR_STATS_F64); }
@inline
export function statsFinalTD(): f64 { return load<f64>(PTR_STATS_F64 + 8); }
@inline
export function statsSwaps(): i32 { return load<i32>(PTR_STATS_I32); }
@inline
export function statsPasses(): i32 { return load<i32>(PTR_STATS_I32 + 4); }

/**
 * Recomputes nearest & second-nearest medoids, d1, d2, and per-medoid removal loss
 * over the active subset of `subLen` points (referencing full matrix stride `fullN`).
 */
export function updateNearestCache(subLen: i32, k: i32, fullN: i32): f64 {
  for (let i: i32 = 0; i < fullN; i++) {
    store<u8>(PTR_IS_MED + <usize>i, 0);
  }
  for (let m: i32 = 0; m < k; m++) {
    store<u8>(PTR_IS_MED + <usize>getMedoid(m), 1);
    store<f64>(PTR_REMOVAL_LOSS + (<usize>m << 3), 0.0);
  }

  let totalTD: f64 = 0.0;
  for (let s: i32 = 0; s < subLen; s++) {
    const j = getSubsetIdx(s);
    let bestM: i32 = 0;
    let bestD: f64 = 1.0e300;
    let secM: i32 = 0;
    let secD: f64 = 1.0e300;

    for (let m: i32 = 0; m < k; m++) {
      const d = getDist(j, getMedoid(m), fullN);
      if (d < bestD) {
        secD = bestD;
        secM = bestM;
        bestD = d;
        bestM = m;
      } else if (d < secD) {
        secD = d;
        secM = m;
      }
    }

    store<i32>(PTR_NEAREST + (<usize>j << 2), bestM);
    store<i32>(PTR_SECOND + (<usize>j << 2), secM);
    store<f64>(PTR_D1 + (<usize>j << 3), bestD);
    store<f64>(PTR_D2 + (<usize>j << 3), secD);
    totalTD += bestD;

    const prevLoss = load<f64>(PTR_REMOVAL_LOSS + (<usize>bestM << 3));
    store<f64>(PTR_REMOVAL_LOSS + (<usize>bestM << 3), prevLoss + (secD - bestD));
  }

  return totalTD;
}

/**
 * PAM BUILD greedy initialization over the active subset.
 */
export function pamBuild(subLen: i32, k: i32, fullN: i32): void {
  let bestFirst: i32 = getSubsetIdx(0);
  let bestSum: f64 = 1.0e300;
  for (let a: i32 = 0; a < subLen; a++) {
    const cand = getSubsetIdx(a);
    let s: f64 = 0.0;
    for (let b: i32 = 0; b < subLen; b++) {
      s += getDist(cand, getSubsetIdx(b), fullN);
    }
    if (s < bestSum) {
      bestSum = s;
      bestFirst = cand;
    }
  }
  setMedoid(0, bestFirst);

  for (let s: i32 = 0; s < subLen; s++) {
    const j = getSubsetIdx(s);
    store<f64>(PTR_D1 + (<usize>j << 3), getDist(j, bestFirst, fullN));
  }

  for (let m: i32 = 1; m < k; m++) {
    let bestCand: i32 = -1;
    let bestGain: f64 = -1.0;
    for (let a: i32 = 0; a < subLen; a++) {
      const cand = getSubsetIdx(a);
      let already: bool = false;
      for (let prev: i32 = 0; prev < m; prev++) {
        if (getMedoid(prev) == cand) {
          already = true;
          break;
        }
      }
      if (already) continue;

      let gain: f64 = 0.0;
      for (let b: i32 = 0; b < subLen; b++) {
        const j = getSubsetIdx(b);
        const curD = load<f64>(PTR_D1 + (<usize>j << 3));
        const d = getDist(j, cand, fullN);
        if (d < curD) {
          gain += curD - d;
        }
      }
      if (gain > bestGain) {
        bestGain = gain;
        bestCand = cand;
      }
    }

    if (bestCand < 0) bestCand = getSubsetIdx(m % subLen);
    setMedoid(m, bestCand);
    for (let b: i32 = 0; b < subLen; b++) {
      const j = getSubsetIdx(b);
      const curD = load<f64>(PTR_D1 + (<usize>j << 3));
      const d = getDist(j, bestCand, fullN);
      if (d < curD) {
        store<f64>(PTR_D1 + (<usize>j << 3), d);
      }
    }
  }
}

/**
 * Evaluates swap delta for every medoid m in [0..k) simultaneously when inserting
 * candidate non-medoid `cand` in a single O(subLen) pass (Schubert & Rousseeuw FastPAM1).
 */
export function evalCandidateSwapDeltas(cand: i32, subLen: i32, k: i32, fullN: i32): void {
  for (let m: i32 = 0; m < k; m++) {
    store<f64>(PTR_DELTA_TD + (<usize>m << 3), load<f64>(PTR_REMOVAL_LOSS + (<usize>m << 3)));
  }

  let deltaAll: f64 = 0.0;
  for (let s: i32 = 0; s < subLen; s++) {
    const j = getSubsetIdx(s);
    const d_jo = getDist(j, cand, fullN);
    const d1 = load<f64>(PTR_D1 + (<usize>j << 3));
    const d2 = load<f64>(PTR_D2 + (<usize>j << 3));
    const nm = load<i32>(PTR_NEAREST + (<usize>j << 2));

    if (d_jo < d1) {
      deltaAll += d_jo - d1;
      const cur = load<f64>(PTR_DELTA_TD + (<usize>nm << 3));
      store<f64>(PTR_DELTA_TD + (<usize>nm << 3), cur + (d1 - d2));
    } else if (d_jo < d2) {
      const cur = load<f64>(PTR_DELTA_TD + (<usize>nm << 3));
      store<f64>(PTR_DELTA_TD + (<usize>nm << 3), cur + (d_jo - d2));
    }
  }

  for (let m: i32 = 0; m < k; m++) {
    const cur = load<f64>(PTR_DELTA_TD + (<usize>m << 3));
    store<f64>(PTR_DELTA_TD + (<usize>m << 3), cur + deltaAll);
  }
}

@inline
export function getDeltaTD(m: i32): f64 {
  return load<f64>(PTR_DELTA_TD + (<usize>m << 3));
}

/**
 * Runs Schubert-Rousseeuw FastPAM1 eager swap optimization on the active subset.
 */
export function runFastPamSwap(subLen: i32, k: i32, fullN: i32, maxPasses: i32): void {
  let curTD = updateNearestCache(subLen, k, fullN);
  store<f64>(PTR_STATS_F64, curTD);
  let swaps: i32 = 0;
  let passes: i32 = 0;

  for (let pass: i32 = 0; pass < maxPasses; pass++) {
    passes += 1;
    let swappedInPass: bool = false;

    for (let s: i32 = 0; s < subLen; s++) {
      const cand = getSubsetIdx(s);
      if (load<u8>(PTR_IS_MED + <usize>cand) != 0) continue;

      evalCandidateSwapDeltas(cand, subLen, k, fullN);

      let bestM: i32 = -1;
      let bestDelta: f64 = -1.0e-9;
      for (let m: i32 = 0; m < k; m++) {
        const d = getDeltaTD(m);
        if (d < bestDelta) {
          bestDelta = d;
          bestM = m;
        }
      }

      if (bestM >= 0) {
        setMedoid(bestM, cand);
        curTD = updateNearestCache(subLen, k, fullN);
        swaps += 1;
        swappedInPass = true;
      }
    }

    if (!swappedInPass) break;
  }

  store<f64>(PTR_STATS_F64 + 8, curTD);
  store<i32>(PTR_STATS_I32, swaps);
  store<i32>(PTR_STATS_I32 + 4, passes);
}
