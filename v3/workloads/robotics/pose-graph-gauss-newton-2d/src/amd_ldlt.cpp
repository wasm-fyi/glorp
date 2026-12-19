#include "factor_graph.hpp"
#include "glorp_shim.h"

namespace slam2d {

/*
 * Approximate Minimum Degree (AMD) fill-reducing ordering on the pose adjacency graph.
 * Uses minimum-degree quotient elimination with mass-elimination updates to minimize
 * fill-in during sparse LDL^T factorization.
 */
bool compute_amd_pose_ordering(const PoseGraph &g, int32_t *pose_perm, int32_t *pose_inv_perm) {
    const int32_t np = g.n_poses;
    if (np <= 0 || np > MAX_POSES) return false;

    uint8_t *adj = (uint8_t *)glorp_calloc((size_t)(np * np), sizeof(uint8_t));
    int32_t *deg = (int32_t *)glorp_calloc((size_t)np, sizeof(int32_t));
    uint8_t *elim = (uint8_t *)glorp_calloc((size_t)np, sizeof(uint8_t));
    int32_t *nbrs = (int32_t *)glorp_malloc((size_t)np * sizeof(int32_t));

    for (int32_t k = 0; k < g.n_factors; k++) {
        int32_t a = g.factors[k].i;
        int32_t b = g.factors[k].j;
        if (a != b && !adj[a * np + b]) {
            adj[a * np + b] = 1;
            adj[b * np + a] = 1;
            deg[a]++;
            deg[b]++;
        }
    }

    for (int32_t step = 0; step < np; step++) {
        /* Pick active node with minimum external degree (tie-break by index; keep pose 0 late) */
        int32_t best = -1;
        int32_t best_deg = 0x7fffffff;
        for (int32_t u = 0; u < np; u++) {
            if (elim[u]) continue;
            int32_t d = deg[u] + (u == 0 ? 100000 : 0);
            if (d < best_deg) {
                best_deg = d;
                best = u;
            }
        }
        if (best < 0) break;

        pose_perm[step] = best;
        pose_inv_perm[best] = step;
        elim[best] = 1;

        /* Collect active neighbors of `best` */
        int32_t n_nbr = 0;
        for (int32_t v = 0; v < np; v++) {
            if (!elim[v] && adj[best * np + v]) {
                nbrs[n_nbr++] = v;
            }
        }

        /* Form fill clique among active neighbors (AMD quotient fill step) */
        for (int32_t a = 0; a < n_nbr; a++) {
            int32_t u = nbrs[a];
            if (adj[u * np + best]) {
                adj[u * np + best] = 0;
                adj[best * np + u] = 0;
                deg[u]--;
            }
            for (int32_t b = a + 1; b < n_nbr; b++) {
                int32_t v = nbrs[b];
                if (!adj[u * np + v]) {
                    adj[u * np + v] = 1;
                    adj[v * np + u] = 1;
                    deg[u]++;
                    deg[v]++;
                }
            }
        }
    }

    glorp_free(adj);
    glorp_free(deg);
    glorp_free(elim);
    glorp_free(nbrs);
    return true;
}

/* Tail-recursive forward solve pass over the sparse CSC lower factor L (L * y = b) */
static void forward_solve_col(
    int32_t k, int32_t n,
    const int32_t *l_col_ptr, const int32_t *l_row_idx, const double *l_val,
    double *y)
{
    if (k >= n) return;
    double yk = y[k];
    int32_t p0 = l_col_ptr[k];
    int32_t p1 = l_col_ptr[k + 1];
    for (int32_t p = p0; p < p1; p++) {
        y[l_row_idx[p]] -= l_val[p] * yk;
    }
    __attribute__((musttail))
    return forward_solve_col(k + 1, n, l_col_ptr, l_row_idx, l_val, y);
}

/* Tail-recursive backward solve pass over L^T (L^T * x = z) */
static void backward_solve_col(
    int32_t k,
    const int32_t *l_col_ptr, const int32_t *l_row_idx, const double *l_val,
    double *x)
{
    if (k < 0) return;
    double sum = x[k];
    int32_t p0 = l_col_ptr[k];
    int32_t p1 = l_col_ptr[k + 1];
    for (int32_t p = p0; p < p1; p++) {
        sum -= l_val[p] * x[l_row_idx[p]];
    }
    x[k] = sum;
    __attribute__((musttail))
    return backward_solve_col(k - 1, l_col_ptr, l_row_idx, l_val, x);
}

/*
 * Sparse symbolic + numeric LDL^T factorization (Davis CSparse-style up-looking LDL^T)
 * on the AMD-permuted symmetric sparse matrix A = P * H * P^T.
 */
bool solve_sparse_ldlt(
    const SparseCSC &H, const int32_t *pose_perm, const int32_t *pose_inv_perm,
    const double *rhs, double *dx, LDLTFactor &F)
{
    (void)pose_inv_perm;
    const int32_t n = H.n;
    const int32_t np = n / 3;
    F.n = n;
    F.perm = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    F.inv_perm = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    F.etree = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    F.d_val = (double *)glorp_calloc((size_t)n, sizeof(double));

    for (int32_t pb = 0; pb < np; pb++) {
        int32_t old_pb = pose_perm[pb];
        for (int32_t lc = 0; lc < 3; lc++) {
            F.perm[pb * 3 + lc] = old_pb * 3 + lc;
            F.inv_perm[old_pb * 3 + lc] = pb * 3 + lc;
        }
    }
    for (int32_t i = 0; i < n; i++) F.etree[i] = -1;

    /* Permute upper triangle of H into CSC A_upper */
    int32_t *a_counts = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    for (int32_t old_j = 0; old_j < n; old_j++) {
        int32_t new_j = F.inv_perm[old_j];
        for (int32_t p = H.col_ptr[old_j]; p < H.col_ptr[old_j + 1]; p++) {
            int32_t new_i = F.inv_perm[H.row_idx[p]];
            if (new_i <= new_j) {
                a_counts[new_j]++;
            }
        }
    }

    int32_t a_nnz = 0;
    int32_t *a_col_ptr = (int32_t *)glorp_malloc((size_t)(n + 1) * sizeof(int32_t));
    for (int32_t j = 0; j < n; j++) {
        a_col_ptr[j] = a_nnz;
        a_nnz += a_counts[j];
    }
    a_col_ptr[n] = a_nnz;

    int32_t *a_row_idx = (int32_t *)glorp_malloc((size_t)a_nnz * sizeof(int32_t));
    double *a_val = (double *)glorp_malloc((size_t)a_nnz * sizeof(double));
    int32_t *write_pos = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t j = 0; j < n; j++) write_pos[j] = a_col_ptr[j];

