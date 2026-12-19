// Classical Ruge-Stueben Direct/Standard Prolongation (P) and Galerkin RAP Construction

import {
  arenaAllocF64,
  arenaAllocI32,
  arenaMark,
  arenaRewind,
  fillI32,
  zeroI32
} from "./arena";
import {
  CF_COARSE,
  CF_FINE,
  lastCF,
  lastCoarseMap,
  lastNCoarse,
  lastSCi,
  lastSRp
} from "./coarsen";
import {
  csrAlloc,
  csrColIdx,
  csrExtractDiag,
  csrRowPtr,
  csrRows,
  csrSetNnz,
  csrSpGEMM,
  csrTranspose,
  csrVal
} from "./csr";

// Build Classical Ruge-Stueben Prolongation operator P (n x nCoarse)
// For C-point i: P[i, coarseMap[i]] = 1.0
// For F-point i: distributes strong F-neighbor couplings across common strong C-neighbors
//                and lumps weak connections onto the modified diagonal.
export function buildRSProlongation(aId: i32): i32 {
  const n = csrRows(aId);
  const nCoarse = lastNCoarse;
  const aRp = csrRowPtr(aId);
  const aCi = csrColIdx(aId);
  const aVl = csrVal(aId);
  const sRp = lastSRp;
  const sCi = lastSCi;
  const cf = lastCF;
  const coarseMap = lastCoarseMap;

  // Phase 1: Count exact P nonzeros per row
  let totalPnnz: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    if (load<u8>(cf + (<usize>i)) == CF_COARSE) {
      totalPnnz += 1;
    } else {
      const sStart = load<i32>(sRp + ((<usize>i) << 2));
      const sEnd = load<i32>(sRp + ((<usize>(i + 1)) << 2));
      for (let p: i32 = sStart; p < sEnd; p++) {
        const k = load<i32>(sCi + ((<usize>p) << 2));
        if (load<u8>(cf + (<usize>k)) == CF_COARSE) {
          totalPnnz += 1;
        }
      }
    }
  }

  const pId = csrAlloc(n, nCoarse, totalPnnz);
  const pRp = csrRowPtr(pId);
  const pCi = csrColIdx(pId);
  const pVl = csrVal(pId);

  // Scratch arrays for interpolation assembly
  const mark = arenaMark();
  const strongMark = arenaAllocI32(n); // 1 = strong C, 2 = strong F (stamped per row)
  const strongStamp = arenaAllocI32(n);
  const cPosInRow = arenaAllocI32(n);
  const cNodes = arenaAllocI32(n);
  const weights = arenaAllocF64(n);
  zeroI32(strongStamp, n);
  fillI32(cPosInRow, n, -1);

  let writePos: i32 = 0;
  store<i32>(pRp, 0);

  for (let i: i32 = 0; i < n; i++) {
    if (load<u8>(cf + (<usize>i)) == CF_COARSE) {
      store<i32>(pCi + ((<usize>writePos) << 2), load<i32>(coarseMap + ((<usize>i) << 2)));
      store<f64>(pVl + ((<usize>writePos) << 3), 1.0);
      writePos++;
      store<i32>(pRp + ((<usize>(i + 1)) << 2), writePos);
      continue;
    }

    const stamp = i + 1;
    const sStart = load<i32>(sRp + ((<usize>i) << 2));
    const sEnd = load<i32>(sRp + ((<usize>(i + 1)) << 2));
    let nc: i32 = 0;

    // Partition strong neighbors into C_i (strong C) and F^s_i (strong F)
    for (let p: i32 = sStart; p < sEnd; p++) {
      const k = load<i32>(sCi + ((<usize>p) << 2));
      store<i32>(strongStamp + ((<usize>k) << 2), stamp);
      if (load<u8>(cf + (<usize>k)) == CF_COARSE) {
        store<i32>(strongMark + ((<usize>k) << 2), 1);
        store<i32>(cPosInRow + ((<usize>k) << 2), nc);
        store<i32>(cNodes + ((<usize>nc) << 2), k);
        store<f64>(weights + ((<usize>nc) << 3), 0.0);
        nc++;
      } else {
        store<i32>(strongMark + ((<usize>k) << 2), 2);
      }
    }

    if (nc == 0) {
      store<i32>(pRp + ((<usize>(i + 1)) << 2), writePos);
      continue;
    }

    // Scan row i of A: accumulate diagonal + weak couplings into diagMod,
    // record direct strong-C couplings, and distribute strong-F couplings across C_i
    const aStart = load<i32>(aRp + ((<usize>i) << 2));
    const aEnd = load<i32>(aRp + ((<usize>(i + 1)) << 2));
    let diagOrig: f64 = 0.0;
    let diagMod: f64 = 0.0;

    for (let p: i32 = aStart; p < aEnd; p++) {
      const j = load<i32>(aCi + ((<usize>p) << 2));
      const aij = load<f64>(aVl + ((<usize>p) << 3));

      if (j == i) {
        diagOrig = aij;
        diagMod += aij;
      } else if (load<i32>(strongStamp + ((<usize>j) << 2)) == stamp) {
        const kind = load<i32>(strongMark + ((<usize>j) << 2));
        if (kind == 1) {
          // Strong C-neighbor k in C_i
          const idx = load<i32>(cPosInRow + ((<usize>j) << 2));
          const wSlot = weights + ((<usize>idx) << 3);
          store<f64>(wSlot, load<f64>(wSlot) + aij);
        } else {
          // Strong F-neighbor m in F^s_i: distribute a_im proportionally over common C_i
          const mStart = load<i32>(aRp + ((<usize>j) << 2));
          const mEnd = load<i32>(aRp + ((<usize>(j + 1)) << 2));
          let denomNeg: f64 = 0.0;
          let denomAll: f64 = 0.0;
          for (let q: i32 = mStart; q < mEnd; q++) {
            const l = load<i32>(aCi + ((<usize>q) << 2));
            if (load<i32>(strongStamp + ((<usize>l) << 2)) == stamp && load<i32>(strongMark + ((<usize>l) << 2)) == 1) {
              const aml = load<f64>(aVl + ((<usize>q) << 3));
              denomAll += aml;
              if (aml < 0.0) denomNeg += aml;
            }
          }
          const useNegOnly = denomNeg < -1.0e-15;
          const denom = useNegOnly ? denomNeg : denomAll;
          if (Math.abs(denom) > 1.0e-15) {
            const scale = aij / denom;
            for (let q: i32 = mStart; q < mEnd; q++) {
              const l = load<i32>(aCi + ((<usize>q) << 2));
              if (load<i32>(strongStamp + ((<usize>l) << 2)) == stamp && load<i32>(strongMark + ((<usize>l) << 2)) == 1) {
                const aml = load<f64>(aVl + ((<usize>q) << 3));
                if (!useNegOnly || aml < 0.0) {
                  const idx = load<i32>(cPosInRow + ((<usize>l) << 2));
                  const wSlot = weights + ((<usize>idx) << 3);
                  store<f64>(wSlot, load<f64>(wSlot) + scale * aml);
                }
              }
            }
          } else {
            // Fallback: lump onto modified diagonal to avoid division by zero
            diagMod += aij;
          }
        }
      } else {
        // Weak connection: lump onto modified diagonal
        diagMod += aij;
      }
    }

    if (Math.abs(diagMod) < 1.0e-15) {
      diagMod = Math.abs(diagOrig) > 1.0e-15 ? diagOrig : 1.0;
    }
    const negInvDiag = -1.0 / diagMod;

    // Emit sorted coarse columns for row i of P
    // Insertion sort cNodes by coarseMap[node] (typically nc <= 6)
    for (let a: i32 = 1; a < nc; a++) {
      const nodeKey = load<i32>(cNodes + ((<usize>a) << 2));
      const cKey = load<i32>(coarseMap + ((<usize>nodeKey) << 2));
      const wKey = load<f64>(weights + ((<usize>a) << 3));
      let b = a - 1;
      while (b >= 0 && load<i32>(coarseMap + ((<usize>load<i32>(cNodes + ((<usize>b) << 2))) << 2)) > cKey) {
        store<i32>(cNodes + ((<usize>(b + 1)) << 2), load<i32>(cNodes + ((<usize>b) << 2)));
        store<f64>(weights + ((<usize>(b + 1)) << 3), load<f64>(weights + ((<usize>b) << 3)));
        b--;
      }
      store<i32>(cNodes + ((<usize>(b + 1)) << 2), nodeKey);
      store<f64>(weights + ((<usize>(b + 1)) << 3), wKey);
    }

    for (let t: i32 = 0; t < nc; t++) {
      const node = load<i32>(cNodes + ((<usize>t) << 2));
      const col = load<i32>(coarseMap + ((<usize>node) << 2));
      const w = load<f64>(weights + ((<usize>t) << 3)) * negInvDiag;
      store<i32>(pCi + ((<usize>writePos) << 2), col);
      store<f64>(pVl + ((<usize>writePos) << 3), w);
      writePos++;
    }
    store<i32>(pRp + ((<usize>(i + 1)) << 2), writePos);
  }

  csrSetNnz(pId, writePos);
  arenaRewind(mark);
  return pId;
}

// Compute Galerkin coarse operator A_c = R * A * P where R = P^T
export function buildGalerkinRAP(aId: i32, pId: i32, rId: i32): i32 {
  const apId = csrSpGEMM(aId, pId, 0.0);
  const acId = csrSpGEMM(rId, apId, 1.0e-14);
  csrExtractDiag(acId);
  return acId;
}

// Convenience wrapper: build P, R = P^T, and Galerkin Ac = R * A * P
export let lastPId: i32 = -1;
export let lastRId: i32 = -1;
export let lastAcId: i32 = -1;

export function buildTransferAndCoarseOp(aId: i32): i32 {
  const pId = buildRSProlongation(aId);
  const rId = csrTranspose(pId);
  const acId = buildGalerkinRAP(aId, pId, rId);
  lastPId = pId;
  lastRId = rId;
  lastAcId = acId;
  return acId;
}
