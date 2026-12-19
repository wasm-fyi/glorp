#include "lp.h"
#include <string.h>
#include <wasm_simd128.h>

/* ============================================================================
 * Relaxed-SIMD f64x2 vector kernels (Wasm 3.0 relaxed-simd + simd128)
 * ============================================================================ */
double simd_dot_f64(const double *a, const double *b, int n) {
    v128_t acc0 = wasm_f64x2_splat(0.0);
    v128_t acc1 = wasm_f64x2_splat(0.0);
    int i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t va0 = wasm_v128_load(a + i);
        v128_t vb0 = wasm_v128_load(b + i);
        v128_t va1 = wasm_v128_load(a + i + 2);
        v128_t vb1 = wasm_v128_load(b + i + 2);
        acc0 = wasm_f64x2_relaxed_madd(va0, vb0, acc0);
        acc1 = wasm_f64x2_relaxed_madd(va1, vb1, acc1);
    }
    acc0 = wasm_f64x2_add(acc0, acc1);
    double sum = wasm_f64x2_extract_lane(acc0, 0) + wasm_f64x2_extract_lane(acc0, 1);
    for (; i < n; i++) {
        sum += a[i] * b[i];
    }
    return sum;
}

void simd_axpy_f64(double *y, double alpha, const double *x, int n) {
    v128_t va = wasm_f64x2_splat(alpha);
    int i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vx0 = wasm_v128_load(x + i);
        v128_t vy0 = wasm_v128_load(y + i);
        v128_t vx1 = wasm_v128_load(x + i + 2);
        v128_t vy1 = wasm_v128_load(y + i + 2);
        wasm_v128_store(y + i, wasm_f64x2_relaxed_madd(va, vx0, vy0));
        wasm_v128_store(y + i + 2, wasm_f64x2_relaxed_madd(va, vx1, vy1));
    }
    for (; i < n; i++) {
        y[i] += alpha * x[i];
    }
}

/* ============================================================================
 * SparseVec helpers
 * ============================================================================ */
static inline void svec_push(SparseVec *v, int idx, double val) {
    if (v->len >= v->cap) {
        int ncap = v->cap ? v->cap * 2 : 8;
        SparseEntry *ne = (SparseEntry *)glorp_malloc((size_t)ncap * sizeof(SparseEntry));
        if (v->len > 0 && v->entries) {
            memcpy(ne, v->entries, (size_t)v->len * sizeof(SparseEntry));
        }
        v->entries = ne;
        v->cap = ncap;
    }
    v->entries[v->len].idx = idx;
    v->entries[v->len].val = val;
    v->len++;
}

static inline void svec_set_or_erase(SparseVec *v, int col_id, double val) {
    int keep = (fabs(val) > LP_DROP_TOL);
    for (int i = 0; i < v->len; i++) {
        if (v->entries[i].idx == col_id) {
            if (keep) {
                v->entries[i].val = val;
            } else {
                v->entries[i] = v->entries[v->len - 1];
                v->len--;
            }
            return;
        }
    }
    if (keep) {
        svec_push(v, col_id, val);
    }
}

static inline void lu_ensure_l_cap(LuFactor *lu, int need) {
    if (need <= lu->l_cap) return;
    int ncap = lu->l_cap ? lu->l_cap * 2 : 256;
    while (ncap < need) ncap *= 2;
    int *ni = (int *)glorp_malloc((size_t)ncap * sizeof(int));
    double *nv = (double *)glorp_malloc((size_t)ncap * sizeof(double));
    if (lu->l_nnz > 0) {
        memcpy(ni, lu->l_row_idx, (size_t)lu->l_nnz * sizeof(int));
        memcpy(nv, lu->l_val, (size_t)lu->l_nnz * sizeof(double));
    }
    lu->l_row_idx = ni;
    lu->l_val = nv;
    lu->l_cap = ncap;
}

static inline void lu_ensure_ft_cap(LuFactor *lu, int need) {
    if (need <= lu->ft_pool_cap) return;
    int ncap = lu->ft_pool_cap ? lu->ft_pool_cap * 2 : 512;
    while (ncap < need) ncap *= 2;
    SparseEntry *ne = (SparseEntry *)glorp_malloc((size_t)ncap * sizeof(SparseEntry));
    if (lu->ft_pool_len > 0) {
        memcpy(ne, lu->ft_pool, (size_t)lu->ft_pool_len * sizeof(SparseEntry));
    }
    lu->ft_pool = ne;
    lu->ft_pool_cap = ncap;
}

