import {
  BAND_PTR,
  COL_OFF_PTR,
  COL_TOP_PTR,
  DIAG_PTR,
  J_BODY_A_PTR,
  J_BODY_B_PTR,
  J_VALS_PTR,
  LAMBDA_PTR,
  MAX_ROWS,
  RHS_PTR,
  ROW_PERM_PTR,
  WORK_DV_PTR,
  bodyF64,
  pivotGuardHinted,
  setBodyF64,
  simdDotRange,
  tailForwardSolve,
} from "./arena";
import { gCounts } from "./scene";

const PERM_RHS_PTR: usize = memory.data(MAX_ROWS * 8);
const ROW_SCRATCH_PTR: usize = memory.data(MAX_ROWS * 8);

/**
 * Direct sparse skyline LDL^T factorization: A = L * D * L^T.
 * Uses branch-hinted pivot regularization (`pivotGuardHinted`) and relaxed-SIMD inner products.
 */
export function factorSkylineLDLT(): i32 {
  const n = gCounts.rows;
  let totalFlops: i32 = 0;

  for (let j: i32 = 0; j < n; j++) {
    const topJ = load<i32>(COL_TOP_PTR + <usize>(j << 2));
    const offJ = load<i32>(COL_OFF_PTR + <usize>(j << 2));
    let dJ = load<f64>(DIAG_PTR + <usize>(j << 3));

    for (let k: i32 = topJ; k < j; k++) {
      const topK = load<i32>(COL_TOP_PTR + <usize>(k << 2));
      const offK = load<i32>(COL_OFF_PTR + <usize>(k << 2));
      const start = topJ > topK ? topJ : topK;

      let lJK = load<f64>(BAND_PTR + <usize>((offJ + (k - topJ)) << 3));
      const len = k - start;
      if (len > 0) {
        // Compute dot product of L[j, start..k-1] * D[start..k-1] * L[k, start..k-1]
        for (let t: i32 = 0; t < len; t++) {
          const sIdx = start + t;
          const dS = load<f64>(DIAG_PTR + <usize>(sIdx << 3));
          const lKS = load<f64>(BAND_PTR + <usize>((offK + (sIdx - topK)) << 3));
          store<f64>(ROW_SCRATCH_PTR + <usize>(t << 3), dS * lKS);
        }
        const jSlice = BAND_PTR + <usize>((offJ + (start - topJ)) << 3);
        lJK -= simdDotRange(jSlice, ROW_SCRATCH_PTR, len);
        totalFlops += len;
      }

      const dK = load<f64>(DIAG_PTR + <usize>(k << 3));
      const lNorm = lJK / dK;
      store<f64>(BAND_PTR + <usize>((offJ + (k - topJ)) << 3), lNorm);
      dJ -= lNorm * lNorm * dK;
    }

    store<f64>(DIAG_PTR + <usize>(j << 3), pivotGuardHinted(dJ, 1e-8));
  }

  return totalFlops;
}

/**
 * Solves L * D * L^T * lambda = rhs using Wasm 3.0 tail-recursive forward solve + diagonal + backward solve.
 */
export function solveSkylineLDLT(): i32 {
  const n = gCounts.rows;
  for (let j: i32 = 0; j < n; j++) {
    const origJ = load<i32>(ROW_PERM_PTR + <usize>(j << 2));
    store<f64>(PERM_RHS_PTR + <usize>(j << 3), load<f64>(RHS_PTR + <usize>(origJ << 3)));
  }

  // Forward solve L * y = b via tail-recursive Wasm 3.0 `return_call`
  const tcTag = tailForwardSolve(COL_TOP_PTR, COL_OFF_PTR, BAND_PTR, PERM_RHS_PTR, n);

  // Diagonal solve D * z = y
  for (let j: i32 = 0; j < n; j++) {
    const y = load<f64>(PERM_RHS_PTR + <usize>(j << 3));
    const d = load<f64>(DIAG_PTR + <usize>(j << 3));
    store<f64>(PERM_RHS_PTR + <usize>(j << 3), y / d);
  }

  // Backward solve L^T * x = z
  for (let j: i32 = n - 1; j >= 0; j--) {
    const xJ = load<f64>(PERM_RHS_PTR + <usize>(j << 3));
    const topJ = load<i32>(COL_TOP_PTR + <usize>(j << 2));
    const offJ = load<i32>(COL_OFF_PTR + <usize>(j << 2));
    for (let k: i32 = topJ; k < j; k++) {
      const lJK = load<f64>(BAND_PTR + <usize>((offJ + (k - topJ)) << 3));
      const curK = load<f64>(PERM_RHS_PTR + <usize>(k << 3));
      store<f64>(PERM_RHS_PTR + <usize>(k << 3), curK - lJK * xJ);
    }
  }

  // Unpermute back into LAMBDA_PTR
  for (let j: i32 = 0; j < n; j++) {
    const origJ = load<i32>(ROW_PERM_PTR + <usize>(j << 2));
    store<f64>(LAMBDA_PTR + <usize>(origJ << 3), load<f64>(PERM_RHS_PTR + <usize>(j << 3)));
  }

  return tcTag;
}

