//! Sparse CSR/CSC matrix representation and normal-equations `A * D^2 * A^T` builder.

use smallvec::SmallVec;

/// Sparse matrix stored simultaneously in CSR (row-major) and CSC (col-major)
/// for fast `A * x`, `A^T * y`, and normal-equations `A * D^2 * A^T` assembly.
pub struct SparseMatrix {
    pub nrows: usize,
    pub ncols: usize,
    // CSR format
    pub row_ptr: Vec<usize>,
    pub col_idx: Vec<usize>,
    pub row_val: Vec<f64>,
    // CSC format
    pub col_ptr: Vec<usize>,
    pub row_idx: Vec<usize>,
    pub col_val: Vec<f64>,
}

impl SparseMatrix {
    /// Builds a clean CSR + CSC sparse matrix from COO triplets (merging duplicates).
    pub fn from_triplets(nrows: usize, ncols: usize, triplets: &[(usize, usize, f64)]) -> Self {
        let mut rows: Vec<Vec<(usize, f64)>> = vec![Vec::new(); nrows];
        for &(r, c, v) in triplets {
            if v != 0.0 {
                rows[r].push((c, v));
            }
        }

        let mut row_ptr = Vec::with_capacity(nrows + 1);
        let mut col_idx = Vec::with_capacity(triplets.len());
        let mut row_val = Vec::with_capacity(triplets.len());
        row_ptr.push(0);

        for r in 0..nrows {
            let rv = &mut rows[r];
            rv.sort_unstable_by_key(|&(c, _)| c);
            let mut k = 0;
            while k < rv.len() {
                let c = rv[k].0;
                let mut sum = rv[k].1;
                k += 1;
                while k < rv.len() && rv[k].0 == c {
                    sum += rv[k].1;
                    k += 1;
                }
                if sum != 0.0 {
                    col_idx.push(c);
                    row_val.push(sum);
                }
            }
            row_ptr.push(col_idx.len());
        }

        // Build CSC transpose directly from sorted CSR
        let mut col_counts = vec![0usize; ncols];
        for &c in &col_idx {
            col_counts[c] += 1;
        }
        let mut col_ptr = Vec::with_capacity(ncols + 1);
        col_ptr.push(0);
        for c in 0..ncols {
            col_ptr.push(col_ptr[c] + col_counts[c]);
        }

        let nnz = col_idx.len();
        let mut row_idx = vec![0usize; nnz];
        let mut col_val = vec![0.0_f64; nnz];
        let mut write_pos = col_ptr[..ncols].to_vec();

        for r in 0..nrows {
            for p in row_ptr[r]..row_ptr[r + 1] {
                let c = col_idx[p];
                let dst = write_pos[c];
                row_idx[dst] = r;
                col_val[dst] = row_val[p];
                write_pos[c] += 1;
            }
        }

        Self {
            nrows,
            ncols,
            row_ptr,
            col_idx,
            row_val,
            col_ptr,
            row_idx,
            col_val,
        }
    }

    /// Computes `out = A * x`.
    pub fn matvec(&self, x: &[f64], out: &mut [f64]) {
        for r in 0..self.nrows {
            let mut sum = 0.0;
            let start = self.row_ptr[r];
            let end = self.row_ptr[r + 1];
            for p in start..end {
                sum += self.row_val[p] * x[self.col_idx[p]];
            }
            out[r] = sum;
        }
    }

    /// Computes `out = A^T * y`.
    pub fn matvec_t(&self, y: &[f64], out: &mut [f64]) {
        for c in 0..self.ncols {
            let mut sum = 0.0;
            let start = self.col_ptr[c];
            let end = self.col_ptr[c + 1];
            for p in start..end {
                sum += self.col_val[p] * y[self.row_idx[p]];
            }
            out[c] = sum;
        }
    }

