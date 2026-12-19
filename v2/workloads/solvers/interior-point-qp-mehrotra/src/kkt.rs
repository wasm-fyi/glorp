use core::arch::wasm32::*;

/// SIMD128 dot product for f64 slices.
#[inline]
pub fn simd_dot(a: &[f64], b: &[f64]) -> f64 {
    let n = a.len();
    let mut acc = f64x2_splat(0.0);
    let mut i = 0usize;
    while i + 2 <= n {
        unsafe {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            acc = f64x2_add(acc, f64x2_mul(va, vb));
        }
        i += 2;
    }
    let mut sum = f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
    if i < n {
        sum += a[i] * b[i];
    }
    sum
}

/// SIMD128 axpy: y[i] += alpha * x[i]
#[inline]
pub fn simd_axpy(y: &mut [f64], x: &[f64], alpha: f64) {
    let n = y.len();
    let va = f64x2_splat(alpha);
    let mut i = 0usize;
    while i + 2 <= n {
        unsafe {
            let vy = v128_load(y.as_ptr().add(i) as *const v128);
            let vx = v128_load(x.as_ptr().add(i) as *const v128);
            v128_store(y.as_mut_ptr().add(i) as *mut v128, f64x2_add(vy, f64x2_mul(va, vx)));
        }
        i += 2;
    }
    if i < n {
        y[i] += alpha * x[i];
    }
}

/// Regularized symmetric indefinite LDL^T factorization of a KKT saddle-point matrix K:
///   K = [ P + reg_p*I    A^T            G^T       ]
///       [ A              -reg_d*I       0         ]
///       [ G              0              -(W+reg_d*I) ]
/// Stored symmetrically in row-major `mat` of size `dim x dim` where `dim = n + m_eq + m_ineq`.
/// Uses static + dynamic sign-preserving diagonal regularization (OSQP/Clarabel style)
/// and 2 steps of iterative refinement to recover high accuracy.
pub struct KktLdlt {
    pub dim: usize,
    pub n_primal: usize,
    /// Original unregularized symmetric matrix `K_orig` for iterative refinement.
    pub k_orig: Vec<f64>,
    /// Lower triangular unit factor L (strictly lower part used; diagonal = 1).
    pub l: Vec<f64>,
    /// Diagonal D of LDL^T.
    pub d: Vec<f64>,
    /// Scratch vector for LDL^T column elimination & iterative refinement.
    pub work: Vec<f64>,
    pub res: Vec<f64>,
    pub corr: Vec<f64>,
}

impl KktLdlt {
    pub fn new(n_primal: usize, m_eq: usize, m_ineq: usize) -> Self {
        let dim = n_primal + m_eq + m_ineq;
        Self {
            dim,
            n_primal,
            k_orig: vec![0.0; dim * dim],
            l: vec![0.0; dim * dim],
            d: vec![0.0; dim],
            work: vec![0.0; dim],
            res: vec![0.0; dim],
            corr: vec![0.0; dim],
        }
    }

