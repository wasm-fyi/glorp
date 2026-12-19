module sparse_cholesky;

import arena;
import cotan;

private enum size_t NONE = size_t.max;

struct SparseCholesky {
    size_t n;
    size_t[] perm;      // perm[new_i] = old_i
    size_t[] inv_perm;  // inv_perm[old_i] = new_i
    size_t[] l_rowptr;
    uint[] l_colidx;
    double[] l_vals;
    double[] l_diag;
    size_t nnz_l;
    F64x2[] work2;
    bool ok;
}

private struct ColVal {
    uint col;
    double val;
}

private void sortColVal(ColVal[] arr) @nogc nothrow {
    size_t n = arr.length;
    for (size_t i = 1; i < n; i++) {
        ColVal key = arr[i];
        size_t j = i;
        while (j > 0 && arr[j - 1].col > key.col) {
            arr[j] = arr[j - 1];
            j--;
        }
        arr[j] = key;
    }
}

private void computeRCM(
    Arena* a,
    size_t n,
    const size_t[] rowptr,
    const uint[] colidx,
    size_t[] perm,
    size_t[] inv_perm
) @nogc nothrow {
    auto visited = a.allocZero!ubyte(n);
    auto dist = a.alloc!uint(n);
    auto queue = a.alloc!size_t(n);
    auto deg = a.alloc!size_t(n);
    for (size_t i = 0; i < n; i++) deg[i] = rowptr[i + 1] - rowptr[i];

    // George-Liu pseudo-peripheral start node (3 BFS passes)
    size_t start = 0;
    for (size_t i = 1; i < n; i++) {
        if (deg[i] < deg[start]) start = i;
    }

    for (uint iter = 0; iter < 3; iter++) {
        for (size_t i = 0; i < n; i++) dist[i] = uint.max;
        size_t head = 0, tail = 0;
        queue[tail++] = start;
        dist[start] = 0;
        uint max_d = 0;
        while (head < tail) {
            size_t u = queue[head++];
            uint du = dist[u];
            if (du > max_d) max_d = du;
            for (size_t k = rowptr[u]; k < rowptr[u + 1]; k++) {
                uint v = colidx[k];
                if (dist[v] == uint.max) {
                    dist[v] = du + 1;
                    queue[tail++] = v;
                }
            }
        }
        size_t best = start;
        size_t best_deg = size_t.max;
        for (size_t qi = 0; qi < tail; qi++) {
            size_t u = queue[qi];
            if (dist[u] == max_d && deg[u] < best_deg) {
                best_deg = deg[u];
                best = u;
            }
        }
        if (best == start) break;
        start = best;
    }

    size_t out_idx = 0;
    size_t[64] nbrs;
    size_t seed = start;
    while (out_idx < n) {
        if (visited[seed] != 0) {
            size_t best = NONE;
            for (size_t i = 0; i < n; i++) {
                if (visited[i] == 0 && (best == NONE || deg[i] < deg[best])) best = i;
            }
            if (best == NONE) break;
            seed = best;
        }
        size_t head = 0, tail = 0;
        visited[seed] = 1;
        queue[tail++] = seed;
        while (head < tail) {
            size_t u = queue[head++];
            perm[out_idx++] = u;

            size_t cnt = 0;
            for (size_t k = rowptr[u]; k < rowptr[u + 1]; k++) {
                uint v = colidx[k];
                if (visited[v] == 0 && cnt < 64) {
                    visited[v] = 1;
                    nbrs[cnt++] = v;
                }
            }
            // Insertion sort neighbors by ascending degree
            for (size_t i = 1; i < cnt; i++) {
                size_t key = nbrs[i];
                size_t j = i;
                while (j > 0 && (deg[nbrs[j - 1]] > deg[key] ||
                                 (deg[nbrs[j - 1]] == deg[key] && nbrs[j - 1] > key))) {
                    nbrs[j] = nbrs[j - 1];
                    j--;
                }
                nbrs[j] = key;
            }
            for (size_t j = 0; j < cnt; j++) queue[tail++] = nbrs[j];
        }
    }

    // Reverse the Cuthill-McKee ordering
    size_t l = 0, r = n - 1;
    while (l < r) {
        size_t tmp = perm[l];
        perm[l] = perm[r];
        perm[r] = tmp;
        l++;
        r--;
    }
    for (size_t i = 0; i < n; i++) inv_perm[perm[i]] = i;
}