void lu_init(LuFactor *lu, int m) {
    memset(lu, 0, sizeof(LuFactor));
    lu->m = m;
    lu->perm_to_row = (int *)glorp_calloc((size_t)m, sizeof(int));
    lu->row_to_perm = (int *)glorp_calloc((size_t)m, sizeof(int));
    lu->col_to_basis = (int *)glorp_calloc((size_t)m, sizeof(int));
    lu->basis_to_col = (int *)glorp_calloc((size_t)m, sizeof(int));
    lu->ord = (int *)glorp_calloc((size_t)m, sizeof(int));
    lu->rank = (int *)glorp_calloc((size_t)m, sizeof(int));
    lu->l_col_ptr = (int *)glorp_calloc((size_t)(m + 1), sizeof(int));
    lu->l_cap = m * 8 + 64;
    lu->l_row_idx = (int *)glorp_malloc((size_t)lu->l_cap * sizeof(int));
    lu->l_val = (double *)glorp_malloc((size_t)lu->l_cap * sizeof(double));
    lu->u_diag = (double *)glorp_calloc((size_t)m, sizeof(double));
    lu->u_rows = (SparseVec *)glorp_calloc((size_t)m, sizeof(SparseVec));
    for (int i = 0; i < m; i++) {
        lu->u_rows[i].cap = 16;
        lu->u_rows[i].entries = (SparseEntry *)glorp_malloc(16 * sizeof(SparseEntry));
    }
    lu->ft_pool_cap = m * 12 + 128;
    lu->ft_pool = (SparseEntry *)glorp_malloc((size_t)lu->ft_pool_cap * sizeof(SparseEntry));
    lu->w_tmp = (double *)glorp_calloc((size_t)m, sizeof(double));
    lu->x_tmp = (double *)glorp_calloc((size_t)m, sizeof(double));
    lu->spike = (double *)glorp_calloc((size_t)m, sizeof(double));
    lu->mark = (int *)glorp_calloc((size_t)m, sizeof(int));
    lu->mark_stamp = 1;
}

/* ============================================================================
 * Markowitz Sparse LU Factorization of Basis B = [A[:, basis[0..m-1]]]
 * Produces P B Q = L U with minimum-degree Markowitz pivot ordering + threshold
 * partial pivoting (|a_ij| >= u * col_max_j).
 * ============================================================================ */
