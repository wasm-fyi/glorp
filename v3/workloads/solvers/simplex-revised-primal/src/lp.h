#ifndef GLORP_SIMPLEX_LP_H
#define GLORP_SIMPLEX_LP_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include "glorp_shim.h"

#define LP_INF 1e20
#define LP_FEAS_TOL 1e-7
#define LP_DUAL_TOL 1e-7
#define LP_PIVOT_TOL 1e-8
#define LP_DROP_TOL 1e-13
#define LP_MARKOWITZ_U 0.1
#define LP_MAX_FT_UPDATES 48

typedef enum {
    VAR_BASIC = 0,
    VAR_AT_LOWER = 1,
    VAR_AT_UPPER = 2,
    VAR_FIXED = 3,
    VAR_FREE = 4
} VarStatus;

typedef enum {
    LP_STATUS_OPTIMAL = 0,
    LP_STATUS_INFEASIBLE = 1,
    LP_STATUS_UNBOUNDED = 2,
    LP_STATUS_ITER_LIMIT = 3,
    LP_STATUS_NUMERICAL = 4
} LpStatus;

/* Compressed Sparse Column (CSC) LP problem:
 *   min c^T x  s.t.  A x = b,  lb <= x <= ub
 * Columns 0 .. n_struct-1 are structural variables;
 * Columns n_struct .. n_total-1 are logical (+e_i) slack/equality columns.
 */
typedef struct {
    int m;          /* number of constraints (rows) */
    int n_struct;   /* number of structural columns */
    int n_total;    /* n_struct + m */
    int nnz;        /* total nonzeros in A (including m logical +1 entries) */

    int *col_ptr;   /* length n_total + 1 */
    int *row_idx;   /* length nnz */
    double *val;    /* length nnz */

    double *c;      /* objective coefficients (length n_total) */
    double *b;      /* RHS vector (length m) */
    double *lb;     /* lower bounds (length n_total) */
    double *ub;     /* upper bounds (length n_total) */

    /* Ruiz equilibration scaling factors (1.0 when unscaled) */
    double *row_scale; /* length m */
    double *col_scale; /* length n_total */
    double obj_offset;
} LpModel;

/* Sparse entry for L/U/FT-eta storage */
typedef struct {
    int idx;
    double val;
} SparseEntry;

/* Dynamic sparse vector for U rows and FT row-etas */
typedef struct {
    int len;
    int cap;
    SparseEntry *entries;
} SparseVec;

/* Forrest-Tomlin row-eta vector:
 *   y[target_row] -= sum_k mult[k] * y[idx[k]]
 */
typedef struct {
    int target_row;
    int start;
    int len;
} FtEta;

/* Markowitz Sparse LU + Forrest-Tomlin Eta-File Basis Inverse */
typedef struct {
    int m;
    int valid;

    /* Row permutation P: perm_row = row_to_perm[orig_row], orig_row = perm_to_row[perm_row] */
    int *perm_to_row;
    int *row_to_perm;

    /* Basis column mapping: basis_pos = col_to_basis[u_col], u_col = basis_to_col[basis_pos] */
    int *col_to_basis;
    int *basis_to_col;

    /* Triangular ordering of U rows/cols: ord[0..m-1], rank[id] = position in ord */
    int *ord;
    int *rank;

    /* Static Markowitz L factor stored column-wise in permuted row coordinates */
    int *l_col_ptr;
    int *l_row_idx;
    double *l_val;
    int l_nnz;
    int l_cap;

    /* Dynamic U factor stored row-wise (strictly off-diagonal entries; diagonal in u_diag) */
    double *u_diag;
    SparseVec *u_rows;

    /* Forrest-Tomlin row-eta pool */
    FtEta ft_etas[LP_MAX_FT_UPDATES + 2];
    int num_ft;
    SparseEntry *ft_pool;
    int ft_pool_len;
    int ft_pool_cap;

    /* Scratch workspaces (allocated once per LP) */
    double *w_tmp;
    double *x_tmp;
    double *spike;
    int *mark;
    int mark_stamp;

    /* Factorization telemetry */
    int refactor_count;
    int ft_update_count;
    int total_l_nnz;
    int total_u_nnz;
} LuFactor;