/// Factorize symmetric positive-definite matrix A into P * A * P^T = L * L^T
/// using George-Liu + RCM ordering, exact elimination tree, and up-looking sparse Cholesky.
SparseCholesky factorizeSPD(Arena* a, const SymCSR* A) @nogc nothrow {
    SparseCholesky sc;
    sc.ok = false;
    size_t n = A.n;
    sc.n = n;

    auto perm = a.alloc!size_t(n);
    auto inv_perm = a.alloc!size_t(n);
    computeRCM(a, n, A.rowptr, A.colidx, perm, inv_perm);

    // Build permuted strictly lower-triangular CSR of P * A * P^T
    auto a_rowptr = a.alloc!size_t(n + 1);
    a_rowptr[0] = 0;
    for (size_t i = 0; i < n; i++) {
        size_t old_i = perm[i];
        size_t cnt = 0;
        for (size_t k = A.rowptr[old_i]; k < A.rowptr[old_i + 1]; k++) {
            if (inv_perm[A.colidx[k]] < i) cnt++;
        }
        a_rowptr[i + 1] = a_rowptr[i] + cnt;
    }
    size_t a_nnz = a_rowptr[n];
    auto a_colidx = a.alloc!uint(a_nnz);
    auto a_vals = a.alloc!double(a_nnz);
    auto a_diag = a.alloc!double(n);

    ColVal[64] row_tmp;
    for (size_t i = 0; i < n; i++) {
        size_t old_i = perm[i];
        a_diag[i] = A.diag[old_i];
        size_t cnt = 0;
        for (size_t k = A.rowptr[old_i]; k < A.rowptr[old_i + 1]; k++) {
            size_t new_j = inv_perm[A.colidx[k]];
            if (new_j < i && cnt < 64) {
                row_tmp[cnt++] = ColVal(cast(uint)new_j, A.vals[k]);
            }
        }
        sortColVal(row_tmp[0 .. cnt]);
        size_t base = a_rowptr[i];
        for (size_t k = 0; k < cnt; k++) {
            a_colidx[base + k] = row_tmp[k].col;
            a_vals[base + k] = row_tmp[k].val;
        }
    }

    // Exact symbolic elimination tree + row nonzero counts (Davis cs_etree + cs_ereach)
    auto etree = a.alloc!size_t(n);
    auto mark = a.alloc!size_t(n);
    for (size_t i = 0; i < n; i++) {
        etree[i] = NONE;
        mark[i] = NONE;
    }
    auto l_rowptr = a.alloc!size_t(n + 1);
    l_rowptr[0] = 0;

    for (size_t i = 0; i < n; i++) {
        mark[i] = i;
        size_t row_nnz = 0;
        for (size_t k = a_rowptr[i]; k < a_rowptr[i + 1]; k++) {
            size_t p = a_colidx[k];
            while (p < i && mark[p] != i) {
                mark[p] = i;
                row_nnz++;
                if (etree[p] == NONE) {
                    etree[p] = i;
                    break;
                }
                p = etree[p];
            }
        }
        l_rowptr[i + 1] = l_rowptr[i] + row_nnz;
    }

    size_t nnz_l = l_rowptr[n];
    auto l_colidx = a.alloc!uint(nnz_l);
    auto l_vals = a.alloc!double(nnz_l);
    auto l_diag = a.alloc!double(n);
    auto work2 = a.alloc!F64x2(n);
    if (l_colidx is null || l_vals is null || work2 is null) return sc;

    // Numeric up-looking sparse Cholesky factorization
    auto x_acc = a.allocZero!double(n);
    auto pattern = a.alloc!uint(n);
    for (size_t i = 0; i < n; i++) mark[i] = NONE;

    for (size_t i = 0; i < n; i++) {
        mark[i] = i;
        size_t plen = 0;
        for (size_t k = a_rowptr[i]; k < a_rowptr[i + 1]; k++) {
            uint col = a_colidx[k];
            x_acc[col] = a_vals[k];
            size_t p = col;
            while (p < i && mark[p] != i) {
                mark[p] = i;
                pattern[plen++] = cast(uint)p;
                if (etree[p] == NONE) break;
                p = etree[p];
            }
        }
        sortU32(pattern[0 .. plen]);

        size_t base = l_rowptr[i];
        double diag_acc = 0.0;
        for (size_t idx = 0; idx < plen; idx++) {
            size_t j = pattern[idx];
            double sum = x_acc[j];
            size_t rs = l_rowptr[j];
            size_t re = l_rowptr[j + 1];
            for (size_t kk = rs; kk < re; kk++) {
                sum = dfma(-l_vals[kk], x_acc[l_colidx[kk]], sum);
            }
            double lij = sum / l_diag[j];
            x_acc[j] = lij;
            l_colidx[base + idx] = cast(uint)j;
            l_vals[base + idx] = lij;
            diag_acc = dfma(lij, lij, diag_acc);
        }

        double d_rem = a_diag[i] - diag_acc;
        if (d_rem <= 1e-15) return sc;
        l_diag[i] = dsqrt(d_rem);

        for (size_t idx = 0; idx < plen; idx++) {
            x_acc[pattern[idx]] = 0.0;
        }
    }

    sc.perm = perm;
    sc.inv_perm = inv_perm;
    sc.l_rowptr = l_rowptr;
    sc.l_colidx = l_colidx;
    sc.l_vals = l_vals;
    sc.l_diag = l_diag;
    sc.nnz_l = nnz_l;
    sc.work2 = work2;
    sc.ok = true;
    return sc;
}