int lu_factorize(LuFactor *lu, const LpModel *lp, const int *basis) {
    const int m = lu->m;

    /* Workspace: active submatrix in dense-row + active row/col counts for clean
     * Markowitz minimum-degree pivoting without O(m^2) dynamic list fragmentation.
     * For Netlib-scale bases m <= 256, active row-wise dense + sparsity counts
     * lets us vectorize elimination with relaxed-SIMD while computing exact
     * Markowitz (r_i - 1)*(c_j - 1) pivot selection and storing compact sparse L, U!
     */
    double *mat = (double *)glorp_calloc((size_t)m * (size_t)m, sizeof(double));
    int *row_cnt = (int *)glorp_calloc((size_t)m, sizeof(int));
    int *col_cnt = (int *)glorp_calloc((size_t)m, sizeof(int));
    uint8_t *row_done = (uint8_t *)glorp_calloc((size_t)m, sizeof(uint8_t));
    uint8_t *col_done = (uint8_t *)glorp_calloc((size_t)m, sizeof(uint8_t));
    int *piv_row = (int *)glorp_malloc((size_t)m * sizeof(int));
    int *piv_col = (int *)glorp_malloc((size_t)m * sizeof(int));

    /* Scatter basis columns from CSC A */
    for (int j = 0; j < m; j++) {
        int col = basis[j];
        for (int p = lp->col_ptr[col]; p < lp->col_ptr[col + 1]; p++) {
            int r = lp->row_idx[p];
            double v = lp->val[p];
            if (fabs(v) > LP_DROP_TOL) {
                mat[(size_t)r * (size_t)m + (size_t)j] = v;
                row_cnt[r]++;
                col_cnt[j]++;
            }
        }
    }

    /* Temp storage for raw L entries (in original row indices, mapped to perm after) */
    int *raw_l_ptr = (int *)glorp_calloc((size_t)(m + 1), sizeof(int));
    int raw_l_cap = m * 8 + 64;
    int *raw_l_row = (int *)glorp_malloc((size_t)raw_l_cap * sizeof(int));
    double *raw_l_val = (double *)glorp_malloc((size_t)raw_l_cap * sizeof(double));
    int raw_l_nnz = 0;

    for (int k = 0; k < m; k++) {
        int best_r = -1;
        int best_c = -1;
        int best_cost = 0x7FFFFFFF;
        double best_abs = 0.0;

        /* Step 1: Markowitz pivot selection with threshold column pivoting */
        for (int pass = 0; pass < 2 && best_r < 0; pass++) {
            double thresh = (pass == 0) ? LP_MARKOWITZ_U : 1e-4;
            for (int j = 0; j < m; j++) {
                if (col_done[j] || col_cnt[j] == 0) continue;
                /* Early exit if column count cannot beat current best Markowitz cost */
                if (best_cost == 0) break;

                double col_max = 0.0;
                for (int i = 0; i < m; i++) {
                    if (row_done[i]) continue;
                    double a = fabs(mat[(size_t)i * (size_t)m + (size_t)j]);
                    if (a > col_max) col_max = a;
                }
                if (col_max < LP_PIVOT_TOL * 1e-4) continue;
                double min_piv = thresh * col_max;
                if (min_piv < LP_PIVOT_TOL * 1e-3) min_piv = LP_PIVOT_TOL * 1e-3;

                int cj = col_cnt[j] - 1;
                for (int i = 0; i < m; i++) {
                    if (row_done[i]) continue;
                    double a = fabs(mat[(size_t)i * (size_t)m + (size_t)j]);
                    if (a < min_piv) continue;
                    int cost = (row_cnt[i] - 1) * cj;
                    if (cost < best_cost || (cost == best_cost && a > best_abs)) {
                        best_cost = cost;
                        best_r = i;
                        best_c = j;
                        best_abs = a;
                    }
                }
            }
        }

        if (best_r < 0 || best_abs < 1e-12) {
            lu->valid = 0;
            return -1;
        }

        piv_row[k] = best_r;
        piv_col[k] = best_c;
        row_done[best_r] = 1;
        col_done[best_c] = 1;

        double *prow = mat + (size_t)best_r * (size_t)m;
        double piv = prow[best_c];
        lu->u_diag[k] = piv;

        /* Collect active columns in pivot row (excluding best_c) */
        int active_cols[256];
        int n_ac = 0;
        for (int j = 0; j < m; j++) {
            if (!col_done[j] && fabs(prow[j]) > LP_DROP_TOL) {
                active_cols[n_ac++] = j;
                col_cnt[j]--; /* pivot row is leaving active submatrix */
            }
        }

        /* Eliminate column best_c from all remaining active rows */
        raw_l_ptr[k] = raw_l_nnz;
        for (int i = 0; i < m; i++) {
            if (row_done[i]) continue;
            double *rrow = mat + (size_t)i * (size_t)m;
            double a_ic = rrow[best_c];
            if (fabs(a_ic) <= LP_DROP_TOL) continue;

            double mult = a_ic / piv;
            rrow[best_c] = 0.0;
            row_cnt[i]--;

            /* Record L multiplier */
            if (raw_l_nnz >= raw_l_cap) {
                raw_l_cap *= 2;
                int *nr = (int *)glorp_malloc((size_t)raw_l_cap * sizeof(int));
                double *nv = (double *)glorp_malloc((size_t)raw_l_cap * sizeof(double));
                memcpy(nr, raw_l_row, (size_t)raw_l_nnz * sizeof(int));
                memcpy(nv, raw_l_val, (size_t)raw_l_nnz * sizeof(double));
                raw_l_row = nr;
                raw_l_val = nv;
            }
            raw_l_row[raw_l_nnz] = i;
            raw_l_val[raw_l_nnz] = mult;
            raw_l_nnz++;

            /* Sparse-driven row elimination rrow[j] -= mult * prow[j] */
            for (int t = 0; t < n_ac; t++) {
                int j = active_cols[t];
                double old_v = rrow[j];
                int was_nz = (fabs(old_v) > LP_DROP_TOL);
                double new_v = old_v - mult * prow[j];
                int is_nz = (fabs(new_v) > LP_DROP_TOL);
                rrow[j] = is_nz ? new_v : 0.0;
                if (!was_nz && is_nz) {
                    row_cnt[i]++;
                    col_cnt[j]++;
                } else if (was_nz && !is_nz) {
                    row_cnt[i]--;
                    col_cnt[j]--;
                }
            }
        }
        raw_l_ptr[k + 1] = raw_l_nnz;
    }

    /* Build permutations & pack sparse L (in permuted row coords) and sparse U */
    for (int k = 0; k < m; k++) {
        lu->perm_to_row[k] = piv_row[k];
        lu->row_to_perm[piv_row[k]] = k;
        lu->col_to_basis[k] = piv_col[k];
        lu->basis_to_col[piv_col[k]] = k;
        lu->ord[k] = k;
        lu->rank[k] = k;
    }

    lu_ensure_l_cap(lu, raw_l_nnz + 1);
    lu->l_nnz = raw_l_nnz;
    for (int k = 0; k <= m; k++) {
        lu->l_col_ptr[k] = raw_l_ptr[k];
    }
    for (int p = 0; p < raw_l_nnz; p++) {
        lu->l_row_idx[p] = lu->row_to_perm[raw_l_row[p]];
        lu->l_val[p] = raw_l_val[p];
    }

    /* Pack strictly upper-triangular sparse rows of U (indexed by permuted col id 0..m-1) */
    int u_nnz = m;
    for (int k = 0; k < m; k++) {
        lu->u_rows[k].len = 0;
        const double *prow = mat + (size_t)piv_row[k] * (size_t)m;
        for (int c_perm = k + 1; c_perm < m; c_perm++) {
            double v = prow[piv_col[c_perm]];
            if (fabs(v) > LP_DROP_TOL) {
                svec_push(&lu->u_rows[k], c_perm, v);
                u_nnz++;
            }
        }
    }

    lu->num_ft = 0;
    lu->ft_pool_len = 0;
    lu->valid = 1;
    lu->refactor_count++;
    lu->total_l_nnz += raw_l_nnz;
    lu->total_u_nnz += u_nnz;
    return 0;
}

