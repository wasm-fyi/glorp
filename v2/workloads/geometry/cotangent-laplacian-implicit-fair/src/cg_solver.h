#ifndef CG_SOLVER_H
#define CG_SOLVER_H

#include "laplacian.h"

typedef struct {
    int32_t total_cg_iters;
    double final_residual;
} CGStats;

CGStats implicit_fair_step(const CotanCSR *csr, TriMesh *m, int32_t max_iters, double tol);

#endif
