#ifndef QP_SOLVER_H
#define QP_SOLVER_H

#include "trajopt_types.h"

/* Sparse linear collision constraint:
 *   g_val + a0 . dq[t] + a1 . dq[t+1] >= d_safe
 * with L1 hinge penalty mu * max(0, d_safe - (g_val + a0 . dq[t] + a1 . dq[t+1])).
 */
typedef struct {
    int32_t t_idx;          /* segment [t_idx, t_idx+1] */
    double g_val;           /* current signed distance */
    double d_safe;          /* required safety clearance */
    double a0[TRAJ_DOF];    /* gradient wrt dq[t_idx] */
    double a1[TRAJ_DOF];    /* gradient wrt dq[t_idx + 1] */
} SweptConstraint;

typedef struct {
    double *P;              /* TRAJ_VARS x TRAJ_VARS SPD Hessian (Memory64) */
    double q_lin[TRAJ_VARS];
    double l_box[TRAJ_VARS];
    double u_box[TRAJ_VARS];
    SweptConstraint *cons;
    int32_t num_cons;
    double mu;              /* L1 hinge penalty coefficient */
} TrajQPProblem;

/* Solves the convexified TrajOpt QP via Cholesky-preconditioned ADMM.
 * Returns number of ADMM iterations executed. */
int32_t trajopt_solve_qp_admm(const TrajQPProblem *prob,
                              double dq_out[TRAJ_VARS],
                              double *model_obj_out);

#endif /* QP_SOLVER_H */
