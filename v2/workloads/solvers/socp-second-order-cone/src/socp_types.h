#ifndef SOCP_TYPES_H
#define SOCP_TYPES_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <wasm_simd128.h>

#define SOCP_MAX_N      36
#define SOCP_MAX_P      12
#define SOCP_MAX_M      64
#define SOCP_MAX_CONES  16
#define SOCP_MAX_KKT    (SOCP_MAX_N + SOCP_MAX_P + SOCP_MAX_M)

typedef struct {
    int n;                      /* primal variables */
    int p;                      /* equality constraints A x = b */
    int m;                      /* cone rows G x + s = h */
    int l;                      /* nonnegative orthant R_+^l dimension */
    int n_cones;                /* number of second-order cones Q_{k_i} */
    int cone_dims[SOCP_MAX_CONES];

    double c[SOCP_MAX_N];
    double A[SOCP_MAX_P * SOCP_MAX_N]; /* row-major p x n */
    double b[SOCP_MAX_P];
    double G[SOCP_MAX_M * SOCP_MAX_N]; /* row-major m x n */
    double h[SOCP_MAX_M];
} SocpProblem;

typedef struct {
    double eta[SOCP_MAX_CONES];
    double eta_inv[SOCP_MAX_CONES];
    double w_bar[SOCP_MAX_M];   /* normalized scaling point per SOC block */
    double d_l[SOCP_MAX_M];     /* linear orthant scaling sqrt(s_i / z_i) */
    double d_l_inv[SOCP_MAX_M];
} NtScaling;

typedef struct {
    int kkt_n;
    double K[SOCP_MAX_KKT * SOCP_MAX_KKT];
    double L[SOCP_MAX_KKT * SOCP_MAX_KKT];
    double D[SOCP_MAX_KKT];
    double D_inv[SOCP_MAX_KKT];
} KktSolver;

typedef struct {
    double x[SOCP_MAX_N];
    double y[SOCP_MAX_P];
    double z[SOCP_MAX_M];
    double s[SOCP_MAX_M];
    double tau;
    double kappa;
    double obj_val;
    double dual_obj;
    double prim_res;
    double dual_res;
    double gap;
    int iters;
    bool converged;
} SocpResult;

/* SIMD vector helpers */
static inline double simd_dot_f64(const double *a, const double *b, int len) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int i = 0;
    for (; i + 2 <= len; i += 2) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vb));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < len) sum += a[i] * b[i];
    return sum;
}

static inline void simd_axpy_f64(double *dst, const double *src, double scale, int len) {
    v128_t vs = wasm_f64x2_splat(scale);
    int i = 0;
    for (; i + 2 <= len; i += 2) {
        v128_t vd = wasm_v128_load(dst + i);
        v128_t vx = wasm_v128_load(src + i);
        wasm_v128_store(dst + i, wasm_f64x2_add(vd, wasm_f64x2_mul(vs, vx)));
    }
    if (i < len) dst[i] += scale * src[i];
}

/* Jordan algebra & Nesterov-Todd scaling */
void socp_jordan_prod(const SocpProblem *prob, const double *u, const double *v, double *out);
void socp_jordan_inv_prod(const SocpProblem *prob, const double *u, const double *v, double *out);
double socp_step_to_boundary(const SocpProblem *prob, const double *u, const double *du);
void socp_compute_nt_scaling(const SocpProblem *prob, const double *s, const double *z, NtScaling *nt);
void socp_apply_W(const SocpProblem *prob, const NtScaling *nt, const double *u, double *out, bool inv);
void socp_fill_W2_block(const SocpProblem *prob, const NtScaling *nt, double *K, int stride, int offset, double reg);

/* KKT LDL^T assembly, factorization, and iterative-refinement solve */
void socp_kkt_factorize(const SocpProblem *prob, const NtScaling *nt, KktSolver *kkt, double delta);
void socp_kkt_solve(const KktSolver *kkt, const double *rhs, double *sol, double *work);

/* Homogeneous Self-Dual Interior-Point solver */
void socp_solve_hsd(const SocpProblem *prob, SocpResult *res, int max_iters, double tol);

/* Benchmark suite */
uint64_t socp_run_suite(void);

#endif /* SOCP_TYPES_H */