    /// Builds the symmetric adjacency graph (off-diagonal nonzeros) of `M = A * A^T`
    /// for Approximate Minimum Degree (AMD) fill-reducing ordering.
    pub fn normal_eq_adjacency(&self) -> Vec<SmallVec<[usize; 16]>> {
        let m = self.nrows;
        let mut adj: Vec<SmallVec<[usize; 16]>> = vec![SmallVec::new(); m];
        let mut mark = vec![usize::MAX; m];

        for r in 0..m {
            mark[r] = r;
            for p in self.row_ptr[r]..self.row_ptr[r + 1] {
                let c = self.col_idx[p];
                for q in self.col_ptr[c]..self.col_ptr[c + 1] {
                    let r2 = self.row_idx[q];
                    if mark[r2] != r {
                        mark[r2] = r;
                        adj[r].push(r2);
                    }
                }
            }
            adj[r].sort_unstable();
        }
        adj
    }
}

/// Symmetric CSC storage of the lower triangle (including diagonal) of `P * (A D^2 A^T) * P^T`.
pub struct SymPattern {
    pub n: usize,
    pub col_ptr: Vec<usize>,
    pub row_idx: Vec<usize>, // sorted ascending within each column; first entry is diagonal `j`
}

impl SymPattern {
    /// Constructs the lower-triangular CSC sparsity pattern of `P * (A * A^T) * P^T`.
    pub fn build_permuted(a: &SparseMatrix, iperm: &[usize]) -> Self {
        let m = a.nrows;
        let mut cols: Vec<SmallVec<[usize; 16]>> = vec![SmallVec::new(); m];
        let mut mark = vec![usize::MAX; m];

        // Iterate over original rows `r`, mapped to permuted index `pr = iperm[r]`
        for r in 0..m {
            let pr = iperm[r];
            cols[pr].push(pr); // diagonal always present
            mark[pr] = r;
            for p in a.row_ptr[r]..a.row_ptr[r + 1] {
                let c = a.col_idx[p];
                for q in a.col_ptr[c]..a.col_ptr[c + 1] {
                    let r2 = a.row_idx[q];
                    let pr2 = iperm[r2];
                    if pr2 > pr && mark[pr2] != r {
                        mark[pr2] = r;
                        cols[pr].push(pr2);
                    }
                }
            }
        }

        let mut col_ptr = Vec::with_capacity(m + 1);
        let mut row_idx = Vec::new();
        col_ptr.push(0);
        for j in 0..m {
            cols[j].sort_unstable();
            row_idx.extend_from_slice(&cols[j]);
            col_ptr.push(row_idx.len());
        }

        Self {
            n: m,
            col_ptr,
            row_idx,
        }
    }

    /// Assembles numerical values of lower-triangular `P * (A * diag(d2) * A^T + reg*I) * P^T`.
    pub fn assemble_normal_eq(
        &self,
        a: &SparseMatrix,
        d2: &[f64],
        iperm: &[usize],
        reg: f64,
        out_vals: &mut [f64],
    ) {
        out_vals.fill(0.0);
        let m = self.n;

        // Add diagonal regularization
        for j in 0..m {
            out_vals[self.col_ptr[j]] = reg;
        }

        // Accumulate rank-1 outer products: sum_k d2[k] * (P A_{:,k}) (P A_{:,k})^T
        let mut col_entries: SmallVec<[(usize, f64); 16]> = SmallVec::new();
        for k in 0..a.ncols {
            let w = d2[k];
            if w <= 0.0 {
                continue;
            }
            col_entries.clear();
            for p in a.col_ptr[k]..a.col_ptr[k + 1] {
                let pr = iperm[a.row_idx[p]];
                col_entries.push((pr, a.col_val[p]));
            }
            // Sort by permuted row so inner loop populates lower triangle (row >= col) cleanly
            col_entries.sort_unstable_by_key(|&(pr, _)| pr);

            let len = col_entries.len();
            for ia in 0..len {
                let (j, vj) = col_entries[ia];
                let wvj = w * vj;
                let start = self.col_ptr[j];
                let end = self.col_ptr[j + 1];
                let rslice = &self.row_idx[start..end];

                // Diagonal entry is always at `start`
                out_vals[start] += wvj * vj;

                // Off-diagonal entries in column j (sorted merge scan)
                let mut ptr = 1usize;
                for ib in (ia + 1)..len {
                    let (i, vi) = col_entries[ib];
                    while ptr < rslice.len() && rslice[ptr] < i {
                        ptr += 1;
                    }
                    if ptr < rslice.len() && rslice[ptr] == i {
                        out_vals[start + ptr] += wvj * vi;
                        ptr += 1;
                    }
                }
            }
        }
    }
}
