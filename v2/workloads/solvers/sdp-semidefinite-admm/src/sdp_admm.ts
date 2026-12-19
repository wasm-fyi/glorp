import {
  MAT_C,
  MAT_DIFF,
  MAT_L,
  MAT_STRIDE,
  MAT_TMP,
  MAT_V,
  MAT_W,
  MAT_X,
  MAT_X_HAT,
  MAT_Y,
  MAT_Z,
  MAT_Z_PREV,
  VEC_EIG,
  VEC_R,
  VEC_SPIN,
  matCopy,
  matFrobDiffNormSq,
  matFrobDot,
  matOff,
  matSetIdentity,
  matZero,
} from "./linalg";
import { projectPsdCone } from "./jacobi_eig";

export class SdpResult {
  sdpBound: f64 = 0.0;
  bestCut: f64 = 0.0;
  primRes: f64 = 0.0;
  dualRes: f64 = 0.0;
  iters: i32 = 0;
  diagMaxErr: f64 = 0.0;
}

export function solveMaxCutSdp(n: i32, maxIters: i32, tol: f64): SdpResult {
  const res = new SdpResult();
  const n2 = (n + 1) & ~1;

  // Build Laplacian L = Diag(deg) - W and C = -0.25 * L
  matZero(MAT_L, n);
  matZero(MAT_C, n);
  for (let i: i32 = 0; i < n; i++) {
    let deg: f64 = 0.0;
    for (let j: i32 = 0; j < n; j++) {
      if (i == j) continue;
      const w = load<f64>(MAT_W + matOff(i, j));
      deg += w;
      store<f64>(MAT_L + matOff(i, j), -w);
      store<f64>(MAT_C + matOff(i, j), 0.25 * w);
    }
    store<f64>(MAT_L + matOff(i, i), deg);
    store<f64>(MAT_C + matOff(i, i), -0.25 * deg);
  }

  // Initialize X = I, Z = I, Y = 0
  matSetIdentity(MAT_X, n);
  matSetIdentity(MAT_Z, n);
  matZero(MAT_Y, n);

  let rho: f64 = 1.5;
  const alpha: f64 = 1.5; // over-relaxation

  for (let iter: i32 = 1; iter <= maxIters; iter++) {
    res.iters = iter;
    matCopy(MAT_Z_PREV, MAT_Z, n);

    const invRho = 1.0 / rho;
    const vInvRho = f64x2.splat(invRho);
    const vAlpha = f64x2.splat(alpha);
    const vOneMAlpha = f64x2.splat(1.0 - alpha);

    // 1. X-step: X = Z - (1/rho)*(C + Y), then project diag(X) = 1
    //    and compute X_hat = alpha * X + (1 - alpha) * Z
    for (let r: i32 = 0; r < n; r++) {
      const rowOff = <usize>(r * MAT_STRIDE) << 3;
      for (let c: i32 = 0; c < n2; c += 2) {
        const off = rowOff + (<usize>c << 3);
        const vz = v128.load(MAT_Z + off);
        const vc = v128.load(MAT_C + off);
        const vy = v128.load(MAT_Y + off);
        const vx = f64x2.sub(vz, f64x2.mul(vInvRho, f64x2.add(vc, vy)));
        v128.store(MAT_X + off, vx);
      }
      store<f64>(MAT_X + matOff(r, r), 1.0);
      for (let c: i32 = 0; c < n2; c += 2) {
        const off = rowOff + (<usize>c << 3);
        const vx = v128.load(MAT_X + off);
        const vz = v128.load(MAT_Z + off);
        const vxhat = f64x2.add(f64x2.mul(vAlpha, vx), f64x2.mul(vOneMAlpha, vz));
        v128.store(MAT_X_HAT + off, vxhat);
        // Prepare Z-step input in MAT_TMP: X_hat + (1/rho) * Y
        const vy = v128.load(MAT_Y + off);
        v128.store(MAT_TMP + off, f64x2.add(vxhat, f64x2.mul(vInvRho, vy)));
      }
    }

    // 2. Z-step: spectral projection onto PSD cone S_+^n
    projectPsdCone(MAT_Z, MAT_TMP, n);

    // 3. Dual update: Y = Y + rho * (X_hat - Z)
    const vRho = f64x2.splat(rho);
    for (let r: i32 = 0; r < n; r++) {
      const rowOff = <usize>(r * MAT_STRIDE) << 3;
      for (let c: i32 = 0; c < n2; c += 2) {
        const off = rowOff + (<usize>c << 3);
        const vy = v128.load(MAT_Y + off);
        const vxh = v128.load(MAT_X_HAT + off);
        const vz = v128.load(MAT_Z + off);
        v128.store(MAT_Y + off, f64x2.add(vy, f64x2.mul(vRho, f64x2.sub(vxh, vz))));
      }
    }

    // 4. Residual check & adaptive rho every 10 iterations
    if ((iter % 10) == 0 || iter == maxIters) {
      const rPrim = Math.sqrt(matFrobDiffNormSq(MAT_X, MAT_Z, n));
      const rDual = rho * Math.sqrt(matFrobDiffNormSq(MAT_Z, MAT_Z_PREV, n));
      res.primRes = rPrim;
      res.dualRes = rDual;

      if (rPrim <= tol && rDual <= tol) {
        break;
      }

      if (rPrim > 5.0 * rDual && rho < 50.0) {
        rho *= 1.5;
      } else if (rDual > 5.0 * rPrim && rho > 0.05) {
        rho *= 0.67;
      }
    }
  }

  // Evaluate SDP value using primal feasible projection (rescaling diagonal of Z or using X)
  let maxDiagErr: f64 = 0.0;
  for (let i: i32 = 0; i < n; i++) {
    const d = Math.abs(load<f64>(MAT_Z + matOff(i, i)) - 1.0);
    if (d > maxDiagErr) maxDiagErr = d;
  }
  res.diagMaxErr = maxDiagErr;
  res.sdpBound = 0.25 * matFrobDot(MAT_L, MAT_X, n);

  // Goemans-Williamson hyperplane rounding using Cholesky/spectral factors in MAT_V, VEC_EIG
  projectPsdCone(MAT_DIFF, MAT_Z, n);
  let bestCut: f64 = -1e18;
  let rng: u64 = 0x47575F524F554E44;

  for (let trial: i32 = 0; trial < 24; trial++) {
    // Deterministic hyperplane normal r_k in eigenvector basis
    for (let k: i32 = 0; k < n; k++) {
      rng ^= rng >> 12;
      rng ^= rng << 25;
      rng ^= rng >> 27;
      const u = <f64>(rng * 0x2545F4914F6CDD1D >>> 11) / 9007199254740992.0;
      const lam = load<f64>(VEC_EIG + (<usize>k << 3));
      const scale = lam > 0.0 ? Math.sqrt(lam) : 0.0;
      store<f64>(VEC_R + (<usize>k << 3), scale * (u - 0.5));
    }

    // Spin s_i = sign( sum_k V[k, i] * r_k )
    for (let i: i32 = 0; i < n; i++) {
      let dot: f64 = 0.0;
      for (let k: i32 = 0; k < n; k++) {
        dot += load<f64>(MAT_V + matOff(k, i)) * load<f64>(VEC_R + (<usize>k << 3));
      }
      store<i32>(VEC_SPIN + (<usize>i << 2), dot >= 0.0 ? 1 : -1);
    }

    // Compute cut value = 0.5 * sum_{i < j} w_{ij} (1 - s_i * s_j)
    let cutVal: f64 = 0.0;
    for (let i: i32 = 0; i < n; i++) {
      const si = load<i32>(VEC_SPIN + (<usize>i << 2));
      for (let j: i32 = i + 1; j < n; j++) {
        const sj = load<i32>(VEC_SPIN + (<usize>j << 2));
        if (si != sj) {
          cutVal += load<f64>(MAT_W + matOff(i, j));
        }
      }
    }
    if (cutVal > bestCut) bestCut = cutVal;
  }

  res.bestCut = bestCut;
  return res;
}
