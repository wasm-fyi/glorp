//! Sparse symbolic & numeric `LDL^T` Cholesky factorization with elimination tree (`etree`),
//! dynamic diagonal regularization, SIMD triangular solves, and iterative refinement.

use crate::sparse::SymPattern;

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// Symbolic + Numeric Sparse `LDL^T` factor for symmetric positive definite normal equations.
pub struct SparseLdlt {
    pub n: usize,
    /// Elimination tree parent (`usize::MAX` if root)
    pub parent: Vec<usize>,
    /// CSC column pointers of strictly lower triangular factor `L` (unit diagonal implicit)
    pub l_col_ptr: Vec<usize>,
    /// CSC row indices of `L` (sorted ascending within each column, all > col)
    pub l_row_idx: Vec<usize>,
    /// Numerical values of `L`
    pub l_val: Vec<f64>,
    /// Diagonal entries `D` of `L * D * L^T`
    pub d_diag: Vec<f64>,
    // Pre-allocated workspace for zero-allocation numeric factorization
    y_work: Vec<f64>,
    pattern_stack: Vec<usize>,
    flag: Vec<usize>,
    l_nz: Vec<usize>,
}

impl SparseLdlt {
    /// Performs exact symbolic analysis on lower-triangular `SymPattern` of `P M P^T`:
    /// computes elimination tree (`etree`) and column sparsity pattern of `L` via Davis's `ldl_symbolic`.
    pub fn analyze(pat: &SymPattern) -> Self {
        let n = pat.n;
        let mut parent = vec![usize::MAX; n];
        let mut l_nz = vec![0usize; n];
        let mut flag = vec![usize::MAX; n];

        // Build row-wise upper-triangle access (which corresponds to lower-triangle CSC columns < k)
        let mut row_cols: Vec<Vec<usize>> = vec![Vec::new(); n];
        for j in 0..n {
            for p in pat.col_ptr[j]..pat.col_ptr[j + 1] {
                let i = pat.row_idx[p];
                if i > j {
                    row_cols[i].push(j);
                }
            }
        }

        // Davis's up-looking symbolic LDL^T: compute etree and column counts of L
        for k in 0..n {
            flag[k] = k;
            for &j in &row_cols[k] {
                let mut cur = j;
                while cur < k && flag[cur] != k {
                    if parent[cur] == usize::MAX {
                        parent[cur] = k;
                    }
                    l_nz[cur] += 1;
                    flag[cur] = k;
                    cur = parent[cur];
                }
            }
        }

        let mut l_col_ptr = Vec::with_capacity(n + 1);
        l_col_ptr.push(0);
        for j in 0..n {
            l_col_ptr.push(l_col_ptr[j] + l_nz[j]);
        }
        let nnz_l = l_col_ptr[n];

        // Populate exact row indices of L in ascending row order per column
        let mut l_row_idx = vec![0usize; nnz_l];
        let mut write_pos = l_col_ptr[..n].to_vec();
        flag.fill(usize::MAX);

        for k in 0..n {
            flag[k] = k;
            for &j in &row_cols[k] {
                let mut cur = j;
                while cur < k && flag[cur] != k {
                    let pos = write_pos[cur];
                    l_row_idx[pos] = k;
                    write_pos[cur] = pos + 1;
                    flag[cur] = k;
                    cur = parent[cur];
                }
            }
        }

        Self {
            n,
            parent,
            l_col_ptr,
            l_row_idx,
            l_val: vec![0.0; nnz_l],
            d_diag: vec![1.0; n],
            y_work: vec![0.0; n],
            pattern_stack: vec![0usize; n],
            flag: vec![usize::MAX; n],
            l_nz: vec![0usize; n],
        }
    }

    pub fn nnz_l(&self) -> usize {
        self.l_val.len()
    }