/* ============================================================================
 * FTRAN: Solve B d = rhs  (where M_t B Q_t = U_t, M_t = R_t ... R_1 L_0^-1 P_0)
 * Optionally saves w = M_t * rhs for Forrest-Tomlin update!
 * ============================================================================ */
void lu_ftran(LuFactor *lu, const double *rhs, double *out, double *save_w) {
    const int m = lu->m;
    double *y = lu->w_tmp;
    double *x = lu->x_tmp;

    /* 1. y = P_0 * rhs */
    for (int k = 0; k < m; k++) {
        y[k] = rhs[lu->perm_to_row[k]];
    }

    /* 2. Forward solve L_0^-1 * y */
    for (int k = 0; k < m; k++) {
        double yk = y[k];
        if (yk == 0.0) continue;
        int start = lu->l_col_ptr[k];
        int end = lu->l_col_ptr[k + 1];
        for (int p = start; p < end; p++) {
            y[lu->l_row_idx[p]] -= lu->l_val[p] * yk;
        }
    }

    /* 3. Apply Forrest-Tomlin row-etas R_1 .. R_t in forward order */
    for (int s = 0; s < lu->num_ft; s++) {
        int tr = lu->ft_etas[s].target_row;
        int st = lu->ft_etas[s].start;
        int len = lu->ft_etas[s].len;
        double acc = y[tr];
        const SparseEntry *e = lu->ft_pool + st;
        for (int p = 0; p < len; p++) {
            acc -= e[p].val * y[e[p].idx];
        }
        y[tr] = acc;
    }

    if (save_w) {
        memcpy(save_w, y, (size_t)m * sizeof(double));
    }

    /* 4. Backward solve U_t x = y in reverse triangular order ord[m-1 .. 0] */
    for (int a = m - 1; a >= 0; a--) {
        int r = lu->ord[a];
        double sum = y[r];
        const SparseVec *ur = &lu->u_rows[r];
        for (int p = 0; p < ur->len; p++) {
            sum -= ur->entries[p].val * x[ur->entries[p].idx];
        }
        x[r] = sum / lu->u_diag[r];
    }

    /* 5. Unpermute columns to basis positions: out[col_to_basis[c]] = x[c] */
    for (int c = 0; c < m; c++) {
        out[lu->col_to_basis[c]] = x[c];
    }
}

/* ============================================================================
 * BTRAN: Solve B^T pi = rhs
 *   B^T = Q_t^-T U_t^T M_t^-T  =>  pi = M_t^T U_t^-T Q_t^T rhs
 * ============================================================================ */
