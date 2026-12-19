#include "socp_types.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

static void set_G(SocpProblem *prob, int row, int col, double val) {
    prob->G[row * prob->n + col] = val;
}

static void set_A(SocpProblem *prob, int row, int col, double val) {
    prob->A[row * prob->n + col] = val;
}

/* 1. Analytical self-check: min x0 + x1 s.t. ||(x0-1, x1-1)||_2 <= 1
   Exact optimal: 2 - sqrt(2) = 0.585786437626905 */
static void build_selfcheck_socp(SocpProblem *prob) {
    memset(prob, 0, sizeof(*prob));
    prob->n = 2;
    prob->p = 0;
    prob->l = 0;
    prob->n_cones = 1;
    prob->cone_dims[0] = 3;
    prob->m = 3;

    prob->c[0] = 1.0;
    prob->c[1] = 1.0;

    /* s0 = 1 - 0*x, s1 = -1 + x0 -> -x0 + s1 = -1, s2 = -1 + x1 -> -x1 + s2 = -1 */
    prob->h[0] = 1.0;
    set_G(prob, 1, 0, -1.0);
    prob->h[1] = -1.0;
    set_G(prob, 2, 1, -1.0);
    prob->h[2] = -1.0;
}

/* 2. Robust Linear Program with Ellipsoidal Uncertainty:
   max sum c_j x_j  <=>  min -sum c_j x_j
   s.t. 0 <= x_j <= 1  (2*n linear inequalities in R_+^{2n})
        a_i^T x + ||Sigma_i x||_2 <= b_i  (4 cones of dim Q_5) */
static void build_robust_lp_socp(SocpProblem *prob, int n_vars, uint64_t seed) {
    memset(prob, 0, sizeof(*prob));
    int n_ellip = 4;
    int cone_k = 5;
    prob->n = n_vars;
    prob->p = 0;
    prob->l = 2 * n_vars;
    prob->n_cones = n_ellip;
    for (int c = 0; c < n_ellip; c++) prob->cone_dims[c] = cone_k;
    prob->m = prob->l + n_ellip * cone_k;

    uint64_t rng = seed;
    for (int j = 0; j < n_vars; j++) {
        prob->c[j] = -(1.5 + 0.25 * (double)(glorp_splitmix64(&rng) % 9));
        /* x_j >= 0  <=>  -x_j + s = 0 */
        set_G(prob, j, j, -1.0);
        prob->h[j] = 0.0;
        /* x_j <= 1  <=>  x_j + s = 1 */
        set_G(prob, n_vars + j, j, 1.0);
        prob->h[n_vars + j] = 1.0;
    }

    int off = prob->l;
    for (int c = 0; c < n_ellip; c++) {
        double nominal_sum = 0.0;
        for (int j = 0; j < n_vars; j++) {
            double aij = 0.4 + 0.1 * (double)(glorp_splitmix64(&rng) % 7);
            set_G(prob, off, j, aij);
            nominal_sum += aij;
        }
        /* Budget b_i scaled so robust constraint is active around 0.45*n_vars */
        prob->h[off] = 0.45 * nominal_sum;

        /* Uncertainty matrix Sigma_i (4 rows x n_vars): s_r = -(Sigma_i x)_r */
        for (int r = 1; r < cone_k; r++) {
            for (int j = 0; j < n_vars; j++) {
                double sij = (((j + r + c) % 3) == 0 ? 0.18 : 0.06);
                set_G(prob, off + r, j, sij);
            }
            prob->h[off + r] = 0.0;
        }
        off += cone_k;
    }
}

/* 3. Antenna Array Beamforming SOCP:
   M=6 complex weights -> 12 real vars + 1 epigraph var t => n = 13.
   min t
   s.t. Re(a(theta_0)^H w) = 1, Im(a(theta_0)^H w) = 0  (2 eq constraints)
        ||(A_int w)||_2 <= t  (1 interference cone Q_9)
        ||(w_{re,m}, w_{im,m})||_2 <= 0.55  (6 per-element power cones Q_3) */
