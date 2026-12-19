// Stationary iterative relaxation kernels (Weighted Jacobi, Symmetric Gauss-Seidel,
// Red-Black SOR) over 2D/3D Poisson stencil grids and CSR sparse systems.

export const MAX_GRID_2D: i32 = 34; // 32x32 interior + 1 boundary halo per side
export const MAX_NODES_2D: i32 = MAX_GRID_2D * MAX_GRID_2D; // 1156
export const MAX_GRID_3D: i32 = 14; // 12x12x12 interior + 1 boundary halo per side
export const MAX_NODES_3D: i32 = MAX_GRID_3D * MAX_GRID_3D * MAX_GRID_3D; // 2744

export const MAX_CSR_ROWS: i32 = 1024;
export const MAX_CSR_NNZ: i32 = 6144;

export const U2D_PTR: usize = memory.data(MAX_NODES_2D * 8);
export const U2D_NEXT_PTR: usize = memory.data(MAX_NODES_2D * 8);
export const F2D_PTR: usize = memory.data(MAX_NODES_2D * 8);

export const U3D_PTR: usize = memory.data(MAX_NODES_3D * 8);
export const U3D_NEXT_PTR: usize = memory.data(MAX_NODES_3D * 8);
export const F3D_PTR: usize = memory.data(MAX_NODES_3D * 8);

export const CSR_ROWPTR_PTR: usize = memory.data((MAX_CSR_ROWS + 1) * 4);
export const CSR_COLIDX_PTR: usize = memory.data(MAX_CSR_NNZ * 4);
export const CSR_VAL_PTR: usize = memory.data(MAX_CSR_NNZ * 8);
export const CSR_DIAG_PTR: usize = memory.data(MAX_CSR_ROWS * 8);
export const CSR_X_PTR: usize = memory.data(MAX_CSR_ROWS * 8);
export const CSR_XNEXT_PTR: usize = memory.data(MAX_CSR_ROWS * 8);
export const CSR_B_PTR: usize = memory.data(MAX_CSR_ROWS * 8);

@inline
function idx2(i: i32, j: i32, stride: i32): i32 {
  return i * stride + j;
}

@inline
function idx3(i: i32, j: i32, k: i32, ny: i32, nz: i32): i32 {
  return (i * ny + j) * nz + k;
}

@inline
function loadF64(base: usize, idx: i32): f64 {
  return load<f64>(base + (<usize>idx << 3));
}

@inline
function storeF64(base: usize, idx: i32, val: f64): void {
  store<f64>(base + (<usize>idx << 3), val);
}

@inline
function loadI32(base: usize, idx: i32): i32 {
  return load<i32>(base + (<usize>idx << 2));
}

@inline
function storeI32(base: usize, idx: i32, val: i32): void {
  store<i32>(base + (<usize>idx << 2), val);
}

/**
 * Initializes 2D Dirichlet Poisson problem -Laplacian(u) = f on [0,1]^2
 * with exact analytic solution u*(x,y) = sin(pi*x)*sin(pi*y) + 0.25*sin(3*pi*x)*cos(2*pi*y)
 * discretized on an (N+2)x(N+2) grid (N interior points per axis).
 */
export function initPoisson2D(n: i32): void {
  const stride = n + 2;
  const total = stride * stride;
  const h = 1.0 / <f64>(n + 1);
  const h2 = h * h;

  memory.fill(U2D_PTR, 0, <usize>(total << 3));
  memory.fill(U2D_NEXT_PTR, 0, <usize>(total << 3));
  memory.fill(F2D_PTR, 0, <usize>(total << 3));

  for (let i: i32 = 0; i < stride; i++) {
    const x = <f64>i * h;
    for (let j: i32 = 0; j < stride; j++) {
      const y = <f64>j * h;
      const p = idx2(i, j, stride);
      if (i == 0 || j == 0 || i == n + 1 || j == n + 1) {
        // Boundary condition from smooth harmonic + polynomial field
        const bc = 0.15 * x * (1.0 - x) + 0.2 * Math.sin(Math.PI * x) * Math.cos(Math.PI * y);
        storeF64(U2D_PTR, p, bc);
        storeF64(U2D_NEXT_PTR, p, bc);
      } else {
        const rhs =
          (2.0 * Math.PI * Math.PI * Math.sin(Math.PI * x) * Math.sin(Math.PI * y) +
            1.75 * Math.PI * Math.PI * Math.sin(2.0 * Math.PI * x) * Math.sin(Math.PI * y)) *
          h2;
        storeF64(F2D_PTR, p, rhs);
        // Deterministic non-zero initial guess inside domain
        const initVal = 0.05 * Math.sin(3.0 * Math.PI * x) * Math.sin(2.0 * Math.PI * y);
        storeF64(U2D_PTR, p, initVal);
        storeF64(U2D_NEXT_PTR, p, initVal);
      }
    }
  }
}