void lu_btran(LuFactor *lu, const double *rhs, double *out) {
    const int m = lu->m;
    double *y = lu->w_tmp;

    /* 1. y = Q_t^T rhs */
    for (int c = 0; c < m; c++) {
        y[c] = rhs[lu->col_to_basis[c]];
    }

    /* 2. Forward solve U_t^T y = z in forward triangular order ord[0 .. m-1] */
    for (int a = 0; a < m; a++) {
        int r = lu->ord[a];
        double yr = y[r];
        if (yr == 0.0) continue;
        yr /= lu->u_diag[r];
        y[r] = yr;
        const SparseVec *ur = &lu->u_rows[r];
        for (int p = 0; p < ur->len; p++) {
            y[ur->entries[p].idx] -= ur->entries[p].val * yr;
        }
    }

    /* 3. Apply FT row-eta transposes R_t^T .. R_1^T in reverse order */
    for (int s = lu->num_ft - 1; s >= 0; s--) {
        int tr = lu->ft_etas[s].target_row;
        double ytr = y[tr];
        if (ytr == 0.0) continue;
        int st = lu->ft_etas[s].start;
        int len = lu->ft_etas[s].len;
        const SparseEntry *e = lu->ft_pool + st;
        for (int p = 0; p < len; p++) {
            y[e[p].idx] -= e[p].val * ytr;
        }
    }

    /* 4. Backward solve L_0^-T in reverse column order k = m-1 .. 0 */
    for (int k = m - 1; k >= 0; k--) {
        int start = lu->l_col_ptr[k];
        int end = lu->l_col_ptr[k + 1];
        if (start == end) continue;
        double acc = y[k];
        for (int p = start; p < end; p++) {
            acc -= lu->l_val[p] * y[lu->l_row_idx[p]];
        }
        y[k] = acc;
    }

    /* 5. Unpermute rows: out[perm_to_row[k]] = y[k] */
    for (int k = 0; k < m; k++) {
        out[lu->perm_to_row[k]] = y[k];
    }
}

/* ============================================================================
 * Forrest-Tomlin Basis Update:
 * Replaces basis position `leave_pos` with transformed entering column `w_enter`.
 * Returns 0 on success, -1 if pivot is too small or eta limit reached (-> refactor).
 * ============================================================================ */
int lu_update_ft(LuFactor *lu, int leave_pos, const double *w_enter) {
    const int m = lu->m;
    if (lu->num_ft >= LP_MAX_FT_UPDATES) {
        return -1;
    }

    int r_p = lu->basis_to_col[leave_pos];
    int pos = lu->rank[r_p];

    /* Load existing off-diagonal entries of row r_p into dense spike workspace */
    double *spike = lu->spike;
    memset(spike, 0, (size_t)m * sizeof(double));
    const SparseVec *old_row = &lu->u_rows[r_p];
    for (int i = 0; i < old_row->len; i++) {
        spike[old_row->entries[i].idx] = old_row->entries[i].val;
    }
    spike[r_p] = w_enter[r_p];

    /* Cyclically shift r_p to the end of the triangular order ord[m-1] */
    for (int a = pos; a < m - 1; a++) {
        int id = lu->ord[a + 1];
        lu->ord[a] = id;
        lu->rank[id] = a;
    }
    lu->ord[m - 1] = r_p;
    lu->rank[r_p] = m - 1;

    /* Replace column r_p in all other rows of U with w_enter[r] */
    for (int r = 0; r < m; r++) {
        if (r == r_p) continue;
        svec_set_or_erase(&lu->u_rows[r], r_p, w_enter[r]);
    }

    /* Eliminate subdiagonal row spike across a = pos .. m-2, building FT row-eta */
    int ft_start = lu->ft_pool_len;
    for (int a = pos; a < m - 1; a++) {
        int j = lu->ord[a];
        double sj = spike[j];
        if (fabs(sj) <= LP_DROP_TOL) continue;

        double mult = sj / lu->u_diag[j];
        if (fabs(mult) > 1e8) {
            /* Growth guard: trigger fresh Markowitz refactorization */
            return -1;
        }
        spike[j] = 0.0;

        lu_ensure_ft_cap(lu, lu->ft_pool_len + 1);
        lu->ft_pool[lu->ft_pool_len].idx = j;
        lu->ft_pool[lu->ft_pool_len].val = mult;
        lu->ft_pool_len++;

        /* Subtract mult * U[j, :] (note U[j, r_p] already holds w_enter[j]!) */
        const SparseVec *uj = &lu->u_rows[j];
        for (int t = 0; t < uj->len; t++) {
            spike[uj->entries[t].idx] -= mult * uj->entries[t].val;
        }
    }

    double new_diag = spike[r_p];
    if (fabs(new_diag) < LP_PIVOT_TOL * 1e-2) {
        return -1;
    }

    lu->u_diag[r_p] = new_diag;
    lu->u_rows[r_p].len = 0; /* row r_p is now last in ord -> zero off-diagonal entries */

    lu->ft_etas[lu->num_ft].target_row = r_p;
    lu->ft_etas[lu->num_ft].start = ft_start;
    lu->ft_etas[lu->num_ft].len = lu->ft_pool_len - ft_start;
    lu->num_ft++;
    lu->ft_update_count++;
    return 0;
}