static void build_beamforming_socp(SocpProblem *prob) {
    memset(prob, 0, sizeof(*prob));
    const int M = 6;
    const int K_int = 4; /* 4 interference angles -> 8 real/imag components -> Q_9 */
    prob->n = 2 * M + 1; /* w_re[0..M-1], w_im[0..M-1], t */
    prob->p = 2;
    prob->l = 0;
    prob->n_cones = 1 + M;
    prob->cone_dims[0] = 1 + 2 * K_int;
    for (int m = 0; m < M; m++) prob->cone_dims[1 + m] = 3;
    prob->m = (1 + 2 * K_int) + 3 * M;

    int t_col = 2 * M;
    prob->c[t_col] = 1.0;

    /* Look direction theta_0 = 0 deg -> a(0) = [1, 1, ..., 1] */
    for (int m = 0; m < M; m++) {
        set_A(prob, 0, m, 1.0);
        set_A(prob, 1, M + m, 1.0);
    }
    prob->b[0] = 1.0;
    prob->b[1] = 0.0;

    /* Interference suppression cone: -t + s0 = 0, -(A_int w)_r + s_r = 0 */
    set_G(prob, 0, t_col, -1.0);
    prob->h[0] = 0.0;
    const double angles[4] = { 0.45, -0.55, 0.90, -1.05 };
    for (int k = 0; k < K_int; k++) {
        double phase_step = 3.14159265358979323846 * sin(angles[k]);
        int row_re = 1 + 2 * k;
        int row_im = 2 + 2 * k;
        for (int m = 0; m < M; m++) {
            double ph = (double)m * phase_step;
            double cs = cos(ph);
            double sn = sin(ph);
            /* Re(a^H w) = sum (cs * w_re + sn * w_im) */
            set_G(prob, row_re, m, -cs);
            set_G(prob, row_re, M + m, -sn);
            /* Im(a^H w) = sum (cs * w_im - sn * w_re) */
            set_G(prob, row_im, m, sn);
            set_G(prob, row_im, M + m, -cs);
        }
    }

    /* Per-element power norm cones: ||(w_re[m], w_im[m])||_2 <= 0.55 */
    int off = 1 + 2 * K_int;
    for (int m = 0; m < M; m++) {
        prob->h[off] = 0.55;
        set_G(prob, off + 1, m, -1.0);
        set_G(prob, off + 2, M + m, -1.0);
        off += 3;
    }
}

/* 4. Euclidean Fermat-Weber Facility Location SOCP:
   Find (x, y) minimizing weighted sum of Euclidean distances to 8 demand points p_i,
   subject to x + y >= 1.2 and x <= 3.0.
   Vars: x, y, t_0..t_7 (n = 10), R_+^2 + 8 cones Q_3 (m = 2 + 24 = 26). */
static void build_fermat_weber_socp(SocpProblem *prob) {
    memset(prob, 0, sizeof(*prob));
    const int K = 8;
    prob->n = 2 + K;
    prob->p = 0;
    prob->l = 2;
    prob->n_cones = K;
    for (int i = 0; i < K; i++) prob->cone_dims[i] = 3;
    prob->m = 2 + 3 * K;

    const double pts[8][2] = {
        { 0.2, 0.4 }, { 1.5, 0.3 }, { 2.8, 0.9 }, { 0.8, 2.2 },
        { 2.1, 2.6 }, { 3.4, 1.8 }, { 1.1, 1.3 }, { 2.4, 1.4 }
    };
    const double wts[8] = { 1.0, 1.4, 0.8, 1.2, 1.5, 0.9, 1.8, 1.1 };

    for (int i = 0; i < K; i++) prob->c[2 + i] = wts[i];

    /* Linear constraints: -x - y + s0 = -1.2 (x + y >= 1.2), x + s1 = 3.0 */
    set_G(prob, 0, 0, -1.0);
    set_G(prob, 0, 1, -1.0);
    prob->h[0] = -1.2;
    set_G(prob, 1, 0, 1.0);
    prob->h[1] = 3.0;

    int off = 2;
    for (int i = 0; i < K; i++) {
        /* -t_i + s0 = 0, -x + s1 = -px, -y + s2 = -py */
        set_G(prob, off, 2 + i, -1.0);
        prob->h[off] = 0.0;
        set_G(prob, off + 1, 0, -1.0);
        prob->h[off + 1] = -pts[i][0];
        set_G(prob, off + 2, 1, -1.0);
        prob->h[off + 2] = -pts[i][1];
        off += 3;
    }
}

