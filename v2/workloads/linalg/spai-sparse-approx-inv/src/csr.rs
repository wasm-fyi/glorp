//! Compressed Sparse Row (CSR) and Compressed Sparse Column (CSC) matrix formats
//! plus procedural sparse PDE/FEM matrix generators.

use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

/// Compressed Sparse Row matrix `A` of shape `nrows x ncols`.
#[derive(Clone)]
pub struct CsrMatrix {
    pub nrows: usize,
    pub ncols: usize,
    pub row_ptr: Vec<usize>,
    pub col_idx: Vec<usize>,
    pub values: Vec<f64>,
}

/// Compressed Sparse Column matrix `A` of shape `nrows x ncols`.
#[derive(Clone)]
pub struct CscMatrix {
    pub nrows: usize,
    pub ncols: usize,
    pub col_ptr: Vec<usize>,
    pub row_idx: Vec<usize>,
    pub values: Vec<f64>,
}

impl CsrMatrix {
    /// Builds a sorted CSR matrix from `(row, col, val)` triplets, summing duplicates.
    pub fn from_triplets(nrows: usize, ncols: usize, mut triplets: Vec<(usize, usize, f64)>) -> Self {
        triplets.sort_unstable_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
        let mut row_ptr = vec![0usize; nrows + 1];
        let mut col_idx = Vec::with_capacity(triplets.len());
        let mut values = Vec::with_capacity(triplets.len());

        let mut i = 0usize;
        while i < triplets.len() {
            let (r, c, mut v) = triplets[i];
            i += 1;
            while i < triplets.len() && triplets[i].0 == r && triplets[i].1 == c {
                v += triplets[i].2;
                i += 1;
            }
            if v != 0.0 {
                row_ptr[r + 1] += 1;
                col_idx.push(c);
                values.push(v);
            }
        }
        for r in 0..nrows {
            row_ptr[r + 1] += row_ptr[r];
        }
        Self {
            nrows,
            ncols,
            row_ptr,
            col_idx,
            values,
        }
    }

    /// Converts CSR to CSC with sorted row indices in each column.
    pub fn to_csc(&self) -> CscMatrix {
        let mut col_ptr = vec![0usize; self.ncols + 1];
        for &c in &self.col_idx {
            col_ptr[c + 1] += 1;
        }
        for c in 0..self.ncols {
            col_ptr[c + 1] += col_ptr[c];
        }
        let nnz = self.values.len();
        let mut row_idx = vec![0usize; nnz];
        let mut values = vec![0.0f64; nnz];
        let mut cursor = col_ptr[..self.ncols].to_vec();

        for r in 0..self.nrows {
            for idx in self.row_ptr[r]..self.row_ptr[r + 1] {
                let c = self.col_idx[idx];
                let dst = cursor[c];
                row_idx[dst] = r;
                values[dst] = self.values[idx];
                cursor[c] = dst + 1;
            }
        }
        CscMatrix {
            nrows: self.nrows,
            ncols: self.ncols,
            col_ptr,
            row_idx,
            values,
        }
    }

    /// Sparse matrix-vector product `y = A * x`.
    pub fn spmv(&self, x: &[f64], y: &mut [f64]) {
        for r in 0..self.nrows {
            let mut sum = 0.0;
            for idx in self.row_ptr[r]..self.row_ptr[r + 1] {
                sum += self.values[idx] * x[self.col_idx[idx]];
            }
            y[r] = sum;
        }
    }

    /// Binary search lookup of `A[r, c]`.
    #[allow(dead_code)]
    #[inline]
    pub fn get(&self, r: usize, c: usize) -> f64 {
        let cols = &self.col_idx[self.row_ptr[r]..self.row_ptr[r + 1]];
        match cols.binary_search(&c) {
            Ok(pos) => self.values[self.row_ptr[r] + pos],
            Err(_) => 0.0,
        }
    }

