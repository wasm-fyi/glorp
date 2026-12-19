#ifndef WBC_HPP
#define WBC_HPP

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

static constexpr int32_t WBC_NV = 18;      // 6 base + 8 leg/support + 4 arm joints
static constexpr int32_t WBC_NF = 12;      // 4 contact points x 3D GRF (fx, fy, fz)
static constexpr int32_t WBC_N  = WBC_NV + WBC_NF; // 30 decision variables [qdd, f_c]
static constexpr int32_t WBC_M  = 46;      // 6 centroidal eq + 20 friction/Fz + 8 stance + 12 torque

struct RobotState {
    double com_pos[3];
    double com_vel[3];
    double base_rpy[3];
    double base_omega[3];
    double foot_pos[4][3];
    uint8_t foot_in_contact[4];
    double q[WBC_NV];
    double qd[WBC_NV];
    double ee_pos[3];
};

struct WbcTask {
    double com_ref[3];
    double com_vel_ref[3];
    double rpy_ref[3];
    double ee_ref[3];
    double q_posture[WBC_NV];
    double ext_wrench[6];
    double mu_friction;
    double fz_min;
    double fz_max;
};

struct WbcQpProblem {
    double P[WBC_N * WBC_N];     // Symmetric positive semidefinite Hessian
    double q[WBC_N];             // Linear cost gradient
    double A[WBC_M * WBC_N];     // Constraint matrix (row-major)
    double l[WBC_M];             // Lower bounds
    double u[WBC_M];             // Upper bounds
    double M_mat[WBC_NV * WBC_NV]; // Joint-space inertia matrix (saved for torque recovery)
    double h_bias[WBC_NV];       // Coriolis + gravity bias
};

struct OsqpWorkspace {
    double K[WBC_N * WBC_N];     // Regularized normal matrix P + sigma*I + A^T R A
    double L[WBC_N * WBC_N];     // Unit lower-triangular Cholesky factor
    double D[WBC_N];             // Diagonal factor
    double rho_vec[WBC_M];       // Per-constraint ADMM penalty
    uint8_t is_eq[WBC_M];        // 1 if l[i] == u[i]
    uint8_t active_mask[WBC_M];  // Active set mask from box projection

    double x[WBC_N];
    double x_tilde[WBC_N];
    double z[WBC_M];
    double z_prev[WBC_M];
    double y[WBC_M];
    double rhs[WBC_N];
    double sol[WBC_N];
    double Ax[WBC_M];
    double ATy[WBC_N];
    double Px[WBC_N];

    double sigma;
    double rho;
    double alpha;
    int32_t iters_taken;
    int32_t refactor_count;
    int32_t active_count;
    double primal_res;
    double dual_res;
    uint32_t active_fingerprint;
};

struct WbcStepSummary {
    double com_acc[3];
    double total_fz;
    double tau[12];
    double f_contact[WBC_NF];
    double primal_res;
    double dual_res;
    int32_t iters;
    uint32_t active_fp;
};

extern "C" {
__attribute__((import_module("wbc_hints"), import_name("wbc_clamp_box_hinted")))
int32_t wbc_clamp_box_hinted(double *z_ptr, const double *v_ptr, const double *l_ptr,
                             const double *u_ptr, int32_t m, uint8_t *mask_ptr);
__attribute__((import_module("wbc_hints"), import_name("wbc_check_converged_hinted")))
int32_t wbc_check_converged_hinted(double rp, double rd, double eps_p, double eps_d);
}

void wbc_init_state(RobotState *st, int32_t phase);
void wbc_update_task(const RobotState *st, WbcTask *task, int32_t tick);
void wbc_build_qp(const RobotState *st, const WbcTask *task, WbcQpProblem *qp);
void wbc_integrate_state(RobotState *st, const double *x_sol, double dt);

void osqp_init_workspace(OsqpWorkspace *ws);
int32_t osqp_solve(const WbcQpProblem *qp, OsqpWorkspace *ws, int32_t max_iters, bool warm_start);
void wbc_extract_summary(const WbcQpProblem *qp, const OsqpWorkspace *ws, WbcStepSummary *out);

#endif // WBC_HPP