/**
 * Applies gravity + constraint impulses M^-1 * J^T * lambda and integrates positions/orientations.
 */
export function integrateConstrainedStep(dt: f64): f64 {
  const nb = gCounts.bodies;
  const nr = gCounts.rows;

  // Apply gravity to dynamic bodies before constraint impulse
  for (let b: i32 = 0; b < nb; b++) {
    const invM = bodyF64(b, 13);
    if (invM == 0.0) continue;
    setBodyF64(b, 8, bodyF64(b, 8) - 9.81 * dt);
  }

  memory.fill(WORK_DV_PTR, 0, <usize>(nb * 6 * 8));

  // Accumulate generalized constraint impulses Q_c = J^T * lambda
  for (let r: i32 = 0; r < nr; r++) {
    const lam = load<f64>(LAMBDA_PTR + <usize>(r << 3));
    const bA = load<i32>(J_BODY_A_PTR + <usize>(r << 2));
    const bB = load<i32>(J_BODY_B_PTR + <usize>(r << 2));
    const jp = J_VALS_PTR + <usize>((r * 12) << 3);

    const pA = WORK_DV_PTR + <usize>((bA * 6) << 3);
    for (let c: i32 = 0; c < 6; c++) {
      store<f64>(pA + <usize>(c << 3), load<f64>(pA + <usize>(c << 3)) + load<f64>(jp + <usize>(c << 3)) * lam);
    }
    const pB = WORK_DV_PTR + <usize>((bB * 6) << 3);
    for (let c: i32 = 0; c < 6; c++) {
      store<f64>(pB + <usize>(c << 3), load<f64>(pB + <usize>(c << 3)) + load<f64>(jp + <usize>((6 + c) << 3)) * lam);
    }
  }

  let totalKE: f64 = 0.0;
  for (let b: i32 = 0; b < nb; b++) {
    const invM = bodyF64(b, 13);
    if (invM == 0.0) continue;
    const p = WORK_DV_PTR + <usize>((b * 6) << 3);

    const vx = bodyF64(b, 7) + invM * load<f64>(p + 0);
    const vy = bodyF64(b, 8) + invM * load<f64>(p + 8);
    const vz = bodyF64(b, 9) + invM * load<f64>(p + 16);

    const tx = load<f64>(p + 24);
    const ty = load<f64>(p + 32);
    const tz = load<f64>(p + 40);
    const wx = bodyF64(b, 10) + bodyF64(b, 17) * tx + bodyF64(b, 18) * ty + bodyF64(b, 19) * tz;
    const wy = bodyF64(b, 11) + bodyF64(b, 20) * tx + bodyF64(b, 21) * ty + bodyF64(b, 22) * tz;
    const wz = bodyF64(b, 12) + bodyF64(b, 23) * tx + bodyF64(b, 24) * ty + bodyF64(b, 25) * tz;

    // Slight Rayleigh damping for numerical stability
    const damp = 0.998;
    setBodyF64(b, 7, vx * damp);
    setBodyF64(b, 8, vy * damp);
    setBodyF64(b, 9, vz * damp);
    setBodyF64(b, 10, wx * damp);
    setBodyF64(b, 11, wy * damp);
    setBodyF64(b, 12, wz * damp);

    // Semi-implicit Euler position & quaternion integration
    setBodyF64(b, 0, bodyF64(b, 0) + vx * dt);
    setBodyF64(b, 1, bodyF64(b, 1) + vy * dt);
    setBodyF64(b, 2, bodyF64(b, 2) + vz * dt);

    const qx = bodyF64(b, 3);
    const qy = bodyF64(b, 4);
    const qz = bodyF64(b, 5);
    const qw = bodyF64(b, 6);
    const halfDt = 0.5 * dt;
    const nqx = qx + halfDt * (wx * qw + wy * qz - wz * qy);
    const nqy = qy + halfDt * (-wx * qz + wy * qw + wz * qx);
    const nqz = qz + halfDt * (wx * qy - wy * qx + wz * qw);
    const nqw = qw + halfDt * (-wx * qx - wy * qy - wz * qz);
    const invQ = 1.0 / Math.sqrt(nqx * nqx + nqy * nqy + nqz * nqz + nqw * nqw);
    setBodyF64(b, 3, nqx * invQ);
    setBodyF64(b, 4, nqy * invQ);
    setBodyF64(b, 5, nqz * invQ);
    setBodyF64(b, 6, nqw * invQ);

    totalKE += 0.5 * ((vx * vx + vy * vy + vz * vz) / invM + (wx * wx + wy * wy + wz * wz));
  }

  return totalKE;
}