    /// Exact Frobenius norm `||A * M - I||_F` using a column-wise dense accumulator.
    pub fn frobenius_am_minus_i(&self, m_csc: &CscMatrix) -> f64 {
        let n = self.nrows;
        let mut col_buf = vec![0.0f64; n];
        let mut frob_sq = 0.0;
        for k in 0..m_csc.ncols {
            col_buf.fill(0.0);
            for p in m_csc.col_ptr[k]..m_csc.col_ptr[k + 1] {
                let j = m_csc.row_idx[p];
                let mj = m_csc.values[p];
                for idx in self.row_ptr[j]..self.row_ptr[j + 1] {
                    // Note: self is CSR, so A * m_k accumulates row-by-row unless we have CSC of A.
                    let _ = idx;
                }
                let _ = mj;
            }
        }
        let _ = &mut frob_sq;
        // Compute via A in CSC for clean column-wise accumulation:
        let a_csc = self.to_csc();
        let mut total_sq = 0.0;
        for k in 0..m_csc.ncols {
            col_buf.fill(0.0);
            for p in m_csc.col_ptr[k]..m_csc.col_ptr[k + 1] {
                let j = m_csc.row_idx[p];
                let mj = m_csc.values[p];
                for q in a_csc.col_ptr[j]..a_csc.col_ptr[j + 1] {
                    col_buf[a_csc.row_idx[q]] += a_csc.values[q] * mj;
                }
            }
            col_buf[k] -= 1.0;
            total_sq += crate::simd_ops::norm2_sq_f64(&col_buf);
        }
        libm::sqrt(total_sq)
    }
}

impl CscMatrix {
    /// Converts CSC back to sorted CSR.
    pub fn to_csr(&self) -> CsrMatrix {
        let mut row_ptr = vec![0usize; self.nrows + 1];
        for &r in &self.row_idx {
            row_ptr[r + 1] += 1;
        }
        for r in 0..self.nrows {
            row_ptr[r + 1] += row_ptr[r];
        }
        let nnz = self.values.len();
        let mut col_idx = vec![0usize; nnz];
        let mut values = vec![0.0f64; nnz];
        let mut cursor = row_ptr[..self.nrows].to_vec();

        for c in 0..self.ncols {
            for idx in self.col_ptr[c]..self.col_ptr[c + 1] {
                let r = self.row_idx[idx];
                let dst = cursor[r];
                col_idx[dst] = c;
                values[dst] = self.values[idx];
                cursor[r] = dst + 1;
            }
        }
        CsrMatrix {
            nrows: self.nrows,
            ncols: self.ncols,
            row_ptr,
            col_idx,
            values,
        }
    }

    /// Computes squared Euclidean norm of column `col`.
    #[inline]
    pub fn col_norm2_sq(&self, col: usize) -> f64 {
        let s = self.col_ptr[col];
        let e = self.col_ptr[col + 1];
        crate::simd_ops::norm2_sq_f64(&self.values[s..e])
    }
}

/// Generates a 2D anisotropic convection-diffusion 9-point stencil matrix (`nx * ny`).
pub fn gen_convection_diffusion_2d(nx: usize, ny: usize, peclet: f64) -> CsrMatrix {
    let n = nx * ny;
    let mut triplets = Vec::with_capacity(n * 9);
    let idx = |ix: usize, iy: usize| iy * nx + ix;

    for iy in 0..ny {
        for ix in 0..nx {
            let r = idx(ix, iy);
            let x = (ix as f64 + 0.5) / (nx as f64);
            let y = (iy as f64 + 0.5) / (ny as f64);
            let kx = 1.0 + 1.8 * libm::sin(3.141592653589793 * x) * libm::cos(3.141592653589793 * y);
            let ky = 0.45 + 1.2 * y * (1.0 - x);
            let wx = peclet * (0.5 - y);
            let wy = peclet * (x - 0.5);

            let mut diag = 0.35 + 0.25 * (x + y);
            if ix > 0 {
                let v = -kx - 0.5 * wx.max(0.0);
                triplets.push((r, idx(ix - 1, iy), v));
                diag += -v;
            }
            if ix + 1 < nx {
                let v = -kx + 0.5 * wx.min(0.0);
                triplets.push((r, idx(ix + 1, iy), v));
                diag += -v;
            }
            if iy > 0 {
                let v = -ky - 0.5 * wy.max(0.0);
                triplets.push((r, idx(ix, iy - 1), v));
                diag += -v;
            }
            if iy + 1 < ny {
                let v = -ky + 0.5 * wy.min(0.0);
                triplets.push((r, idx(ix, iy + 1), v));
                diag += -v;
            }
            // Skew cross terms for richer off-diagonal coupling
            if ix > 0 && iy > 0 {
                let v = -0.14 * (kx + ky);
                triplets.push((r, idx(ix - 1, iy - 1), v));
                diag += 0.14 * (kx + ky);
            }
            if ix + 1 < nx && iy + 1 < ny {
                let v = -0.14 * (kx + ky);
                triplets.push((r, idx(ix + 1, iy + 1), v));
                diag += 0.14 * (kx + ky);
            }
            triplets.push((r, r, diag + 1.1));
        }
    }
    CsrMatrix::from_triplets(n, n, triplets)
}