/**
 * Computes L2 norm of the 2D Poisson residual r = f - A*u on interior points.
 * Uses Wasm 3.0 relaxed-SIMD f64x2 accumulation & laneselect masking.
 */
export function residual2D(n: i32): f64 {
  const stride = n + 2;
  let sumSq = f64x2.splat(0.0);

  for (let i: i32 = 1; i <= n; i++) {
    let j: i32 = 1;
    for (; j + 1 <= n; j += 2) {
      const p = idx2(i, j, stride);
      const uC = v128.load(U2D_PTR + (<usize>p << 3));
      const uL = v128.load(U2D_PTR + (<usize>(p - 1) << 3));
      const uR = v128.load(U2D_PTR + (<usize>(p + 1) << 3));
      const uD = v128.load(U2D_PTR + (<usize>(p - stride) << 3));
      const uU = v128.load(U2D_PTR + (<usize>(p + stride) << 3));
      const fV = v128.load(F2D_PTR + (<usize>p << 3));
      const nbrs = f64x2.add(f64x2.add(uL, uR), f64x2.add(uD, uU));
      const res = f64x2.sub(fV, f64x2.sub(f64x2.mul(f64x2.splat(4.0), uC), nbrs));
      // Wasm 3.0 relaxed_laneselect + relaxed_madd
      const validMask = i64x2.splat(-1);
      const masked = i64x2.relaxed_laneselect(res, f64x2.splat(0.0), validMask);
      sumSq = f64x2.relaxed_madd(masked, masked, sumSq);
    }
    if (j <= n) {
      const p = idx2(i, j, stride);
      const au =
        4.0 * loadF64(U2D_PTR, p) -
        (loadF64(U2D_PTR, p - 1) +
          loadF64(U2D_PTR, p + 1) +
          loadF64(U2D_PTR, p - stride) +
          loadF64(U2D_PTR, p + stride));
      const r = loadF64(F2D_PTR, p) - au;
      sumSq = f64x2.replace_lane(sumSq, 0, f64x2.extract_lane(sumSq, 0) + r * r);
    }
  }
  const total = f64x2.extract_lane(sumSq, 0) + f64x2.extract_lane(sumSq, 1);
  return Math.sqrt(total) / <f64>n;
}

/**
 * Weighted Jacobi sweep on 2D 5-point Poisson grid:
 * u_{k+1} = (1 - omega) * u_k + omega * 0.25 * (f + sum_neighbors(u_k))
 */
