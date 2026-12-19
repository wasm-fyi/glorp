export const MAX_N: i32 = 512;
export const MAX_NNZ_A: i32 = 8192;
export const MAX_NNZ_L: i32 = 40960;

// Upper-triangular CSC storage for symmetric SPD matrix A (rows i <= col k)
export const ap = new StaticArray<i32>(MAX_N + 1);
export const ai = new StaticArray<i32>(MAX_NNZ_A);
export const ax = new StaticArray<f64>(MAX_NNZ_A);

// Temporary COO builder buffers for constructing symmetric SPD graphs cleanly
const cooRow = new StaticArray<i32>(MAX_NNZ_A);
const cooCol = new StaticArray<i32>(MAX_NNZ_A);
const cooVal = new StaticArray<f64>(MAX_NNZ_A);
const colCnt = new StaticArray<i32>(MAX_N);
const colCur = new StaticArray<i32>(MAX_N);

export let matN: i32 = 0;
export let matNNZ: i32 = 0;

let cooLen: i32 = 0;

export function resetMatrixBuilder(n: i32): void {
  matN = n;
  matNNZ = 0;
  cooLen = 0;
  for (let i: i32 = 0; i <= n; i++) {
    unchecked((colCnt[i < n ? i : n - 1] = 0));
    unchecked((ap[i] = 0));
  }
}

export function addUpperEntry(r: i32, c: i32, val: f64): void {
  let row = r;
  let col = c;
  if (row > col) {
    const tmp = row;
    row = col;
    col = tmp;
  }
  const idx = cooLen;
  cooLen = idx + 1;
  unchecked((cooRow[idx] = row));
  unchecked((cooCol[idx] = col));
  unchecked((cooVal[idx] = val));
}

export function finalizeUpperCSC(): void {
  const n = matN;
  for (let j: i32 = 0; j < n; j++) {
    unchecked((colCnt[j] = 0));
  }
  for (let e: i32 = 0; e < cooLen; e++) {
    const c = unchecked(cooCol[e]);
    unchecked((colCnt[c] = unchecked(colCnt[c]) + 1));
  }
  let sum: i32 = 0;
  for (let j: i32 = 0; j < n; j++) {
    unchecked((ap[j] = sum));
    unchecked((colCur[j] = sum));
    sum += unchecked(colCnt[j]);
  }
  unchecked((ap[n] = sum));
  matNNZ = sum;

  for (let e: i32 = 0; e < cooLen; e++) {
    const c = unchecked(cooCol[e]);
    const dst = unchecked(colCur[c]);
    unchecked((colCur[c] = dst + 1));
    unchecked((ai[dst] = unchecked(cooRow[e])));
    unchecked((ax[dst] = unchecked(cooVal[e])));
  }

  // Sort row indices inside each column (insertion sort, small column degrees)
  for (let j: i32 = 0; j < n; j++) {
    const start = unchecked(ap[j]);
    const end = unchecked(ap[j + 1]);
    for (let p: i32 = start + 1; p < end; p++) {
      const rKey = unchecked(ai[p]);
      const vKey = unchecked(ax[p]);
      let q: i32 = p - 1;
      while (q >= start && unchecked(ai[q]) > rKey) {
        unchecked((ai[q + 1] = unchecked(ai[q])));
        unchecked((ax[q + 1] = unchecked(ax[q])));
        q--;
      }
      unchecked((ai[q + 1] = rKey));
      unchecked((ax[q + 1] = vKey));
    }
  }
}

