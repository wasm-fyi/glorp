import { hashDigest, hashUpdateF64, hashUpdateU32, rngNext, rngNextUnit, rngSeed } from "./hash";
import { buildNonEuclideanDissimilarityMatrix, getDist, setDist, MAX_N } from "./metrics";
import {
  evalCandidateSwapDeltas,
  getDeltaTD,
  getMedoid,
  getNearest,
  pamBuild,
  runFastPamSwap,
  setMedoid,
  setSubsetIdx,
  statsFinalTD,
  statsInitialTD,
  statsPasses,
  statsSwaps,
  updateNearestCache,
} from "./fastpam";

const PTR_BEST_MEDOIDS: usize = memory.data(16 * 4);
const PTR_PERM: usize = memory.data(200 * 4);

/**
 * KAT: Verify FastPAM O(N) swap-delta cache exactly equals brute-force TD recomputation
 * across all candidate swaps on a 16-point, K=3 dissimilarity matrix.
 */
function verifyFastPamKat(): bool {
  const n: i32 = 16;
  const k: i32 = 3;
  rngSeed(0xFA57_9A30_CAFE_0001);

  for (let i: i32 = 0; i < n; i++) {
    setSubsetIdx(i, i);
    setDist(i, i, n, 0.0);
    for (let j: i32 = i + 1; j < n; j++) {
      const d = 0.2 + rngNextUnit() * 4.5;
      setDist(i, j, n, d);
      setDist(j, i, n, d);
    }
  }

  setMedoid(0, 1);
  setMedoid(1, 7);
  setMedoid(2, 13);
  const baseTD = updateNearestCache(n, k, n);

  for (let cand: i32 = 0; cand < n; cand++) {
    if (cand == 1 || cand == 7 || cand == 13) continue;
    evalCandidateSwapDeltas(cand, n, k, n);

    for (let m: i32 = 0; m < k; m++) {
      const fastDelta = getDeltaTD(m);
      const saved = getMedoid(m);
      setMedoid(m, cand);

      let bruteTD: f64 = 0.0;
      for (let j: i32 = 0; j < n; j++) {
        let bestD: f64 = 1.0e300;
        for (let mm: i32 = 0; mm < k; mm++) {
          const d = getDist(j, getMedoid(mm), n);
          if (d < bestD) bestD = d;
        }
        bruteTD += bestD;
      }
      setMedoid(m, saved);

      const exactDelta = bruteTD - baseTD;
      if (Math.abs(fastDelta - exactDelta) > 1.0e-10) {
        return false;
      }
    }
  }
  return true;
}

export function benchmark(): u64 {
  if (!verifyFastPamKat()) {
    return 0xDEAD0011;
  }

  const n: i32 = MAX_N; // 200
  const k: i32 = 10;
  buildNonEuclideanDissimilarityMatrix(n, k, 0x9A30_F457_BA7C_2026);

  let h: u64 = 14695981039346656037;
  rngSeed(0xBA7C_4000_1234_5678);

  // Stage 1: Mini-batch FastPAM initialization & refinement over 3 stratified sub-batches (size 96)
  const batchSize: i32 = 96;
  let bestBatchTD: f64 = 1.0e300;

  for (let b: i32 = 0; b < 3; b++) {
    for (let i: i32 = 0; i < n; i++) {
      store<i32>(PTR_PERM + (<usize>i << 2), i);
    }
    for (let i: i32 = 0; i < batchSize; i++) {
      const j = i + <i32>(rngNext() % <u64>(n - i));
      const tmp = load<i32>(PTR_PERM + (<usize>i << 2));
      const swp = load<i32>(PTR_PERM + (<usize>j << 2));
      store<i32>(PTR_PERM + (<usize>i << 2), swp);
      store<i32>(PTR_PERM + (<usize>j << 2), tmp);
      setSubsetIdx(i, swp);
    }

    pamBuild(batchSize, k, n);
    runFastPamSwap(batchSize, k, n, 12);
    h = hashUpdateF64(h, statsInitialTD());
    h = hashUpdateF64(h, statsFinalTD());
    h = hashUpdateU32(h, <u32>statsSwaps());

    for (let i: i32 = 0; i < n; i++) setSubsetIdx(i, i);
    const fullEvalTD = updateNearestCache(n, k, n);
    h = hashUpdateF64(h, fullEvalTD);
    if (fullEvalTD < bestBatchTD) {
      bestBatchTD = fullEvalTD;
      for (let m: i32 = 0; m < k; m++) {
        store<i32>(PTR_BEST_MEDOIDS + (<usize>m << 2), getMedoid(m));
      }
    }
  }

  // Stage 2: Full-dataset FastPAM1 polish starting from best mini-batch medoids
  for (let i: i32 = 0; i < n; i++) setSubsetIdx(i, i);
  for (let m: i32 = 0; m < k; m++) {
    setMedoid(m, load<i32>(PTR_BEST_MEDOIDS + (<usize>m << 2)));
  }

  runFastPamSwap(n, k, n, 16);
  if (statsFinalTD() > statsInitialTD() + 1.0e-9) {
    return 0xDEAD0012;
  }

  h = hashUpdateF64(h, statsInitialTD());
  h = hashUpdateF64(h, statsFinalTD());
  h = hashUpdateU32(h, <u32>statsSwaps());
  h = hashUpdateU32(h, <u32>statsPasses());

  for (let m: i32 = 0; m < k; m++) {
    h = hashUpdateU32(h, <u32>getMedoid(m));
  }
  for (let i: i32 = 0; i < n; i++) {
    h = hashUpdateU32(h, <u32>getNearest(i));
  }

  return hashDigest(h);
}
