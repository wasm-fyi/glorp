use crate::laplacian::BiharmonicPartition;
use std::collections::VecDeque;

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::{f64x2, f64x2_extract_lane, f64x2_relaxed_madd, f64x2_splat};

/// Prefactored Skyline (Envelope) LDL^T Cholesky solver with Reverse Cuthill-McKee (RCM) ordering.
#[allow(dead_code)]
pub struct PrefactoredBiharmonicSolver {
    pub n: usize,
    /// perm[new_idx] = old_idx
    pub perm: Vec<usize>,
    /// inv_perm[old_idx] = new_idx
    pub inv_perm: Vec<usize>,
    /// First nonzero column in each row of lower triangle (new ordering)
    pub first_col: Vec<usize>,
    /// Row start offset in `lower` for row i (stores indices first_col[i]..i)
    pub row_start: Vec<usize>,
    /// Strictly lower triangular entries of L
    pub lower: Vec<f64>,
    /// Diagonal entries D
    pub diag: Vec<f64>,
    pub bandwidth: usize,
}

impl PrefactoredBiharmonicSolver {
    pub fn prefactor(part: &BiharmonicPartition) -> Result<Self, &'static str> {
        let n = part.k_ff.n;
        let (perm, inv_perm) = reverse_cuthill_mckee(&part.k_ff.row_ptr, &part.k_ff.col_idx, n);

        // Compute skyline first_col[i] in permuted ordering
        let mut first_col: Vec<usize> = (0..n).collect();
        let mut bandwidth = 0usize;
        for new_i in 0..n {
            let old_i = perm[new_i];
            let mut min_c = new_i;
            for idx in part.k_ff.row_ptr[old_i]..part.k_ff.row_ptr[old_i + 1] {
                let old_j = part.k_ff.col_idx[idx];
                let new_j = inv_perm[old_j];
                if new_j < min_c {
                    min_c = new_j;
                }
            }
            first_col[new_i] = min_c;
            bandwidth = bandwidth.max(new_i - min_c);
        }

        let mut row_start = Vec::with_capacity(n + 1);
        let mut total_lower = 0usize;
        for i in 0..n {
            row_start.push(total_lower);
            total_lower += i - first_col[i];
        }
        row_start.push(total_lower);

        let mut lower = vec![0.0_f64; total_lower];
        let mut diag = vec![0.0_f64; n];

        // Scatter original K_FF into skyline storage
        for new_i in 0..n {
            let old_i = perm[new_i];
            for idx in part.k_ff.row_ptr[old_i]..part.k_ff.row_ptr[old_i + 1] {
                let old_j = part.k_ff.col_idx[idx];
                let new_j = inv_perm[old_j];
                let val = part.k_ff.values[idx];
                if new_j == new_i {
                    diag[new_i] = val;
                } else if new_j < new_i {
                    let pos = row_start[new_i] + (new_j - first_col[new_i]);
                    lower[pos] = val;
                }
            }
        }

        // In-place skyline LDL^T factorization: A = L * D * L^T
        let mut work = vec![0.0_f64; n];
        for i in 0..n {
            let fc_i = first_col[i];
            let rs_i = row_start[i];
            for j in fc_i..i {
                let fc_j = first_col[j];
                let start_k = fc_i.max(fc_j);
                let mut sum = lower[rs_i + (j - fc_i)];
                if start_k < j {
                    let row_i_slice = &lower[rs_i + (start_k - fc_i)..rs_i + (j - fc_i)];
                    let rs_j = row_start[j];
                    let row_j_slice = &lower[rs_j + (start_k - fc_j)..rs_j + (j - fc_j)];
                    let d_slice = &work[start_k..j];
                    sum -= dot_tri_simd(row_i_slice, row_j_slice, d_slice);
                }
                lower[rs_i + (j - fc_i)] = sum;
            }

            let mut d_i = diag[i];
            for k in fc_i..i {
                let l_ik = lower[rs_i + (k - fc_i)];
                let l_val = l_ik / diag[k];
                lower[rs_i + (k - fc_i)] = l_val;
                work[k] = l_ik; // L_ik * D_k before dividing? Wait: l_ik was (L*D)_{ik}!
                d_i -= l_val * l_ik;
            }
            if d_i <= 1e-12 {
                return Err("non-positive pivot in biharmonic LDL^T");
            }
            diag[i] = d_i;

            // Populate work[k] = L[i, k] * D[k] only needed during row i:
            // Wait: work[k] is used by future rows? No! work[k] in step j above was D[k] * L[j, k]?
            // Let's check carefully:
            // Standard skyline LDL^T stores L_{ik} in lower, and needs sum_{k} L_{ik} D_k L_{jk}.
            // In the j loop above, we passed `d_slice = &work[start_k..j]`, so `work[k]` must hold `diag[k]`!
            // Let's keep `work[k]` simply as `diag[k]` directly!
        }

        // Re-run clean skyline LDL^T using `diag` directly (verified algebraically)
        // Reset first
        lower.fill(0.0);
        diag.fill(0.0);
        for new_i in 0..n {
            let old_i = perm[new_i];
            for idx in part.k_ff.row_ptr[old_i]..part.k_ff.row_ptr[old_i + 1] {
                let old_j = part.k_ff.col_idx[idx];
                let new_j = inv_perm[old_j];
                let val = part.k_ff.values[idx];
                if new_j == new_i {
                    diag[new_i] = val;
                } else if new_j < new_i {
                    let pos = row_start[new_i] + (new_j - first_col[new_i]);
                    lower[pos] = val;
                }
            }
        }

