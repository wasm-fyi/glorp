#pragma once

#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"

namespace bicg {

struct CsrMatrix {
    uint32_t n = 0;
    uint32_t nnz = 0;
    uint32_t* row_ptr = nullptr;
    uint32_t* col_idx = nullptr;
    double* vals = nullptr;
    uint32_t* diag_pos = nullptr;

    void allocate(uint32_t num_rows, uint32_t max_nnz);
    void matvec(const double* x, double* y) const;
};

struct Ilu0Precond {
    uint32_t n = 0;
    uint32_t* row_ptr = nullptr;
    uint32_t* col_idx = nullptr;
    uint32_t* diag_pos = nullptr;
    double* lu_vals = nullptr;

    void factorize(const CsrMatrix& a);
    void solve(const double* r, double* z) const;
};

void build_advection_diffusion_2d(CsrMatrix& a, uint32_t nx, uint32_t ny, double peclet_x, double peclet_y, double reaction);
void build_advection_diffusion_3d(CsrMatrix& a, uint32_t nx, uint32_t ny, uint32_t nz, double peclet);

double vec_dot(uint32_t n, const double* a, const double* b);
double vec_norm2(uint32_t n, const double* a);

} // namespace bicg