/// Builds a 2D weighted FEM/Laplacian SPD mesh with optional diagonal/chord couplings.
export function buildGridSPD(
  nx: i32,
  ny: i32,
  diagonalCoupling: bool,
  chordCoupling: bool
): void {
  const n = nx * ny;
  resetMatrixBuilder(n);

  for (let y: i32 = 0; y < ny; y++) {
    for (let x: i32 = 0; x < nx; x++) {
      const u = y * nx + x;
      let diagSum: f64 = 0.0;

      if (x > 0) {
        const v = y * nx + (x - 1);
        const w = -(1.0 + 0.15 * <f64>((x + y) % 5));
        addUpperEntry(v, u, w);
        diagSum += -w;
      }
      if (x + 1 < nx) {
        const w = -(1.0 + 0.15 * <f64>((x + 1 + y) % 5));
        diagSum += -w;
      }
      if (y > 0) {
        const v = (y - 1) * nx + x;
        const w = -(0.85 + 0.2 * <f64>((x * 3 + y) % 4));
        addUpperEntry(v, u, w);
        diagSum += -w;
      }
      if (y + 1 < ny) {
        const w = -(0.85 + 0.2 * <f64>((x * 3 + y + 1) % 4));
        diagSum += -w;
      }
      if (diagonalCoupling) {
        if (x > 0 && y > 0) {
          const v = (y - 1) * nx + (x - 1);
          const w = -0.25;
          addUpperEntry(v, u, w);
          diagSum += -w;
        }
        if (x + 1 < nx && y + 1 < ny) {
          diagSum += 0.25;
        }
      }
      if (chordCoupling && x == 0 && y > 1 && (y & 1) == 0) {
        const v = (y - 2) * nx + (nx - 1);
        const w = -0.35;
        addUpperEntry(v, u, w);
        diagSum += -w;
      }
      if (chordCoupling && x == nx - 1 && y + 2 < ny && ((y + 2) & 1) == 0) {
        diagSum += 0.35;
      }

      // Strictly diagonally dominant SPD diagonal
      addUpperEntry(u, u, diagSum + 0.4 + 0.05 * <f64>(u % 7));
    }
  }
  finalizeUpperCSC();
}

/// Builds a 3D 7-point SPD grid (nx * ny * nz <= MAX_N).
export function buildGrid3DSPD(nx: i32, ny: i32, nz: i32): void {
  const n = nx * ny * nz;
  resetMatrixBuilder(n);

  for (let z: i32 = 0; z < nz; z++) {
    for (let y: i32 = 0; y < ny; y++) {
      for (let x: i32 = 0; x < nx; x++) {
        const u = (z * ny + y) * nx + x;
        let diagSum: f64 = 0.0;

        if (x > 0) {
          const w = -1.1;
          addUpperEntry(u - 1, u, w);
          diagSum += 1.1;
        }
        if (x + 1 < nx) diagSum += 1.1;

        if (y > 0) {
          const w = -0.9;
          addUpperEntry(u - nx, u, w);
          diagSum += 0.9;
        }
        if (y + 1 < ny) diagSum += 0.9;

        if (z > 0) {
          const w = -0.75;
          addUpperEntry(u - nx * ny, u, w);
          diagSum += 0.75;
        }
        if (z + 1 < nz) diagSum += 0.75;

        addUpperEntry(u, u, diagSum + 0.5 + 0.04 * <f64>(u % 11));
      }
    }
  }
  finalizeUpperCSC();
}

/// Computes y = A * x using upper-triangular CSC symmetric matrix A.
export function symMatVec(x: StaticArray<f64>, y: StaticArray<f64>): void {
  const n = matN;
  for (let i: i32 = 0; i < n; i++) {
    unchecked((y[i] = 0.0));
  }
  for (let j: i32 = 0; j < n; j++) {
    const xj = unchecked(x[j]);
    const start = unchecked(ap[j]);
    const end = unchecked(ap[j + 1]);
    let sumJ: f64 = 0.0;
    for (let p: i32 = start; p < end; p++) {
      const i = unchecked(ai[p]);
      const aij = unchecked(ax[p]);
      if (i == j) {
        sumJ += aij * xj;
      } else {
        sumJ += aij * unchecked(x[i]);
        unchecked((y[i] = unchecked(y[i]) + aij * xj));
      }
    }
    unchecked((y[j] = unchecked(y[j]) + sumJ));
  }
}