    for (int32_t old_j = 0; old_j < n; old_j++) {
        int32_t new_j = F.inv_perm[old_j];
        for (int32_t p = H.col_ptr[old_j]; p < H.col_ptr[old_j + 1]; p++) {
            int32_t new_i = F.inv_perm[H.row_idx[p]];
            if (new_i <= new_j) {
                int32_t dst = write_pos[new_j]++;
                a_row_idx[dst] = new_i;
                a_val[dst] = H.values[p];
            }
        }
    }

    /* Symbolic LDL^T: compute elimination tree & column nonzeros of L */
    int32_t *l_nz = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    int32_t *flag = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *pattern = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) flag[i] = -1;

    for (int32_t k = 0; k < n; k++) {
        flag[k] = k;
        for (int32_t p = a_col_ptr[k]; p < a_col_ptr[k + 1]; p++) {
            int32_t i = a_row_idx[p];
            if (i < k) {
                while (flag[i] != k) {
                    if (F.etree[i] == -1) F.etree[i] = k;
                    l_nz[i]++;
                    flag[i] = k;
                    i = F.etree[i];
                }
            }
        }
    }

    F.l_col_ptr = (int32_t *)glorp_malloc((size_t)(n + 1) * sizeof(int32_t));
    int32_t nnz_l = 0;
    for (int32_t j = 0; j < n; j++) {
        F.l_col_ptr[j] = nnz_l;
        nnz_l += l_nz[j];
    }
    F.l_col_ptr[n] = nnz_l;
    F.nnz_l = nnz_l;

    F.l_row_idx = (int32_t *)glorp_malloc((size_t)(nnz_l > 0 ? nnz_l : 1) * sizeof(int32_t));
    F.l_val = (double *)glorp_calloc((size_t)(nnz_l > 0 ? nnz_l : 1), sizeof(double));

    /* Numeric up-looking LDL^T factorization */
    double *Y = (double *)glorp_calloc((size_t)n, sizeof(double));
    for (int32_t i = 0; i < n; i++) {
        flag[i] = -1;
        l_nz[i] = 0;
    }

    for (int32_t k = 0; k < n; k++) {
        int32_t top = n;
        flag[k] = k;
        Y[k] = 0.0;

        for (int32_t p = a_col_ptr[k]; p < a_col_ptr[k + 1]; p++) {
            int32_t i = a_row_idx[p];
            if (i <= k) {
                Y[i] += a_val[p];
                int32_t len = 0;
                while (flag[i] != k) {
                    pattern[len++] = i;
                    flag[i] = k;
                    i = F.etree[i];
                }
                while (len > 0) {
                    pattern[--top] = pattern[--len];
                }
            }
        }

        double d = Y[k];
        Y[k] = 0.0;

        for (; top < n; top++) {
            int32_t i = pattern[top];
            double yi = Y[i];
            Y[i] = 0.0;
            int32_t p_end = F.l_col_ptr[i] + l_nz[i];
            for (int32_t p = F.l_col_ptr[i]; p < p_end; p++) {
                Y[F.l_row_idx[p]] -= F.l_val[p] * yi;
            }
            double l_ki = yi / F.d_val[i];
            d -= l_ki * yi;
            F.l_row_idx[p_end] = k;
            F.l_val[p_end] = l_ki;
            l_nz[i]++;
        }

        if (d < 1e-12) d = 1e-12;
        F.d_val[k] = d;
    }

    /* Solve P * H * P^T * z = P * rhs via L * D * L^T * z = b_perm */
    double *work = (double *)glorp_malloc((size_t)n * sizeof(double));
    for (int32_t k = 0; k < n; k++) {
        work[k] = rhs[F.perm[k]];
    }

    forward_solve_col(0, n, F.l_col_ptr, F.l_row_idx, F.l_val, work);
    for (int32_t k = 0; k < n; k++) {
        work[k] /= F.d_val[k];
    }
    backward_solve_col(n - 1, F.l_col_ptr, F.l_row_idx, F.l_val, work);

    for (int32_t k = 0; k < n; k++) {
        dx[F.perm[k]] = work[k];
    }

    glorp_free(a_counts);
    glorp_free(a_col_ptr);
    glorp_free(a_row_idx);
    glorp_free(a_val);
    glorp_free(write_pos);
    glorp_free(l_nz);
    glorp_free(flag);
    glorp_free(pattern);
    glorp_free(Y);
    glorp_free(work);
    return true;
}

void free_ldlt_factor(LDLTFactor &F) {
    if (F.perm) glorp_free(F.perm);
    if (F.inv_perm) glorp_free(F.inv_perm);
    if (F.etree) glorp_free(F.etree);
    if (F.l_col_ptr) glorp_free(F.l_col_ptr);
    if (F.l_row_idx) glorp_free(F.l_row_idx);
    if (F.l_val) glorp_free(F.l_val);
    if (F.d_val) glorp_free(F.d_val);
    F.perm = F.inv_perm = F.etree = F.l_col_ptr = F.l_row_idx = nullptr;
    F.l_val = F.d_val = nullptr;
}

} // namespace slam2d
