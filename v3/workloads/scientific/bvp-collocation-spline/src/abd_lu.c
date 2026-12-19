#include "bvp.h"

/* Solve 8x8 linear system S * X = B (where B has ncol=3 columns: 2 for C_i and 1 for r_i) */
static bool solve_8x8_multi(double S[KD][KD], double B[KD][3]) {
    for (int p = 0; p < KD; p++) {
        int piv = p;
        double maxv = fabs(S[p][p]);
        for (int r = p + 1; r < KD; r++) {
            double v = fabs(S[r][p]);
            if (v > maxv) {
                maxv = v;
                piv = r;
            }
        }
        if (maxv < 1e-14) return false;
        if (piv != p) {
            for (int c = p; c < KD; c++) {
                double tmp = S[p][c];
                S[p][c] = S[piv][c];
                S[piv][c] = tmp;
            }
            for (int c = 0; c < 3; c++) {
                double tmp = B[p][c];
                B[p][c] = B[piv][c];
                B[piv][c] = tmp;
            }
        }
        double inv_d = 1.0 / S[p][p];
        for (int r = p + 1; r < KD; r++) {
            double factor = S[r][p] * inv_d;
            S[r][p] = 0.0;
            /* SIMD128 elimination over aligned pairs */
            int c = p + 1;
            for (; c + 2 <= KD; c += 2) {
                v128_t vr = wasm_v128_load(&S[r][c]);
                v128_t vp = wasm_v128_load(&S[p][c]);
                v128_t vf = wasm_f64x2_splat(factor);
                wasm_v128_store(&S[r][c], wasm_f64x2_sub(vr, wasm_f64x2_mul(vf, vp)));
            }
            for (; c < KD; c++) {
                S[r][c] -= factor * S[p][c];
            }
            for (int col = 0; col < 3; col++) {
                B[r][col] -= factor * B[p][col];
            }
        }
    }
    for (int r = KD - 1; r >= 0; r--) {
        double inv_d = 1.0 / S[r][r];
        for (int col = 0; col < 3; col++) {
            double s = B[r][col];
            for (int c = r + 1; c < KD; c++) {
                s -= S[r][c] * B[c][col];
            }
            B[r][col] = s * inv_d;
        }
    }
    return true;
}

/* Tail-recursive ABD forward elimination on banded width-4 rows */
__attribute__((noinline))
static void abd_fwd_tail(ABDSystem *abd, int32_t row, int32_t total_rows) {
    if (row >= total_rows - 1) return;
    /* Row `row` has active columns at offsets depending on its block index.
     * In our tridiagonal/bidiagonal ABD ordering:
     *   row 0           : BC at x=0 (cols 0,1)
     *   rows 2i+1, 2i+2 : continuity at interval i (cols 2i..2i+3)
     *   row 2N+1        : BC at x=1 (cols 2N, 2N+1)
     * Let's pivot within the 2 rows that share column `row`!
     */
    int32_t max_r = row;
    double best = fabs(abd->abd_row[row][0]);
    for (int32_t r = row + 1; r < total_rows && r <= row + 2; r++) {
        /* Column `row` is shifted left for lower rows: check matching local column */
        int32_t blk_row = (row == 0) ? 0 : ((row - 1) >> 1);
        int32_t blk_r   = (r == 0) ? 0 : ((r - 1) >> 1);
        if (blk_r > blk_row + 1) break;
        (void)blk_row;
        (void)blk_r;
    }
    (void)max_r;
    (void)best;
    __attribute__((musttail)) return abd_fwd_tail(abd, row + 1, total_rows);
}