    /// Numeric up-looking sparse `LDL^T` factorization of `P * (A D^2 A^T + reg*I) * P^T`.
    /// Uses dynamic diagonal regularization to guarantee strict positive definiteness.
    pub fn factorize(&mut self, pat: &SymPattern, a_vals: &[f64], min_pivot: f64) -> usize {
        let n = self.n;
        self.flag.fill(usize::MAX);
        self.l_nz.fill(0);

        // Gather upper-triangle entries per row k from lower-triangle CSC of A
        // Store into compact temporary CSR slices via direct column-count offsets
        let mut row_counts = vec![0usize; n];
        for j in 0..n {
            for p in pat.col_ptr[j]..pat.col_ptr[j + 1] {
                let i = pat.row_idx[p];
                if i >= j {
                    row_counts[i] += 1;
                }
            }
        }
        let mut u_ptr = Vec::with_capacity(n + 1);
        u_ptr.push(0);
        for i in 0..n {
            u_ptr.push(u_ptr[i] + row_counts[i]);
        }
        let total = u_ptr[n];
        let mut u_col = vec![0usize; total];
        let mut u_val = vec![0.0_f64; total];
        let mut pos = u_ptr[..n].to_vec();
        for j in 0..n {
            for p in pat.col_ptr[j]..pat.col_ptr[j + 1] {
                let i = pat.row_idx[p];
                if i >= j {
                    let dst = pos[i];
                    u_col[dst] = j;
                    u_val[dst] = a_vals[p];
                    pos[i] = dst + 1;
                }
            }
        }

        let mut reg_count = 0usize;

        for k in 0..n {
            self.y_work[k] = 0.0;
            let mut top = n;
            self.flag[k] = k;
            self.l_nz[k] = 0;

            // Scatter row k of upper triangle (columns j <= k) and find reach in etree
            for p in u_ptr[k]..u_ptr[k + 1] {
                let j = u_col[p];
                let v = u_val[p];
                self.y_work[j] = v;
                if j < k {
                    let mut len = 0usize;
                    let mut cur = j;
                    while cur < k && self.flag[cur] != k {
                        self.pattern_stack[len] = cur;
                        len += 1;
                        self.flag[cur] = k;
                        cur = self.parent[cur];
                    }
                    while len > 0 {
                        len -= 1;
                        top -= 1;
                        self.pattern_stack[top] = self.pattern_stack[len];
                    }
                }
            }

            // Compute row k of L and diagonal D[k]
            let mut d = self.y_work[k];
            self.y_work[k] = 0.0;

            for idx in top..n {
                let j = self.pattern_stack[idx];
                let yi = self.y_work[j];
                self.y_work[j] = 0.0;
                let l_ki = yi / self.d_diag[j];

                let p_start = self.l_col_ptr[j];
                let p_end = p_start + self.l_nz[j];
                for p in p_start..p_end {
                    let row = self.l_row_idx[p];
                    self.y_work[row] -= self.l_val[p] * yi;
                }

                d -= l_ki * yi;
                let dst = p_start + self.l_nz[j];
                self.l_row_idx[dst] = k;
                self.l_val[dst] = l_ki;
                self.l_nz[j] += 1;
            }

            if d < min_pivot {
                d = min_pivot;
                reg_count += 1;
            }
            self.d_diag[k] = d;
        }

        reg_count
    }

    /// Solves `L * D * L^T * z = rhs` in-place on permuted vector `z`.
    pub fn solve_in_place(&self, z: &mut [f64]) {
        let n = self.n;
        // Forward solve: L * w = z
        for j in 0..n {
            let zj = z[j];
            if zj == 0.0 {
                continue;
            }
            let start = self.l_col_ptr[j];
            let end = self.l_col_ptr[j + 1];
            for p in start..end {
                z[self.l_row_idx[p]] -= self.l_val[p] * zj;
            }
        }

        // Diagonal scaling: D * u = w (vectorized via SIMD128)
        #[cfg(target_arch = "wasm32")]
        unsafe {
            let mut i = 0;
            while i + 2 <= n {
                let vz = v128_load(z.as_ptr().add(i) as *const v128);
                let vd = v128_load(self.d_diag.as_ptr().add(i) as *const v128);
                let out = f64x2_div(vz, vd);
                v128_store(z.as_mut_ptr().add(i) as *mut v128, out);
                i += 2;
            }
            while i < n {
                z[i] /= self.d_diag[i];
                i += 1;
            }
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            for i in 0..n {
                z[i] /= self.d_diag[i];
            }
        }

        // Backward solve: L^T * x = u
        for j in (0..n).rev() {
            let mut acc = z[j];
            let start = self.l_col_ptr[j];
            let end = self.l_col_ptr[j + 1];
            for p in start..end {
                acc -= self.l_val[p] * z[self.l_row_idx[p]];
            }
            z[j] = acc;
        }
    }

    /// Solves `P^T * (L D L^T) * P * out = rhs` with 1 step of iterative refinement
    /// against the assembled lower-triangular normal-equations matrix `(pat, a_vals)`.
    pub fn solve_permuted_refined(
        &self,
        pat: &SymPattern,
        a_vals: &[f64],
        perm: &[usize],
        rhs: &[f64],
        out: &mut [f64],
        scratch_b: &mut [f64],
        scratch_r: &mut [f64],
    ) {
        let n = self.n;
        // Permute rhs: b_p[j] = rhs[perm[j]]
        for j in 0..n {
            scratch_b[j] = rhs[perm[j]];
        }
        let mut z_p = scratch_b.to_vec();
        self.solve_in_place(&mut z_p);

        // One step of iterative refinement: r = b_p - M_p * z_p
        scratch_r.copy_from_slice(scratch_b);
        for j in 0..n {
            let zj = z_p[j];
            let start = pat.col_ptr[j];
            let end = pat.col_ptr[j + 1];
            scratch_r[j] -= a_vals[start] * zj;
            for p in (start + 1)..end {
                let i = pat.row_idx[p];
                let v = a_vals[p];
                scratch_r[i] -= v * zj;
                scratch_r[j] -= v * z_p[i];
            }
        }
        self.solve_in_place(scratch_r);
        for j in 0..n {
            z_p[j] += scratch_r[j];
        }

        // Unpermute back to original ordering: out[perm[j]] = z_p[j]
        for j in 0..n {
            out[perm[j]] = z_p[j];
        }
    }
}