/// Generates a 3D finite-difference diffusion-reaction operator on `nx * ny * nz`.
pub fn gen_diffusion_3d(nx: usize, ny: usize, nz: usize, shift: f64) -> CsrMatrix {
    let n = nx * ny * nz;
    let mut triplets = Vec::with_capacity(n * 7);
    let idx = |ix: usize, iy: usize, iz: usize| (iz * ny + iy) * nx + ix;

    for iz in 0..nz {
        for iy in 0..ny {
            for ix in 0..nx {
                let r = idx(ix, iy, iz);
                let cx = 1.0 + 0.4 * ((ix as f64) / (nx as f64));
                let cy = 0.85 + 0.35 * ((iy as f64) / (ny as f64));
                let cz = 1.15 - 0.25 * ((iz as f64) / (nz as f64));
                let mut diag = shift;

                if ix > 0 {
                    triplets.push((r, idx(ix - 1, iy, iz), -cx));
                    diag += cx;
                }
                if ix + 1 < nx {
                    triplets.push((r, idx(ix + 1, iy, iz), -cx * 0.92));
                    diag += cx * 0.92;
                }
                if iy > 0 {
                    triplets.push((r, idx(ix, iy - 1, iz), -cy));
                    diag += cy;
                }
                if iy + 1 < ny {
                    triplets.push((r, idx(ix, iy + 1, iz), -cy * 1.05));
                    diag += cy * 1.05;
                }
                if iz > 0 {
                    triplets.push((r, idx(ix, iy, iz - 1), -cz));
                    diag += cz;
                }
                if iz + 1 < nz {
                    triplets.push((r, idx(ix, iy, iz + 1), -cz * 0.96));
                    diag += cz * 0.96;
                }
                triplets.push((r, r, diag + 0.6));
            }
        }
    }
    CsrMatrix::from_triplets(n, n, triplets)
}

/// Generates an unstructured nonsymmetric sparse graph-Laplacian + banded system.
pub fn gen_unstructured_nonsymmetric(n: usize, seed: u64) -> CsrMatrix {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut triplets = Vec::with_capacity(n * 8);

    let rand_f64 = |rng: &mut ChaCha8Rng| -> f64 {
        let bits = (rng.next_u64() >> 11) as f64;
        bits * (1.0 / ((1u64 << 53) as f64))
    };

    for i in 0..n {
        let mut row_abs = 0.0;
        for offset in [1usize, 3, 7] {
            if i >= offset {
                let v = -0.25 - 0.35 * rand_f64(&mut rng);
                triplets.push((i, i - offset, v));
                row_abs += libm::fabs(v);
            }
            if i + offset < n {
                let v = -0.20 - 0.30 * rand_f64(&mut rng);
                triplets.push((i, i + offset, v));
                row_abs += libm::fabs(v);
            }
        }
        // Long-range sparse couplings
        for _ in 0..2 {
            let j = (rng.next_u64() as usize) % n;
            if j != i {
                let v = (rand_f64(&mut rng) - 0.5) * 0.45;
                triplets.push((i, j, v));
                row_abs += libm::fabs(v);
            }
        }
        let diag = row_abs * 1.18 + 0.9 + 0.3 * rand_f64(&mut rng);
        triplets.push((i, i, diag));
    }
    CsrMatrix::from_triplets(n, n, triplets)
}