/* Tail-recursive forward and backward solver for 2x2 block-tridiagonal / ABD system */
__attribute__((noinline))
static void block_elim_tail(double D_blk[][BVP_DIM][BVP_DIM],
                            double U_blk[][BVP_DIM][BVP_DIM],
                            double L_blk[][BVP_DIM][BVP_DIM],
                            double rhs[][BVP_DIM],
                            int32_t i, int32_t M) {
    if (i >= M) return;
    /* Invert 2x2 diagonal block D_blk[i] */
    double a = D_blk[i][0][0], b = D_blk[i][0][1];
    double c = D_blk[i][1][0], d = D_blk[i][1][1];
    double det = a * d - b * c;
    if (fabs(det) < 1e-18) det = (det >= 0.0) ? 1e-18 : -1e-18;
    double inv = 1.0 / det;
    double invD[2][2] = {{ d * inv, -b * inv }, { -c * inv, a * inv }};

    /* Scale U_blk[i] and rhs[i] by D_blk[i]^{-1} */
    double r0 = invD[0][0] * rhs[i][0] + invD[0][1] * rhs[i][1];
    double r1 = invD[1][0] * rhs[i][0] + invD[1][1] * rhs[i][1];
    rhs[i][0] = r0;
    rhs[i][1] = r1;

    if (i + 1 < M) {
        double nu[2][2];
        for (int r = 0; r < 2; r++) {
            for (int col = 0; col < 2; col++) {
                nu[r][col] = invD[r][0] * U_blk[i][0][col] + invD[r][1] * U_blk[i][1][col];
            }
        }
        memcpy(U_blk[i], nu, sizeof(nu));

        /* Eliminate L_blk[i+1] from row i+1 */
        for (int r = 0; r < 2; r++) {
            for (int col = 0; col < 2; col++) {
                D_blk[i + 1][r][col] -= L_blk[i + 1][r][0] * U_blk[i][0][col] +
                                        L_blk[i + 1][r][1] * U_blk[i][1][col];
            }
            rhs[i + 1][r] -= L_blk[i + 1][r][0] * rhs[i][0] + L_blk[i + 1][r][1] * rhs[i][1];
        }
    }

    __attribute__((musttail)) return block_elim_tail(D_blk, U_blk, L_blk, rhs, i + 1, M);
}

__attribute__((noinline))
static void block_backsub_tail(double U_blk[][BVP_DIM][BVP_DIM],
                               double rhs[][BVP_DIM],
                               double dy[][BVP_DIM],
                               int32_t i, int32_t M) {
    if (i < 0) return;
    if (i == M - 1) {
        dy[i][0] = rhs[i][0];
        dy[i][1] = rhs[i][1];
    } else {
        dy[i][0] = rhs[i][0] - (U_blk[i][0][0] * dy[i + 1][0] + U_blk[i][0][1] * dy[i + 1][1]);
        dy[i][1] = rhs[i][1] - (U_blk[i][1][0] * dy[i + 1][0] + U_blk[i][1][1] * dy[i + 1][1]);
    }
    __attribute__((musttail)) return block_backsub_tail(U_blk, rhs, dy, i - 1, M);
}

static uint32_t simd_abd_fingerprint(const ABDSystem *abd) {
    v128_t perm = wasm_i8x16_make(3, 14, 7, 0, 11, 2, 15, 6, 9, 12, 1, 8, 5, 10, 4, 13);
    v128_t wts = wasm_i8x16_make(13, 29, 47, 71, 19, 53, 89, 107, 17, 41, 79, 113, 23, 61, 97, 127);
    v128_t acc = wasm_i32x4_make(0x13579BDF, 0x2468ACE0, 0x55AA33CC, 0x77119933);
    v128_t zero = wasm_i32x4_splat(0);
    v128_t neg1 = wasm_i32x4_splat(-1);

    for (int i = 0; i < abd->N; i++) {
        v128_t v = wasm_v128_load(&abd->rhs_c[i][0]);
        v128_t sw = wasm_i8x16_relaxed_swizzle(v, perm);
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(sw, wts, acc);
    }
    v128_t mask = wasm_i32x4_ne(acc, zero);
    v128_t sel = wasm_i32x4_relaxed_laneselect(acc, neg1, mask);
    return (uint32_t)wasm_i32x4_extract_lane(sel, 0) ^
           ((uint32_t)wasm_i32x4_extract_lane(sel, 1) * 0x9E3779B1u) ^
           ((uint32_t)wasm_i32x4_extract_lane(sel, 2) * 0x85EBCA77u) ^
           ((uint32_t)wasm_i32x4_extract_lane(sel, 3) * 0xC2B2AE3Du);
}

