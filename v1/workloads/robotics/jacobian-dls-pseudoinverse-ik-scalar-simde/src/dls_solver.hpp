#ifndef DLS_SOLVER_HPP
#define DLS_SOLVER_HPP

#include "kinematics.hpp"

struct IkSolveResult {
    double pos_err;
    double rot_err;
    double min_sigma;
    double lambda_used;
    int iters;
    bool converged;
};

IkSolveResult solve_dls_ik(
    const ArmModel &arm,
    const SE3 &target,
    double q[NUM_JOINTS],
    int max_iters,
    double pos_tol,
    double rot_tol
);

#endif
