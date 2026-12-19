import { A_COLIDX, A_ROWPTR, A_VALUES, VEC_B, vecDotRelaxed } from "./arena";

function splitmix64(state: u64): u64 {
  const z0 = state + 0x9E3779B97F4A7C15;
  let z = (z0 ^ (z0 >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

/**
 * Generates a 2D anisotropic convection-diffusion-reaction 9-point PDE matrix
 * on a `nx * ny` grid in sorted CSR format, plus deterministic RHS vector `b`.
 * Returns `n = nx * ny`.
 */
export function buildConvectionDiffusionCSR(
  nx: i32,
  ny: i32,
  peclet: f64,
  aniso: f64,
  seed: u64
): i32 {
  const n = nx * ny;
  let nnz: i32 = 0;
  let rng = seed;

  store<i32>(A_ROWPTR, 0);

  for (let iy: i32 = 0; iy < ny; iy++) {
    const fy = <f64>iy / <f64>(ny - 1);
    for (let ix: i32 = 0; ix < nx; ix++) {
      const fx = <f64>ix / <f64>(nx - 1);
      const row = iy * nx + ix;

      // Spatially varying advection velocity field (vortex)
      const vx = peclet * (0.5 - fy);
      const vy = peclet * (fx - 0.5);

      const diffX = 1.0 + 0.35 * Math.sin(3.141592653589793 * fx);
      const diffY = aniso * (1.0 + 0.35 * Math.cos(3.141592653589793 * fy));
      const skew = 0.14 * (diffX + diffY);

      const cSW = (ix > 0 && iy > 0) ? -0.5 * skew : 0.0;
      const cS = (iy > 0) ? (-diffY - Math.max(vy, 0.0) + 0.25 * skew) : 0.0;
      const cSE = (ix + 1 < nx && iy > 0) ? 0.25 * skew : 0.0;
      const cW = (ix > 0) ? (-diffX - Math.max(vx, 0.0) + 0.25 * skew) : 0.0;
      const cE = (ix + 1 < nx) ? (-diffX + Math.min(vx, 0.0) + 0.25 * skew) : 0.0;
      const cNW = (ix > 0 && iy + 1 < ny) ? 0.25 * skew : 0.0;
      const cN = (iy + 1 < ny) ? (-diffY + Math.min(vy, 0.0) + 0.25 * skew) : 0.0;
      const cNE = (ix + 1 < nx && iy + 1 < ny) ? -0.5 * skew : 0.0;

      const reaction = 0.18 + 0.08 * Math.sin(4.0 * fx + 3.0 * fy);
      const cC =
        2.0 * (diffX + diffY) +
        Math.abs(vx) +
        Math.abs(vy) +
        reaction;

      // Emit columns strictly in ascending index order for CSR validity
      if (ix > 0 && iy > 0) {
        store<i32>(A_COLIDX + <usize>(nnz << 2), row - nx - 1);
        store<f64>(A_VALUES + <usize>(nnz << 3), cSW);
        nnz++;
      }
      if (iy > 0) {
        store<i32>(A_COLIDX + <usize>(nnz << 2), row - nx);
        store<f64>(A_VALUES + <usize>(nnz << 3), cS);
        nnz++;
      }
      if (ix + 1 < nx && iy > 0) {
        store<i32>(A_COLIDX + <usize>(nnz << 2), row - nx + 1);
        store<f64>(A_VALUES + <usize>(nnz << 3), cSE);
        nnz++;
      }
      if (ix > 0) {
        store<i32>(A_COLIDX + <usize>(nnz << 2), row - 1);
        store<f64>(A_VALUES + <usize>(nnz << 3), cW);
        nnz++;
      }

      // Diagonal entry
      store<i32>(A_COLIDX + <usize>(nnz << 2), row);
      store<f64>(A_VALUES + <usize>(nnz << 3), cC);
      nnz++;

      if (ix + 1 < nx) {
        store<i32>(A_COLIDX + <usize>(nnz << 2), row + 1);
        store<f64>(A_VALUES + <usize>(nnz << 3), cE);
        nnz++;
      }
      if (ix > 0 && iy + 1 < ny) {
        store<i32>(A_COLIDX + <usize>(nnz << 2), row + nx - 1);
        store<f64>(A_VALUES + <usize>(nnz << 3), cNW);
        nnz++;
      }
      if (iy + 1 < ny) {
        store<i32>(A_COLIDX + <usize>(nnz << 2), row + nx);
        store<f64>(A_VALUES + <usize>(nnz << 3), cN);
        nnz++;
      }
      if (ix + 1 < nx && iy + 1 < ny) {
        store<i32>(A_COLIDX + <usize>(nnz << 2), row + nx + 1);
        store<f64>(A_VALUES + <usize>(nnz << 3), cNE);
        nnz++;
      }

      store<i32>(A_ROWPTR + <usize>((row + 1) << 2), nnz);

      rng = splitmix64(rng);
      const u = <f64>(rng >> 11) * (1.0 / 9007199254740992.0);
      const rhs = Math.sin(6.283185307179586 * fx) * Math.cos(3.141592653589793 * fy) + 0.25 * (u - 0.5);
      store<f64>(VEC_B + <usize>(row << 3), rhs);
    }
  }

  return n;
}

/**
 * Sparse matrix-vector multiply y = A * x on CSR storage.
 */
export function csrSpmv(n: i32, xPtr: usize, yPtr: usize): void {
  for (let i: i32 = 0; i < n; i++) {
    const start = load<i32>(A_ROWPTR + <usize>(i << 2));
    const end = load<i32>(A_ROWPTR + <usize>((i + 1) << 2));
    let sum: f64 = 0.0;
    for (let k: i32 = start; k < end; k++) {
      const col = load<i32>(A_COLIDX + <usize>(k << 2));
      sum += load<f64>(A_VALUES + <usize>(k << 3)) * load<f64>(xPtr + <usize>(col << 3));
    }
    store<f64>(yPtr + <usize>(i << 3), sum);
  }
}

export function computeRelativeResidual(n: i32, xPtr: usize, bPtr: usize, tmpPtr: usize): f64 {
  csrSpmv(n, xPtr, tmpPtr);
  let errSq: f64 = 0.0;
  for (let i: i32 = 0; i < n; i++) {
    const d = load<f64>(bPtr + <usize>(i << 3)) - load<f64>(tmpPtr + <usize>(i << 3));
    errSq += d * d;
  }
  const bNorm = Math.sqrt(vecDotRelaxed(bPtr, bPtr, n));
  return Math.sqrt(errSq) / (bNorm > 1e-24 ? bNorm : 1.0);
}