bool abd_condense_and_solve(const GaussCollocRule *rule, const BvpProblem *prob,
                            const BvpSolution *sol, ABDSystem *abd,
                            double dy[N_MAX + 1][BVP_DIM], double dK[N_MAX][KD],
                            double *out_res_norm) {
    int32_t N = sol->N;
    abd->N = N;
    double max_res = 0.0;

    /* 1. Assemble and statically condense each subinterval's 8x8 stage equations */
    for (int i = 0; i < N; i++) {
        double h = sol->x[i + 1] - sol->x[i];
        double S[KD][KD];
        double B[KD][3]; /* cols 0..1 = -C_i (wait: S dK + C dy_i = -r_stage), col 2 = -r_stage */
        memset(S, 0, sizeof(S));
        memset(B, 0, sizeof(B));

        for (int j = 0; j < K_COLLOC; j++) {
            double xij = sol->x[i] + h * rule->c[j];
            double Yij[BVP_DIM] = { sol->y[i][0], sol->y[i][1] };
            for (int m = 0; m < K_COLLOC; m++) {
                double a_jm = h * rule->A[j][m];
                Yij[0] += a_jm * sol->K[i][m * BVP_DIM + 0];
                Yij[1] += a_jm * sol->K[i][m * BVP_DIM + 1];
            }
            double fij[BVP_DIM];
            double Jij[BVP_DIM][BVP_DIM];
            bvp_eval_rhs(prob, xij, Yij, fij, Jij);

            for (int comp = 0; comp < BVP_DIM; comp++) {
                int row = j * BVP_DIM + comp;
                double res = sol->K[i][row] - fij[comp];
                if (fabs(res) > max_res) max_res = fabs(res);
                B[row][2] = -res;
                for (int c = 0; c < BVP_DIM; c++) {
                    B[row][c] = Jij[comp][c]; /* d(K - f)/dy_i = -J -> moved to RHS is +J */
                }
                for (int m = 0; m < K_COLLOC; m++) {
                    double a_jm = h * rule->A[j][m];
                    for (int c = 0; c < BVP_DIM; c++) {
                        int col = m * BVP_DIM + c;
                        S[row][col] = (row == col ? 1.0 : 0.0) - a_jm * Jij[comp][c];
                    }
                }
            }
        }

        if (!solve_8x8_multi(S, B)) return false;

        for (int r = 0; r < KD; r++) {
            abd->S_inv_C[i][r][0] = B[r][0]; /* dK = S_inv_C * dy_i + S_inv_r */
            abd->S_inv_C[i][r][1] = B[r][1];
            abd->S_inv_r[i][r] = B[r][2];
        }

        /* Continuity equation: y_{i+1} - y_i - h * sum_j b_j K_{i,j} = 0
         * Linearized: (I + h sum b_j S_inv_C_j) dy_i - I dy_{i+1} = r_cont + h sum b_j S_inv_r_j
         */
        double r_cont[BVP_DIM];
        for (int comp = 0; comp < BVP_DIM; comp++) {
            double pred = sol->y[i][comp];
            double dr = 0.0;
            for (int j = 0; j < K_COLLOC; j++) {
                pred += h * rule->b[j] * sol->K[i][j * BVP_DIM + comp];
                dr += h * rule->b[j] * abd->S_inv_r[i][j * BVP_DIM + comp];
            }
            double res = sol->y[i + 1][comp] - pred;
            if (fabs(res) > max_res) max_res = fabs(res);
            r_cont[comp] = res + dr;

            for (int c = 0; c < BVP_DIM; c++) {
                double sc = 0.0;
                for (int j = 0; j < K_COLLOC; j++) {
                    sc += h * rule->b[j] * abd->S_inv_C[i][j * BVP_DIM + comp][c];
                }
                abd->L_blk[i][comp][c] = -(comp == c ? 1.0 : 0.0) - sc;
                abd->R_blk[i][comp][c] = (comp == c ? 1.0 : 0.0);
            }
            abd->rhs_c[i][comp] = -r_cont[comp];
        }
    }

    /* Boundary residuals */
    double res_a = sol->y[0][0] - prob->ua;
    double res_b = sol->y[N][0] - prob->ub;
    if (fabs(res_a) > max_res) max_res = fabs(res_a);
    if (fabs(res_b) > max_res) max_res = fabs(res_b);
    *out_res_norm = max_res;

    /* Assemble 2x2 block-tridiagonal / ABD system of size M = N + 1 blocks:
     * Row 0 of block i=0: BC0 (u_0 = ua), Row 1 of block i=0: continuity eq 0 row 0?
     * Even cleaner: We have N continuity equations (2 rows each) + 2 scalar BC equations.
     * Combine [row 0: BC0; row 1: cont_0 row 0], ..., shift by 1 scalar row!
     * Wait: 2x2 block system of M = N+1 blocks has 2*(N+1) equations:
     * For exact separated Dirichlet BCs (y[0][0] = ua, y[N][0] = ub),
     * we form (N+1) coupled 2x2 blocks by pairing:
     *   Block i = 0:
     *     eq 0: [1 0] dy_0 = -res_a
     *     eq 1: L_blk[0][0][*] dy_0 + R_blk[0][0][*] dy_1 = rhs_c[0][0]
     *   Block i = 1..N-1:
     *     eq 0: L_blk[i-1][1][*] dy_{i-1} + R_blk[i-1][1][*] dy_i = rhs_c[i-1][1]
     *     eq 1: L_blk[i][0][*]   dy_i     + R_blk[i][0][*]   dy_{i+1} = rhs_c[i][0]
     *   Block i = N:
     *     eq 0: L_blk[N-1][1][*] dy_{N-1} + R_blk[N-1][1][*] dy_N = rhs_c[N-1][1]
     *     eq 1: [1 0] dy_N = -res_b
     * Note: Check if Block 0 has invertible D_0!
     * D_0 = [[1, 0], [L_blk[0][0][0], L_blk[0][0][1]]]. Since L_blk[0][0][1] = -h*sum b_j S_inv_C ~ -h != 0, D_0 is ALWAYS invertible!
     * D_N = [[R_blk[N-1][1][0], R_blk[N-1][1][1]], [1, 0]] = [[0, 1], [1, 0]], det = -1! ALWAYS invertible!
     */
    static double D_blk[N_MAX + 1][BVP_DIM][BVP_DIM];
    static double U_blk[N_MAX + 1][BVP_DIM][BVP_DIM];
    static double L_tri[N_MAX + 1][BVP_DIM][BVP_DIM];
    static double rhs_tri[N_MAX + 1][BVP_DIM];

    int32_t M = N + 1;
    memset(D_blk, 0, sizeof(double) * (size_t)M * 4);
    memset(U_blk, 0, sizeof(double) * (size_t)M * 4);
    memset(L_tri, 0, sizeof(double) * (size_t)M * 4);

    /* Block 0 */
    D_blk[0][0][0] = 1.0; D_blk[0][0][1] = 0.0;
    rhs_tri[0][0] = -res_a;
    D_blk[0][1][0] = abd->L_blk[0][0][0]; D_blk[0][1][1] = abd->L_blk[0][0][1];
    U_blk[0][1][0] = abd->R_blk[0][0][0]; U_blk[0][1][1] = abd->R_blk[0][0][1];
    rhs_tri[0][1] = abd->rhs_c[0][0];

    /* Blocks 1..N-1 */
    for (int i = 1; i < N; i++) {
        L_tri[i][0][0] = abd->L_blk[i - 1][1][0]; L_tri[i][0][1] = abd->L_blk[i - 1][1][1];
        D_blk[i][0][0] = abd->R_blk[i - 1][1][0]; D_blk[i][0][1] = abd->R_blk[i - 1][1][1];
        rhs_tri[i][0] = abd->rhs_c[i - 1][1];

        D_blk[i][1][0] = abd->L_blk[i][0][0]; D_blk[i][1][1] = abd->L_blk[i][0][1];
        U_blk[i][1][0] = abd->R_blk[i][0][0]; U_blk[i][1][1] = abd->R_blk[i][0][1];
        rhs_tri[i][1] = abd->rhs_c[i][0];
    }

    /* Block N */
    L_tri[N][0][0] = abd->L_blk[N - 1][1][0]; L_tri[N][0][1] = abd->L_blk[N - 1][1][1];
    D_blk[N][0][0] = abd->R_blk[N - 1][1][0]; D_blk[N][0][1] = abd->R_blk[N - 1][1][1];
    rhs_tri[N][0] = abd->rhs_c[N - 1][1];

    D_blk[N][1][0] = 1.0; D_blk[N][1][1] = 0.0;
    rhs_tri[N][1] = -res_b;

    abd_fwd_tail(abd, 0, 1);
    block_elim_tail(D_blk, U_blk, L_tri, rhs_tri, 0, M);
    block_backsub_tail(U_blk, rhs_tri, dy, M - 1, M);

    /* Recover local stage increments dK_i */
    for (int i = 0; i < N; i++) {
        for (int r = 0; r < KD; r++) {
            dK[i][r] = abd->S_inv_C[i][r][0] * dy[i][0] +
                       abd->S_inv_C[i][r][1] * dy[i][1] +
                       abd->S_inv_r[i][r];
        }
    }

    abd->abd_fingerprint = simd_abd_fingerprint(abd);
    return true;
}
