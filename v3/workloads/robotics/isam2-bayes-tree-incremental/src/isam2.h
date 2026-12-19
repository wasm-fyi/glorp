#ifndef ISAM2_H
#define ISAM2_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <wasm_simd128.h>

/* -------------------------------------------------------------------------
 * Kaess iSAM2 Incremental SLAM Solver over Wasm 3.0 GC Clique Bayes Tree
 * ------------------------------------------------------------------------- */

#define ISAM_MAX_VARS       160
#define ISAM_MAX_DOFS       480
#define ISAM_MAX_FACTORS    512
#define ISAM_MAX_CLIQUES    2048
#define ISAM_MAX_SUB_VARS   160
#define ISAM_MAX_SUB_DOFS   384
#define ISAM_MAX_SEP_VARS   48

typedef enum {
    VAR_POSE2 = 0,     /* (x, y, theta) -> 3 DOFs */
    VAR_LANDMARK2 = 1  /* (lx, ly)      -> 2 DOFs */
} VarKind;

typedef enum {
    FAC_PRIOR_POSE = 0,
    FAC_BETWEEN_POSE = 1,
    FAC_LANDMARK_OBS = 2
} FactorKind;

typedef struct {
    int32_t offset;
    int32_t dof;
} VarLayout;

typedef struct {
    VarKind kind;
    int32_t dof;
    int32_t scalar_off;
    double theta[3];     /* Current linearization point */
    uint8_t active;
} SlamVar;

/* Linearized Gaussian factor: || A0 * dx_{v0} + A1 * dx_{v1} - b ||^2 (whitened) */
typedef struct {
    FactorKind kind;
    int32_t v0;
    int32_t v1;          /* -1 for unary prior */
    double meas[3];
    double sqrt_info[3]; /* Diagonal square-root information (1 / sigma) */
    double huber_delta;
    /* Cached linearized whitened Jacobian & RHS around current Theta */
    int32_t rows;        /* 2 or 3 */
    int32_t d0;          /* 2 or 3 */
    int32_t d1;          /* 0, 2, or 3 */
    double a0[9];        /* rows x d0 */
    double a1[9];        /* rows x d1 */
    double b[3];         /* rows */
    uint8_t lin_valid;
} SlamFactor;

/* Marginal separator Gaussian factor stored at the root of each clique / orphan subtree:
 * || R_sep * dx_sep - b_sep ||^2 */
typedef struct {
    int32_t clique_id;
    int32_t sep_vars[ISAM_MAX_SEP_VARS];
    int32_t n_sep_vars;
    int32_t s_dim;
    double *mat;         /* s_dim x s_dim upper-triangular marginal factor */
    double *rhs;         /* s_dim */
} OrphanFactor;

typedef struct {
    SlamVar vars[ISAM_MAX_VARS];
    VarLayout layouts[ISAM_MAX_VARS]; /* Mirrors var_off_ptr passed to GC WAT */
    int32_t var_count;
    int32_t total_dofs;

    double delta[ISAM_MAX_DOFS];

    SlamFactor factors[ISAM_MAX_FACTORS];
    int32_t factor_count;

    /* Per-clique cached separator marginal factor (indexed by GC clique_id) */
    OrphanFactor *clique_marginals;
    int32_t max_cliques;

    double beta_relin;
    double beta_backsub;
    int32_t relin_skip;
    int32_t step_counter;
    int32_t total_relin_vars;
    int32_t total_affected_vars;
} ISAM2Solver;

/* Wasm 3.0 GC Bayes-Tree Bridge (src/bayes_tree_gc.wat) */
extern void gc_bt_reset(int32_t max_cliques, int32_t max_vars);
extern int32_t gc_bt_mark_var_affected(int32_t var_id);
extern void gc_bt_detach_affected(int32_t *aff_vars_out, int32_t *orphans_out, int32_t *counts_out);
extern int32_t gc_bt_get_clique_sep(int32_t cid, int32_t *out_sep);
extern int32_t gc_bt_create_clique(
    int32_t parent_id,
    const int32_t *f_ptr, int32_t n_f,
    const int32_t *s_ptr, int32_t n_s,
    const double *r_ptr, const double *s_mat_ptr, const double *rhs_ptr,
    int32_t f_dim, int32_t s_dim
);
extern void gc_bt_reattach_orphan(int32_t orphan_cid, int32_t parent_cid);
extern void gc_bt_partial_backsub(double *delta_buf, const VarLayout *layouts, double beta);
extern uint64_t gc_bt_digest(void);

static inline double wrap_pi(double a) {
    while (a > 3.14159265358979323846) a -= 6.28318530717958647692;
    while (a < -3.14159265358979323846) a += 6.28318530717958647692;
    return a;
}

/* Nonlinear factor linearization & Relaxed-SIMD QR primitives (src/factors.c) */
void factor_linearize(const ISAM2Solver *s, SlamFactor *f);
double slam_total_error(const ISAM2Solver *s);
void relaxed_householder_apply(double *mat, int32_t stride, int32_t m_rows, int32_t start_row,
                               int32_t col0, int32_t ncols, const double *v, double beta);

/* Incremental QR Elimination & Chordal Bayes-Tree Clique Construction (src/qr_elim.c) */
void isam2_reeliminate_affected(ISAM2Solver *s,
                                const int32_t *aff_vars, int32_t n_aff,
                                const int32_t *orphan_cids, int32_t n_orphans);

/* iSAM2 Incremental SLAM Driver (src/isam2.c) */
void isam2_init(ISAM2Solver *s);
int32_t isam2_add_var(ISAM2Solver *s, VarKind kind, const double init_val[3]);
int32_t isam2_add_prior(ISAM2Solver *s, int32_t v0, const double meas[3], const double sig[3]);
int32_t isam2_add_between(ISAM2Solver *s, int32_t v0, int32_t v1, const double meas[3], const double sig[3], double huber);
int32_t isam2_add_landmark_obs(ISAM2Solver *s, int32_t pose_v, int32_t lm_v, double mx, double my, double sig, double huber);
void isam2_update(ISAM2Solver *s, const int32_t *new_factors, int32_t n_new_fac, const int32_t *new_vars, int32_t n_new_vars);

#endif /* ISAM2_H */
