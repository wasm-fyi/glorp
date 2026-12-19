#include "csr_matrix.hpp"
#include <math.h>

namespace bicg {

void CsrMatrix::allocate(uint32_t num_rows, uint32_t max_nnz) {
    n = num_rows;
    nnz = 0;
    row_ptr = static_cast<uint32_t*>(glorp_malloc(sizeof(uint32_t) * (n + 1)));
    col_idx = static_cast<uint32_t*>(glorp_malloc(sizeof(uint32_t) * max_nnz));
    vals = static_cast<double*>(glorp_malloc(sizeof(double) * max_nnz));
    diag_pos = static_cast<uint32_t*>(glorp_malloc(sizeof(uint32_t) * n));
    for (uint32_t i = 0; i <= n; ++i) row_ptr[i] = 0;
    for (uint32_t i = 0; i < n; ++i) diag_pos[i] = 0;
}

void CsrMatrix::matvec(const double* x, double* y) const {
    for (uint32_t i = 0; i < n; ++i) {
        const uint32_t start = row_ptr[i];
        const uint32_t end = row_ptr[i + 1];
        double sum = 0.0;
        for (uint32_t k = start; k < end; ++k) {
            sum += vals[k] * x[col_idx[k]];
        }
        y[i] = sum;
    }
}

void Ilu0Precond::factorize(const CsrMatrix& a) {
    n = a.n;
    row_ptr = a.row_ptr;
    col_idx = a.col_idx;
    diag_pos = a.diag_pos;
    lu_vals = static_cast<double*>(glorp_malloc(sizeof(double) * a.nnz));
    for (uint32_t k = 0; k < a.nnz; ++k) {
        lu_vals[k] = a.vals[k];
    }

    int32_t* iw = static_cast<int32_t*>(glorp_malloc(sizeof(int32_t) * n));
    for (uint32_t i = 0; i < n; ++i) iw[i] = -1;

    for (uint32_t i = 0; i < n; ++i) {
        const uint32_t row_start = row_ptr[i];
        const uint32_t row_end = row_ptr[i + 1];
        for (uint32_t k = row_start; k < row_end; ++k) {
            iw[col_idx[k]] = static_cast<int32_t>(k);
        }

        const uint32_t d_i = diag_pos[i];
        for (uint32_t k = row_start; k < d_i; ++k) {
            const uint32_t j = col_idx[k];
            const double piv = lu_vals[diag_pos[j]];
            const double mult = lu_vals[k] / (fabs(piv) > 1e-30 ? piv : 1e-30);
            lu_vals[k] = mult;

            const uint32_t j_end = row_ptr[j + 1];
            for (uint32_t m = diag_pos[j] + 1; m < j_end; ++m) {
                const int32_t pos = iw[col_idx[m]];
                if (pos >= 0) {
                    lu_vals[pos] -= mult * lu_vals[m];
                }
            }
        }

        for (uint32_t k = row_start; k < row_end; ++k) {
            iw[col_idx[k]] = -1;
        }
    }
}

void Ilu0Precond::solve(const double* r, double* z) const {
    // Forward substitution: L * y = r (unit lower triangular)
    for (uint32_t i = 0; i < n; ++i) {
        double sum = r[i];
        const uint32_t start = row_ptr[i];
        const uint32_t d = diag_pos[i];
        for (uint32_t k = start; k < d; ++k) {
            sum -= lu_vals[k] * z[col_idx[k]];
        }
        z[i] = sum;
    }
    // Backward substitution: U * z = y
    for (int32_t i = static_cast<int32_t>(n) - 1; i >= 0; --i) {
        const uint32_t ui = static_cast<uint32_t>(i);
        double sum = z[ui];
        const uint32_t d = diag_pos[ui];
        const uint32_t end = row_ptr[ui + 1];
        for (uint32_t k = d + 1; k < end; ++k) {
            sum -= lu_vals[k] * z[col_idx[k]];
        }
        const double piv = lu_vals[d];
        z[ui] = sum / (fabs(piv) > 1e-30 ? piv : 1e-30);
    }
}

void build_advection_diffusion_2d(CsrMatrix& a, uint32_t nx, uint32_t ny, double peclet_x, double peclet_y, double reaction) {
    const uint32_t n = nx * ny;
    a.allocate(n, n * 5);

    const double h = 1.0 / static_cast<double>(nx + 1);
    const double diff = 1.0 / (h * h);
    const double inv_h = 1.0 / h;

    uint32_t idx = 0;
    for (uint32_t j = 0; j < ny; ++j) {
        const double yc = static_cast<double>(j + 1) * h - 0.5;
        for (uint32_t i = 0; i < nx; ++i) {
            const double xc = static_cast<double>(i + 1) * h - 0.5;
            const uint32_t row = j * nx + i;
            a.row_ptr[row] = idx;

            // Variable swirling velocity field with upwind + central stabilization
            const double vx = peclet_x * (0.6 - yc * 1.4);
            const double vy = peclet_y * (0.4 + xc * 1.3);

            const double vx_pos = vx > 0.0 ? vx : 0.0;
            const double vx_neg = vx < 0.0 ? -vx : 0.0;
            const double vy_pos = vy > 0.0 ? vy : 0.0;
            const double vy_neg = vy < 0.0 ? -vy : 0.0;

            const double c_south = -diff - vy_pos * inv_h;
            const double c_west  = -diff - vx_pos * inv_h;
            const double c_east  = -diff - vx_neg * inv_h;
            const double c_north = -diff - vy_neg * inv_h;
            const double c_diag  = 4.0 * diff + (vx_pos + vx_neg + vy_pos + vy_neg) * inv_h + reaction;

            if (j > 0) {
                a.col_idx[idx] = row - nx;
                a.vals[idx++] = c_south;
            }
            if (i > 0) {
                a.col_idx[idx] = row - 1;
                a.vals[idx++] = c_west;
            }
            a.diag_pos[row] = idx;
            a.col_idx[idx] = row;
            a.vals[idx++] = c_diag;
            if (i + 1 < nx) {
                a.col_idx[idx] = row + 1;
                a.vals[idx++] = c_east;
            }
            if (j + 1 < ny) {
                a.col_idx[idx] = row + nx;
                a.vals[idx++] = c_north;
            }
        }
    }
    a.row_ptr[n] = idx;
    a.nnz = idx;
}

void build_advection_diffusion_3d(CsrMatrix& a, uint32_t nx, uint32_t ny, uint32_t nz, double peclet) {
    const uint32_t n = nx * ny * nz;
    a.allocate(n, n * 7);

    const double h = 1.0 / static_cast<double>(nx + 1);
    const double diff = 1.0 / (h * h);
    const double inv_h = 1.0 / h;
    const uint32_t stride_z = nx * ny;

    uint32_t idx = 0;
    for (uint32_t k = 0; k < nz; ++k) {
        const double zc = static_cast<double>(k + 1) * h - 0.5;
        for (uint32_t j = 0; j < ny; ++j) {
            const double yc = static_cast<double>(j + 1) * h - 0.5;
            for (uint32_t i = 0; i < nx; ++i) {
                const double xc = static_cast<double>(i + 1) * h - 0.5;
                const uint32_t row = k * stride_z + j * nx + i;
                a.row_ptr[row] = idx;

                const double vx = peclet * (0.5 + 0.8 * yc);
                const double vy = peclet * (0.3 - 0.7 * zc);
                const double vz = peclet * (0.4 + 0.6 * xc);

                const double c_z0 = -diff - (vz > 0.0 ? vz : 0.0) * inv_h;
                const double c_y0 = -diff - (vy > 0.0 ? vy : 0.0) * inv_h;
                const double c_x0 = -diff - (vx > 0.0 ? vx : 0.0) * inv_h;
                const double c_x1 = -diff - (vx < 0.0 ? -vx : 0.0) * inv_h;
                const double c_y1 = -diff - (vy < 0.0 ? -vy : 0.0) * inv_h;
                const double c_z1 = -diff - (vz < 0.0 ? -vz : 0.0) * inv_h;
                const double c_diag = 6.0 * diff + (fabs(vx) + fabs(vy) + fabs(vz)) * inv_h + 1.5;

                if (k > 0) {
                    a.col_idx[idx] = row - stride_z;
                    a.vals[idx++] = c_z0;
                }
                if (j > 0) {
                    a.col_idx[idx] = row - nx;
                    a.vals[idx++] = c_y0;
                }
                if (i > 0) {
                    a.col_idx[idx] = row - 1;
                    a.vals[idx++] = c_x0;
                }
                a.diag_pos[row] = idx;
                a.col_idx[idx] = row;
                a.vals[idx++] = c_diag;
                if (i + 1 < nx) {
                    a.col_idx[idx] = row + 1;
                    a.vals[idx++] = c_x1;
                }
                if (j + 1 < ny) {
                    a.col_idx[idx] = row + nx;
                    a.vals[idx++] = c_y1;
                }
                if (k + 1 < nz) {
                    a.col_idx[idx] = row + stride_z;
                    a.vals[idx++] = c_z1;
                }
            }
        }
    }
    a.row_ptr[n] = idx;
    a.nnz = idx;
}

double vec_dot(uint32_t n, const double* a, const double* b) {
    double s = 0.0;
    for (uint32_t i = 0; i < n; ++i) s += a[i] * b[i];
    return s;
}

double vec_norm2(uint32_t n, const double* a) {
    return sqrt(vec_dot(n, a, a));
}

} // namespace bicg