/* Complete Revised Primal Simplex Solver State */
typedef struct {
    LpModel *lp;
    LuFactor lu;

    int *basis;       /* basis[i] = var index in basis position i (0..m-1) */
    uint8_t *status;  /* VarStatus for each var 0..n_total-1 */
    double *x;        /* current primal solution (0..n_total-1) */
    double *x_basic;  /* x[basis[i]] cached for fast ratio test (0..m-1) */
    double *pi;       /* dual multipliers B^T pi = c_B (0..m-1) */
    double *c_work;   /* active objective (Phase I composite or Phase II true c) */

    /* Devex steepest-edge approximation state */
    double *devex_w;  /* approximate weights gamma_j >= 1.0 (0..n_total-1) */
    uint8_t *ref_set; /* 1 if var j is in current Devex reference frame */
    int devex_resets;
    int devex_updates;

    /* Iteration working vectors */
    double *alpha;    /* FTRAN direction d = B^{-1} a_q (length m) */
    double *w_enter;  /* intermediate L^{-1} P a_q saved for Forrest-Tomlin */
    double *rho;      /* BTRAN pivot row B^{-T} e_p (length m) */
    double *rhs_tmp;  /* scratch length m */

    /* Active pivot step state (passed across tail-call state machine) */
    int phase;        /* 1 = Phase I, 2 = Phase II */
    int iter;
    int max_iter;
    int enter_col;
    int enter_dir;    /* +1 increasing from lb, -1 decreasing from ub */
    double enter_rc;
    int leave_pos;    /* -1 => bound flip, -2 => unbounded */
    int leave_to_ub;  /* 1 if leaving var hits upper bound, 0 if lower bound */
    double step_theta;
    double pivot_val;
    int degen_streak;
    double feas_tol;
    double dual_tol;

    /* Telemetry */
    int phase1_iters;
    int phase2_iters;
    int bound_flips;
    int degen_steps;
    int harris_picks;
    LpStatus final_status;
    double optimal_obj;
    double primal_resid;
    double dual_resid;
    double duality_gap;
} SimplexSolver;

/* lp_model & benchmark builders */
void lp_model_init(LpModel *lp, int m, int n_struct, int est_nnz);
void lp_apply_ruiz_scaling(LpModel *lp);

/* lu_eta.c */
void lu_init(LuFactor *lu, int m);
int lu_factorize(LuFactor *lu, const LpModel *lp, const int *basis);
void lu_ftran(LuFactor *lu, const double *rhs, double *out, double *save_w);
void lu_btran(LuFactor *lu, const double *rhs, double *out);
int lu_update_ft(LuFactor *lu, int leave_pos, const double *w_enter);
double simd_dot_f64(const double *a, const double *b, int n);
void simd_axpy_f64(double *y, double alpha, const double *x, int n);

/* pricing_ratio.c */
void devex_reset(SimplexSolver *s);
int devex_price(SimplexSolver *s, int *out_dir, double *out_rc);
void devex_update(SimplexSolver *s, int enter_col, int leave_var, int leave_pos, double pivot);
int harris_ratio_test(SimplexSolver *s, int enter_col, int enter_dir,
                      double *out_theta, int *out_to_ub);

/* simplex_core.c */
void simplex_init(SimplexSolver *s, LpModel *lp, int max_iter);
LpStatus simplex_solve(SimplexSolver *s);
void simplex_compute_residuals(SimplexSolver *s, const LpModel *orig_lp);

/* netlib_bench.c */
void build_netlib_instance(int idx, LpModel *out_orig, LpModel *out_scaled);
const char *netlib_instance_name(int idx);
#define NUM_NETLIB_INSTANCES 6

#endif /* GLORP_SIMPLEX_LP_H */
