#ifndef SQP_H
#define SQP_H

#include <stdint.h>
#include <stddef.h>

#define SQP_MAX_N 16
#define SQP_MAX_M 24
/* Total inequality/equality constraints in QP subproblem: m + 2*n (bounds) */
#define SQP_MAX_QP_CON (SQP_MAX_M + 2 * SQP_MAX_N)

typedef void (*sqp_eval_fn)(
    int32_t n,
    int32_t m,
    const double *x,
    double *f_out,
    double *grad_f,   /* [n], may be NULL */
    double *c_out,    /* [m], c[0..meq-1]=0, c[meq..m-1]>=0 */
    double *jac_out,  /* [m * n] row-major, may be NULL */
    void *ctx
);

typedef struct {
    int32_t n;
    int32_t m_eq;
    int32_t m_total;
    double x0[SQP_MAX_N];
    double lb[SQP_MAX_N];
    double ub[SQP_MAX_N];
    sqp_eval_fn eval;
    void *ctx;
} sqp_problem_t;

typedef struct {
    int32_t max_iter;
    int32_t watchdog_len;
    double tol_kkt;
    double tol_feas;
} sqp_options_t;

typedef struct {
    double x[SQP_MAX_N];
    double lambda[SQP_MAX_M];
    double f_val;
    double max_viol;
    double kkt_res;
    int32_t iterations;
    int32_t qp_pivots;
    int32_t soc_steps;
    int32_t watchdog_restarts;
    int32_t converged;
} sqp_result_t;

/* Relaxed-SIMD dot product helper */
double sqp_dot(int32_t n, const double *a, const double *b);

/* Active-set primal-dual QP solver:
 *   min 0.5 d^T H d + g^T d
 *   s.t. A_eq d + b_eq = 0  (first m_eq rows)
 *        A_ineq d + b_ineq >= 0 (next m_ineq rows)
 *        dl <= d <= du
 * Returns 1 if solved, 0 if infeasible (elastic fallback should be used). */
int32_t qp_solve_active_set(
    int32_t n,
    int32_t m_eq,
    int32_t m_total,
    const double *H,      /* [n * n] SPD */
    const double *g,      /* [n] */
    const double *J,      /* [m_total * n] */
    const double *c,      /* [m_total], linearized constraint J*d + c */
    const double *dl,     /* [n] */
    const double *du,     /* [n] */
    double *d_out,        /* [n] */
    double *lam_out,      /* [m_total] */
    int32_t *pivots_out
);

/* Elastic penalty QP fallback when linearized constraints are inconsistent */
int32_t qp_solve_elastic(
    int32_t n,
    int32_t m_eq,
    int32_t m_total,
    const double *H,
    const double *g,
    const double *J,
    const double *c,
    const double *dl,
    const double *du,
    double penalty_rho,
    double *d_out,
    double *lam_out,
    int32_t *pivots_out
);

void sqp_solve(const sqp_problem_t *prob, const sqp_options_t *opt, sqp_result_t *res);

int32_t nlp_suite_count(void);
void nlp_suite_get(int32_t idx, sqp_problem_t *prob_out);

#endif /* SQP_H */