static bool verify_cone_feasible(const SocpProblem *prob, const SocpResult *res) {
    for (int i = 0; i < prob->l; i++) {
        if (res->s[i] < -1e-4 || res->z[i] < -1e-4) return false;
    }
    int off = prob->l;
    for (int c = 0; c < prob->n_cones; c++) {
        int k = prob->cone_dims[c];
        double s1 = sqrt(simd_dot_f64(res->s + off + 1, res->s + off + 1, k - 1));
        double z1 = sqrt(simd_dot_f64(res->z + off + 1, res->z + off + 1, k - 1));
        if (res->s[off] + 1e-4 < s1 || res->z[off] + 1e-4 < z1) return false;
        off += k;
    }
    return res->prim_res < 1e-3 && res->dual_res < 1e-3 && res->gap < 1e-3;
}

static inline uint64_t round_u64(double v) {
    int64_t iv = (int64_t)(v >= 0.0 ? (v + 0.5) : (v - 0.5));
    return (uint64_t)iv;
}

uint64_t socp_run_suite(void) {
    SocpProblem *prob = (SocpProblem *)glorp_calloc(1, sizeof(SocpProblem));
    SocpResult *res = (SocpResult *)glorp_calloc(1, sizeof(SocpResult));

    uint64_t words[32];
    int w = 0;

    /* 1. Self-check: exact optimum = 2 - sqrt(2) = 0.5857864376 */
    build_selfcheck_socp(prob);
    socp_solve_hsd(prob, res, 60, 1e-7);
    if (!verify_cone_feasible(prob, res) || fabs(res->obj_val - (2.0 - sqrt(2.0))) > 1e-4) {
        glorp_free(res);
        glorp_free(prob);
        return 0xDEAD0001ULL;
    }
    words[w++] = round_u64(res->obj_val * 1e7) ^ (uint64_t)res->iters;

    /* 2. Robust LP with ellipsoidal uncertainty (n=12, 4 cones Q_5 + R_+^24) */
    build_robust_lp_socp(prob, 12, 0x50C9112233445566ULL);
    socp_solve_hsd(prob, res, 80, 1e-6);
    if (!verify_cone_feasible(prob, res)) {
        glorp_free(res);
        glorp_free(prob);
        return 0xDEAD0002ULL;
    }
    words[w++] = round_u64(res->obj_val * 1e6) ^ ((uint64_t)res->iters << 16);
    for (int i = 0; i < 4; i++) words[w++] = round_u64(res->x[i * 3] * 1e6);

    /* 3. Antenna Array Beamforming SOCP */
    build_beamforming_socp(prob);
    socp_solve_hsd(prob, res, 80, 1e-6);
    if (!verify_cone_feasible(prob, res)) {
        glorp_free(res);
        glorp_free(prob);
        return 0xDEAD0003ULL;
    }
    words[w++] = round_u64(res->obj_val * 1e6) ^ ((uint64_t)res->iters << 16);
    for (int i = 0; i < 4; i++) words[w++] = round_u64(res->x[i * 3] * 1e6);

    /* 4. Fermat-Weber Facility Location SOCP */
    build_fermat_weber_socp(prob);
    socp_solve_hsd(prob, res, 80, 1e-6);
    if (!verify_cone_feasible(prob, res)) {
        glorp_free(res);
        glorp_free(prob);
        return 0xDEAD0004ULL;
    }
    words[w++] = round_u64(res->obj_val * 1e6) ^ ((uint64_t)res->iters << 16);
    words[w++] = round_u64(res->x[0] * 1e6);
    words[w++] = round_u64(res->x[1] * 1e6);

    uint64_t hash = XXH64(words, (size_t)w * sizeof(uint64_t), 0x534F435032303236ULL);
    glorp_free(res);
    glorp_free(prob);
    return hash;
}