export function sweepWeightedJacobi2D(n: i32, omega: f64): void {
  const stride = n + 2;
  const oneMinusOmega = f64x2.splat(1.0 - omega);
  const qOmega = f64x2.splat(0.25 * omega);

  for (let i: i32 = 1; i <= n; i++) {
    let j: i32 = 1;
    for (; j + 1 <= n; j += 2) {
      const p = idx2(i, j, stride);
      const uC = v128.load(U2D_PTR + (<usize>p << 3));
      const uL = v128.load(U2D_PTR + (<usize>(p - 1) << 3));
      const uR = v128.load(U2D_PTR + (<usize>(p + 1) << 3));
      const uD = v128.load(U2D_PTR + (<usize>(p - stride) << 3));
      const uU = v128.load(U2D_PTR + (<usize>(p + stride) << 3));
      const fV = v128.load(F2D_PTR + (<usize>p << 3));
      const sum = f64x2.add(fV, f64x2.add(f64x2.add(uL, uR), f64x2.add(uD, uU)));
      const next = f64x2.add(f64x2.mul(oneMinusOmega, uC), f64x2.mul(qOmega, sum));
      v128.store(U2D_NEXT_PTR + (<usize>p << 3), next);
    }
    if (j <= n) {
      const p = idx2(i, j, stride);
      const gs =
        0.25 *
        (loadF64(F2D_PTR, p) +
          loadF64(U2D_PTR, p - 1) +
          loadF64(U2D_PTR, p + 1) +
          loadF64(U2D_PTR, p - stride) +
          loadF64(U2D_PTR, p + stride));
      storeF64(U2D_NEXT_PTR, p, (1.0 - omega) * loadF64(U2D_PTR, p) + omega * gs);
    }
  }

  const copyBytes = <usize>((stride * stride) << 3);
  memory.copy(U2D_PTR, U2D_NEXT_PTR, copyBytes);
}

/**
 * Symmetric Forward-Backward Gauss-Seidel (SSOR with omega=1) on 2D Poisson grid.
 */
export function sweepForwardBackwardGS2D(n: i32): void {
  const stride = n + 2;
  // Forward lexicographic sweep
  for (let i: i32 = 1; i <= n; i++) {
    for (let j: i32 = 1; j <= n; j++) {
      const p = idx2(i, j, stride);
      const val =
        0.25 *
        (loadF64(F2D_PTR, p) +
          loadF64(U2D_PTR, p - 1) +
          loadF64(U2D_PTR, p + 1) +
          loadF64(U2D_PTR, p - stride) +
          loadF64(U2D_PTR, p + stride));
      storeF64(U2D_PTR, p, val);
    }
  }
  // Backward lexicographic sweep
  for (let i: i32 = n; i >= 1; i--) {
    for (let j: i32 = n; j >= 1; j--) {
      const p = idx2(i, j, stride);
      const val =
        0.25 *
        (loadF64(F2D_PTR, p) +
          loadF64(U2D_PTR, p - 1) +
          loadF64(U2D_PTR, p + 1) +
          loadF64(U2D_PTR, p - stride) +
          loadF64(U2D_PTR, p + stride));
      storeF64(U2D_PTR, p, val);
    }
  }
}

/**
 * Red-Black SOR sweep on 2D 5-point Poisson grid with relaxation parameter omega.
 * Red nodes ((i+j)&1 == 0) depend only on Black nodes and vice-versa, enabling
 * SIMD lane-paired relaxation updates.
 */
export function sweepRedBlackSOR2D(n: i32, omega: f64): void {
  const stride = n + 2;
  const oneMinusOmega = 1.0 - omega;
  const qOmega = 0.25 * omega;

  for (let color: i32 = 0; color < 2; color++) {
    for (let i: i32 = 1; i <= n; i++) {
      let jStart: i32 = 1 + ((i + 1 + color) & 1);
      for (let j: i32 = jStart; j <= n; j += 2) {
        const p = idx2(i, j, stride);
        const nbrSum =
          loadF64(F2D_PTR, p) +
          loadF64(U2D_PTR, p - 1) +
          loadF64(U2D_PTR, p + 1) +
          loadF64(U2D_PTR, p - stride) +
          loadF64(U2D_PTR, p + stride);
        const uNew = oneMinusOmega * loadF64(U2D_PTR, p) + qOmega * nbrSum;
        storeF64(U2D_PTR, p, uNew);
      }
    }
  }
}

/**
 * Initializes 3D Dirichlet Poisson problem -Laplacian(u) = f on [0,1]^3.
 */