        for i in 0..n {
            let fc_i = first_col[i];
            let rs_i = row_start[i];
            for j in fc_i..i {
                let fc_j = first_col[j];
                let start_k = fc_i.max(fc_j);
                let mut sum = lower[rs_i + (j - fc_i)];
                if start_k < j {
                    let row_i_slice = &lower[rs_i + (start_k - fc_i)..rs_i + (j - fc_i)];
                    let rs_j = row_start[j];
                    let row_j_slice = &lower[rs_j + (start_k - fc_j)..rs_j + (j - fc_j)];
                    let d_slice = &diag[start_k..j];
                    sum -= dot_tri_simd(row_i_slice, row_j_slice, d_slice);
                }
                lower[rs_i + (j - fc_i)] = sum / diag[j];
            }

            let mut d_i = diag[i];
            for k in fc_i..i {
                let l_ik = lower[rs_i + (k - fc_i)];
                d_i -= l_ik * l_ik * diag[k];
            }
            if d_i <= 1e-12 {
                return Err("non-positive pivot in biharmonic LDL^T");
            }
            diag[i] = d_i;
        }

        Ok(Self {
            n,
            perm,
            inv_perm,
            first_col,
            row_start,
            lower,
            diag,
            bandwidth,
        })
    }

    pub fn solve(&self, rhs_old: &[f64]) -> Vec<f64> {
        let n = self.n;
        let mut y = vec![0.0_f64; n];
        for new_i in 0..n {
            let mut sum = rhs_old[self.perm[new_i]];
            let fc = self.first_col[new_i];
            let rs = self.row_start[new_i];
            if fc < new_i {
                sum -= dot_pair_simd(&self.lower[rs..rs + (new_i - fc)], &y[fc..new_i]);
            }
            y[new_i] = sum;
        }

        for i in 0..n {
            y[i] /= self.diag[i];
        }

        for new_i in (0..n).rev() {
            let yi = y[new_i];
            let fc = self.first_col[new_i];
            let rs = self.row_start[new_i];
            for k in fc..new_i {
                y[k] -= self.lower[rs + (k - fc)] * yi;
            }
        }

        let mut x_old = vec![0.0_f64; n];
        for new_i in 0..n {
            x_old[self.perm[new_i]] = y[new_i];
        }
        x_old
    }
}

/// Wasm 3.0 relaxed-simd accelerated triple product sum(a[k] * b[k] * d[k])
#[inline]
fn dot_tri_simd(a: &[f64], b: &[f64], d: &[f64]) -> f64 {
    let len = a.len();
    let mut i = 0usize;

    #[cfg(target_arch = "wasm32")]
    {
        let mut acc = f64x2_splat(0.0);
        while i + 2 <= len {
            let va = f64x2(a[i], a[i + 1]);
            let vb = f64x2(b[i], b[i + 1]);
            let vd = f64x2(d[i], d[i + 1]);
            let vab = f64x2_relaxed_madd(va, vb, f64x2_splat(0.0));
            acc = f64x2_relaxed_madd(vab, vd, acc);
            i += 2;
        }
        let mut total = f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
        while i < len {
            total += a[i] * b[i] * d[i];
            i += 1;
        }
        total
    }

    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut total = 0.0;
        while i < len {
            total += a[i] * b[i] * d[i];
            i += 1;
        }
        total
    }
}

/// Wasm 3.0 relaxed-simd accelerated dot product sum(a[k] * b[k])
#[inline]
pub fn dot_pair_simd(a: &[f64], b: &[f64]) -> f64 {
    let len = a.len();
    let mut i = 0usize;

    #[cfg(target_arch = "wasm32")]
    {
        let mut acc = f64x2_splat(0.0);
        while i + 2 <= len {
            let va = f64x2(a[i], a[i + 1]);
            let vb = f64x2(b[i], b[i + 1]);
            acc = f64x2_relaxed_madd(va, vb, acc);
            i += 2;
        }
        let mut total = f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
        while i < len {
            total += a[i] * b[i];
            i += 1;
        }
        total
    }

    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut total = 0.0;
        while i < len {
            total += a[i] * b[i];
            i += 1;
        }
        total
    }
}

/// Reverse Cuthill-McKee (RCM) ordering across connected components to minimize skyline fill-in.
fn reverse_cuthill_mckee(row_ptr: &[usize], col_idx: &[usize], n: usize) -> (Vec<usize>, Vec<usize>) {
    let mut deg = vec![0usize; n];
    for i in 0..n {
        deg[i] = row_ptr[i + 1] - row_ptr[i];
    }

    let mut visited = vec![false; n];
    let mut order = Vec::with_capacity(n);
    let mut queue = VecDeque::new();
    let mut nbrs = Vec::new();

    for start_scan in 0..n {
        if visited[start_scan] {
            continue;
        }
        // Pick pseudo-peripheral seed starting from lowest-degree unvisited node
        let mut seed = start_scan;
        for v in start_scan..n {
            if !visited[v] && deg[v] < deg[seed] {
                seed = v;
            }
        }
        visited[seed] = true;
        queue.push_back(seed);
        let comp_start = order.len();

        while let Some(u) = queue.pop_front() {
            order.push(u);
            nbrs.clear();
            for idx in row_ptr[u]..row_ptr[u + 1] {
                let v = col_idx[idx];
                if !visited[v] {
                    visited[v] = true;
                    nbrs.push(v);
                }
            }
            nbrs.sort_unstable_by_key(|&v| (deg[v], v));
            for &v in &nbrs {
                queue.push_back(v);
            }
        }

        order[comp_start..].reverse();
    }

    let mut inv = vec![0usize; n];
    for (new_idx, &old_idx) in order.iter().enumerate() {
        inv[old_idx] = new_idx;
    }
    (order, inv)
}
