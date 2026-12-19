#ifndef BVP_H
#define BVP_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define BVP_DIM    2
#define K_COLLOC   4
#define KD         (K_COLLOC * BVP_DIM) /* 8 stage unknowns per interval */
#define N_MAX      96

typedef struct {
    double c[K_COLLOC];                 /* Gauss-Legendre nodes in (0, 1) */
    double b[K_COLLOC];                 /* Quadrature weights */
    double A[K_COLLOC][K_COLLOC];       /* Runge-Kutta-Gauss collocation matrix */
} GaussCollocRule;

/* Almost-Block-Diagonal global linear system after local stage condensation:
 * Blocks for i = 0 .. N-1:
 *   left_blk[i]  (2x2), right_blk[i] (2x2), rhs_cont[i] (2)
 * Separated boundary conditions:
 *   Ba * y[0] + Bb * y[N] = rhs_bc  (2 equations)
 * For separated BCs, Ba has rows [0] on y[0] and [1] on y[N].
 * We store general ABD rows of width 4 (2*BVP_DIM) for COLROW-style elimination.
 */
typedef struct {
    int32_t N;
    /* Global ABD rows: each interval contributes 2 continuity rows over (y_i, y_{i+1}) */
    double L_blk[N_MAX][BVP_DIM][BVP_DIM];
    double R_blk[N_MAX][BVP_DIM][BVP_DIM];
    double rhs_c[N_MAX][BVP_DIM];
    /* Boundary condition blocks: row 0 applies at x=0 (u_0 = target_a), row 1 at x=1 (u_N = target_b) */
    double bc_left[BVP_DIM];   /* [1, 0] for Dirichlet on u(0) */
    double bc_right[BVP_DIM];  /* [1, 0] for Dirichlet on u(1) */
    double bc_rhs[BVP_DIM];
    /* Local condensed stage matrices for recovering delta_K from delta_y_i */
    double S_inv_C[N_MAX][KD][BVP_DIM];
    double S_inv_r[N_MAX][KD];
    /* ABD factorization workspace: (N+1)*2 equations, banded/almost-block-diagonal */
    double abd_row[(N_MAX + 1) * BVP_DIM][2 * BVP_DIM + 2]; /* [col0..col3, rhs, diag_tag] */
    int32_t piv_hist[(N_MAX + 1) * BVP_DIM];
    uint32_t abd_fingerprint;
} ABDSystem;

typedef enum {
    BVP_BRATU = 0,
    BVP_TROESCH = 1
} BvpKind;

typedef struct {
    BvpKind kind;
    double param; /* lambda for Bratu, mu for Troesch */
    double ua;
    double ub;
} BvpProblem;

typedef struct {
    int32_t N;
    double x[N_MAX + 1];               /* Mesh nodes in [0, 1] */
    double y[N_MAX + 1][BVP_DIM];      /* Solution & derivative at mesh nodes */
    double K[N_MAX][KD];               /* Collocation stage slopes K_{i,j} */
    double residual_norm;
    double defect_max;
    int32_t newton_iters;
    uint32_t abd_fp;
} BvpSolution;

void gauss_init_rule(GaussCollocRule *rule);
void bvp_eval_rhs(const BvpProblem *prob, double x, const double y[BVP_DIM],
                  double f[BVP_DIM], double J[BVP_DIM][BVP_DIM]);

void bvp_init_uniform_mesh(BvpSolution *sol, int32_t N, const BvpProblem *prob);
void bvp_refine_mesh(BvpSolution *sol, int32_t new_N, const GaussCollocRule *rule);

bool abd_condense_and_solve(const GaussCollocRule *rule, const BvpProblem *prob,
                            const BvpSolution *sol, ABDSystem *abd,
                            double dy[N_MAX + 1][BVP_DIM], double dK[N_MAX][KD],
                            double *out_res_norm);

int32_t bvp_newton_solve(const GaussCollocRule *rule, const BvpProblem *prob,
                         BvpSolution *sol, ABDSystem *abd, int32_t max_iters);

double bvp_eval_spline_at(const GaussCollocRule *rule, const BvpSolution *sol,
                          double xq, double *out_du);

#endif /* BVP_H */