    /// Assemble KKT matrix from dense P (n x n), A (m_eq x n), G (m_ineq x n), and
    /// diagonal scaling w_diag = s ./ z (length m_ineq), then factorize K = L D L^T.
    pub fn assemble_and_factor(
        &mut self,
        p_mat: &[f64],
        a_mat: &[f64],
        g_mat: &[f64],
        w_diag: &[f64],
        n: usize,
        m_eq: usize,
        m_ineq: usize,
        static_reg: f64,
    ) {
        let dim = self.dim;
        self.k_orig.fill(0.0);
        self.l.fill(0.0);

        // Top-left P block
        for i in 0..n {
            for j in 0..n {
                let v = p_mat[i * n + j];
                self.k_orig[i * dim + j] = v;
            }
        }

        // A and A^T blocks
        let eq_off = n;
        for r in 0..m_eq {
            for c in 0..n {
                let v = a_mat[r * n + c];
                self.k_orig[(eq_off + r) * dim + c] = v;
                self.k_orig[c * dim + (eq_off + r)] = v;
            }
        }

        // G and G^T blocks + -W block
        let ineq_off = n + m_eq;
        for r in 0..m_ineq {
            for c in 0..n {
                let v = g_mat[r * n + c];
                self.k_orig[(ineq_off + r) * dim + c] = v;
                self.k_orig[c * dim + (ineq_off + r)] = v;
            }
            self.k_orig[(ineq_off + r) * dim + (ineq_off + r)] = -w_diag[r];
        }

        // Copy lower triangle of K_orig into working buffer (in `l`) with static regularization
        for i in 0..dim {
            for j in 0..=i {
                self.l[i * dim + j] = self.k_orig[i * dim + j];
            }
            if i < n {
                self.l[i * dim + i] += static_reg;
            } else {
                self.l[i * dim + i] -= static_reg;
            }
        }

        let dyn_tol = 1e-13;
        let dyn_delta = 1e-8;

        // Crout / symmetric LDL^T factorization with SIMD128 inner product
        for j in 0..dim {
            let mut dj = self.l[j * dim + j];
            for k in 0..j {
                let ljk = self.l[j * dim + k];
                self.work[k] = ljk * self.d[k];
                dj -= ljk * self.work[k];
            }

            // Dynamic sign-preserving regularization for near-singular pivots
            let sign = if j < self.n_primal { 1.0 } else { -1.0 };
            if sign > 0.0 && dj < dyn_tol {
                dj = dyn_delta;
            } else if sign < 0.0 && dj > -dyn_tol {
                dj = -dyn_delta;
            }
            self.d[j] = dj;
            self.l[j * dim + j] = 1.0;

            let inv_dj = 1.0 / dj;
            for i in (j + 1)..dim {
                let mut lij = self.l[i * dim + j];
                if j >= 2 {
                    lij -= simd_dot(&self.l[i * dim..i * dim + j], &self.work[..j]);
                } else {
                    for k in 0..j {
                        lij -= self.l[i * dim + k] * self.work[k];
                    }
                }
                self.l[i * dim + j] = lij * inv_dj;
            }
        }
    }

    /// Solve L D L^T * x = rhs using already-factored L and D.
    fn solve_raw_impl(dim: usize, l: &[f64], d: &[f64], rhs: &[f64], x: &mut [f64]) {
        x.copy_from_slice(rhs);

        // Forward substitution: L * y = rhs
        for i in 0..dim {
            if i >= 2 {
                x[i] -= simd_dot(&l[i * dim..i * dim + i], &x[..i]);
            } else {
                for k in 0..i {
                    x[i] -= l[i * dim + k] * x[k];
                }
            }
        }

        // Diagonal scale: D * z = y
        for i in 0..dim {
            x[i] /= d[i];
        }

        // Back substitution: L^T * x = z
        for i in (0..dim).rev() {
            let xi = x[i];
            if i >= 2 {
                simd_axpy(&mut x[..i], &l[i * dim..i * dim + i], -xi);
            } else {
                for k in 0..i {
                    x[k] -= l[i * dim + k] * xi;
                }
            }
        }
    }

    /// Solve K * x = rhs with 2 steps of iterative refinement against exact `k_orig`.
    pub fn solve_refined(&mut self, rhs: &[f64], x: &mut [f64]) {
        let dim = self.dim;
        Self::solve_raw_impl(dim, &self.l, &self.d, rhs, x);
        for _ in 0..2 {
            let mut max_r = 0.0f64;
            for i in 0..dim {
                let kx = simd_dot(&self.k_orig[i * dim..(i + 1) * dim], x);
                let ri = rhs[i] - kx;
                self.res[i] = ri;
                let ar = libm::fabs(ri);
                if ar > max_r {
                    max_r = ar;
                }
            }
            if max_r < 1e-13 {
                break;
            }
            Self::solve_raw_impl(dim, &self.l, &self.d, &self.res, &mut self.corr);
            simd_axpy(x, &self.corr, 1.0);
        }
    }
}