/// Solve A * x0 = b0 and A * x1 = b1 simultaneously using SIMD F64x2 + relaxed-simd FMA
/// forward and backward triangular substitution over the prefactored Cholesky L.
void solve2(
    const SparseCholesky* sc,
    const double[] b0,
    const double[] b1,
    double[] x0,
    double[] x1
) @nogc nothrow {
    size_t n = sc.n;
    F64x2[] w = cast(F64x2[])sc.work2;

    // 1. Permute both RHS vectors into interleaved F64x2 work buffer
    for (size_t i = 0; i < n; i++) {
        size_t old_i = sc.perm[i];
        w[i] = make2(b0[old_i], b1[old_i]);
    }

    // 2. Forward substitution: L * y = P * b
    for (size_t i = 0; i < n; i++) {
        F64x2 s = w[i];
        size_t rs = sc.l_rowptr[i];
        size_t re = sc.l_rowptr[i + 1];
        for (size_t k = rs; k < re; k++) {
            s = fma2(splat2(-sc.l_vals[k]), w[sc.l_colidx[k]], s);
        }
        w[i] = s * splat2(1.0 / sc.l_diag[i]);
    }

    // 3. Backward substitution: L^T * z = y
    for (size_t i = n; i > 0; ) {
        i--;
        F64x2 zi = w[i] * splat2(1.0 / sc.l_diag[i]);
        w[i] = zi;
        size_t rs = sc.l_rowptr[i];
        size_t re = sc.l_rowptr[i + 1];
        for (size_t k = rs; k < re; k++) {
            size_t col = sc.l_colidx[k];
            w[col] = fma2(splat2(-sc.l_vals[k]), zi, w[col]);
        }
    }

    // 4. Unpermute back into x0, x1
    for (size_t i = 0; i < n; i++) {
        size_t old_i = sc.perm[i];
        x0[old_i] = w[i][0];
        x1[old_i] = w[i][1];
    }
}