export function initPoisson3D(n: i32): void {
  const s = n + 2;
  const total = s * s * s;
  const h = 1.0 / <f64>(n + 1);
  const h2 = h * h;

  memory.fill(U3D_PTR, 0, <usize>(total << 3));
  memory.fill(U3D_NEXT_PTR, 0, <usize>(total << 3));
  memory.fill(F3D_PTR, 0, <usize>(total << 3));

  for (let i: i32 = 0; i < s; i++) {
    const x = <f64>i * h;
    for (let j: i32 = 0; j < s; j++) {
      const y = <f64>j * h;
      for (let k: i32 = 0; k < s; k++) {
        const z = <f64>k * h;
        const p = idx3(i, j, k, s, s);
        if (i == 0 || j == 0 || k == 0 || i == n + 1 || j == n + 1 || k == n + 1) {
          const bc = 0.1 * Math.sin(Math.PI * x) * Math.cos(Math.PI * y) * (0.5 + z);
          storeF64(U3D_PTR, p, bc);
          storeF64(U3D_NEXT_PTR, p, bc);
        } else {
          const rhs =
            3.0 *
            Math.PI *
            Math.PI *
            Math.sin(Math.PI * x) *
            Math.sin(Math.PI * y) *
            Math.sin(Math.PI * z) *
            h2;
          storeF64(F3D_PTR, p, rhs);
          const initVal = 0.04 * x * y * z;
          storeF64(U3D_PTR, p, initVal);
          storeF64(U3D_NEXT_PTR, p, initVal);
        }
      }
    }
  }
}

export function residual3D(n: i32): f64 {
  const s = n + 2;
  const s2 = s * s;
  let sumSq: f64 = 0.0;
  for (let i: i32 = 1; i <= n; i++) {
    for (let j: i32 = 1; j <= n; j++) {
      for (let k: i32 = 1; k <= n; k++) {
        const p = idx3(i, j, k, s, s);
        const au =
          6.0 * loadF64(U3D_PTR, p) -
          (loadF64(U3D_PTR, p - 1) +
            loadF64(U3D_PTR, p + 1) +
            loadF64(U3D_PTR, p - s) +
            loadF64(U3D_PTR, p + s) +
            loadF64(U3D_PTR, p - s2) +
            loadF64(U3D_PTR, p + s2));
        const r = loadF64(F3D_PTR, p) - au;
        sumSq += r * r;
      }
    }
  }
  return Math.sqrt(sumSq) / <f64>(n * n);
}

export function sweepRedBlackSOR3D(n: i32, omega: f64): void {
  const s = n + 2;
  const s2 = s * s;
  const oneMinusOmega = 1.0 - omega;
  const c6 = omega / 6.0;

  for (let color: i32 = 0; color < 2; color++) {
    for (let i: i32 = 1; i <= n; i++) {
      for (let j: i32 = 1; j <= n; j++) {
        let kStart: i32 = 1 + ((i + j + 1 + color) & 1);
        for (let k: i32 = kStart; k <= n; k += 2) {
          const p = idx3(i, j, k, s, s);
          const nbr =
            loadF64(F3D_PTR, p) +
            loadF64(U3D_PTR, p - 1) +
            loadF64(U3D_PTR, p + 1) +
            loadF64(U3D_PTR, p - s) +
            loadF64(U3D_PTR, p + s) +
            loadF64(U3D_PTR, p - s2) +
            loadF64(U3D_PTR, p + s2);
          storeF64(U3D_PTR, p, oneMinusOmega * loadF64(U3D_PTR, p) + c6 * nbr);
        }
      }
    }
  }
}

/**
 * Builds an anisotropic convection-diffusion-reaction 5-point CSR matrix
 * (24x24 = 576 unknowns) with diagonally dominant off-diagonals and solves via
 * CSR damped Jacobi and CSR Gauss-Seidel relaxation buffers.
 */
