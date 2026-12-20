#pragma once

#include <stdint.h>
#include "csr_matrix.hpp"

namespace bicg {

struct SolveReport {
    uint32_t iters = 0;
    uint32_t restarts = 0;
    double rel_residual = 0.0;
    bool converged = false;
};

SolveReport solve_bicgstab(
    const CsrMatrix& a,
    const Ilu0Precond* precond,
    const double* b,
    double* x,
    uint32_t max_iters,
    double tol
);

} // namespace bicg