export function initAnisotropicCSR(nx: i32, ny: i32): i32 {
  const rows = nx * ny;
  let nnz: i32 = 0;
  storeI32(CSR_ROWPTR_PTR, 0, 0);

  for (let iy: i32 = 0; iy < ny; iy++) {
    for (let ix: i32 = 0; ix < nx; ix++) {
      const r = iy * nx + ix;
      // Anisotropy: stronger coupling in x (alpha=2.2) than y (beta=0.8) + reaction 0.15
      const diag = 2.0 * 2.2 + 2.0 * 0.8 + 0.15;
      storeF64(CSR_DIAG_PTR, r, diag);
      storeF64(CSR_X_PTR, r, 0.1 * Math.sin(<f64>(r + 1) * 0.17));
      storeF64(CSR_XNEXT_PTR, r, 0.0);
      storeF64(
        CSR_B_PTR,
        r,
        Math.sin(<f64>(ix + 1) * 0.31) * Math.cos(<f64>(iy + 1) * 0.27) + 0.25
      );

      if (iy > 0) {
        storeI32(CSR_COLIDX_PTR, nnz, r - nx);
        storeF64(CSR_VAL_PTR, nnz, -0.8);
        nnz++;
      }
      if (ix > 0) {
        storeI32(CSR_COLIDX_PTR, nnz, r - 1);
        storeF64(CSR_VAL_PTR, nnz, -2.2);
        nnz++;
      }
      storeI32(CSR_COLIDX_PTR, nnz, r);
      storeF64(CSR_VAL_PTR, nnz, diag);
      nnz++;
      if (ix + 1 < nx) {
        storeI32(CSR_COLIDX_PTR, nnz, r + 1);
        storeF64(CSR_VAL_PTR, nnz, -2.2);
        nnz++;
      }
      if (iy + 1 < ny) {
        storeI32(CSR_COLIDX_PTR, nnz, r + nx);
        storeF64(CSR_VAL_PTR, nnz, -0.8);
        nnz++;
      }
      storeI32(CSR_ROWPTR_PTR, r + 1, nnz);
    }
  }
  return rows;
}

export function csrResidual(rows: i32): f64 {
  let sumSq: f64 = 0.0;
  for (let r: i32 = 0; r < rows; r++) {
    const start = loadI32(CSR_ROWPTR_PTR, r);
    const end = loadI32(CSR_ROWPTR_PTR, r + 1);
    let ax: f64 = 0.0;
    for (let k: i32 = start; k < end; k++) {
      const c = loadI32(CSR_COLIDX_PTR, k);
      ax += loadF64(CSR_VAL_PTR, k) * loadF64(CSR_X_PTR, c);
    }
    const diff = loadF64(CSR_B_PTR, r) - ax;
    sumSq += diff * diff;
  }
  return Math.sqrt(sumSq) / <f64>rows;
}

export function csrSweepGaussSeidel(rows: i32, omega: f64): void {
  const oneMinusOmega = 1.0 - omega;
  for (let r: i32 = 0; r < rows; r++) {
    const start = loadI32(CSR_ROWPTR_PTR, r);
    const end = loadI32(CSR_ROWPTR_PTR, r + 1);
    let sigma: f64 = 0.0;
    for (let k: i32 = start; k < end; k++) {
      const c = loadI32(CSR_COLIDX_PTR, k);
      if (c != r) {
        sigma += loadF64(CSR_VAL_PTR, k) * loadF64(CSR_X_PTR, c);
      }
    }
    const diag = loadF64(CSR_DIAG_PTR, r);
    const target = (loadF64(CSR_B_PTR, r) - sigma) / diag;
    storeF64(CSR_X_PTR, r, oneMinusOmega * loadF64(CSR_X_PTR, r) + omega * target);
  }
}

export function csrSweepJacobi(rows: i32, omega: f64): void {
  const oneMinusOmega = 1.0 - omega;
  for (let r: i32 = 0; r < rows; r++) {
    const start = loadI32(CSR_ROWPTR_PTR, r);
    const end = loadI32(CSR_ROWPTR_PTR, r + 1);
    let sigma: f64 = 0.0;
    for (let k: i32 = start; k < end; k++) {
      const c = loadI32(CSR_COLIDX_PTR, k);
      if (c != r) {
        sigma += loadF64(CSR_VAL_PTR, k) * loadF64(CSR_X_PTR, c);
      }
    }
    const diag = loadF64(CSR_DIAG_PTR, r);
    const target = (loadF64(CSR_B_PTR, r) - sigma) / diag;
    storeF64(CSR_XNEXT_PTR, r, oneMinusOmega * loadF64(CSR_X_PTR, r) + omega * target);
  }
  memory.copy(CSR_X_PTR, CSR_XNEXT_PTR, <usize>(rows << 3));
}
