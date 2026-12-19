#include "lobpcg.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static CsrMatrix *alloc_csr(int n, int max_nnz) {
    CsrMatrix *m = (CsrMatrix *)glorp_malloc(sizeof(CsrMatrix));
    m->n = n;
    m->nnz = 0;
    m->row_ptr = (int *)glorp_malloc((size_t)(n + 1) * sizeof(int));
    m->col_idx = (int *)glorp_malloc((size_t)max_nnz * sizeof(int));
    m->values = (double *)glorp_malloc((size_t)max_nnz * sizeof(double));
    m->diag = (double *)glorp_malloc((size_t)n * sizeof(double));
    return m;
}

/* 2D variable-coefficient 9-point FEM/FDM SPD stiffness matrix on nx x ny grid */
CsrMatrix *build_fem_2d_csr(int nx, int ny) {
    int n = nx * ny;
    CsrMatrix *A = alloc_csr(n, n * 9);
    int nnz = 0;
    A->row_ptr[0] = 0;

    for (int iy = 0; iy < ny; iy++) {
        for (int ix = 0; ix < nx; ix++) {
            int r = iy * nx + ix;
            double x = (double)(ix + 1) / (double)(nx + 1);
            double y = (double)(iy + 1) / (double)(ny + 1);
            /* Smooth anisotropic positive material stiffness kappa(x, y) */
            double kappa = 1.0 + 0.65 * sin(3.141592653589793 * x) * cos(2.0 * 3.141592653589793 * y)
                               + 0.35 * x * y;
            double orth = 1.0 * kappa;
            double diag_c = 0.22 * kappa;
            double dval = 4.0 * orth + 4.0 * diag_c + 0.015 * (1.0 + x);

            int cols[9];
            double vals[9];
            int cnt = 0;

            for (int dy = -1; dy <= 1; dy++) {
                int ny_i = iy + dy;
                if (ny_i < 0 || ny_i >= ny) continue;
                for (int dx = -1; dx <= 1; dx++) {
                    int nx_i = ix + dx;
                    if (nx_i < 0 || nx_i >= nx) continue;
                    int c = ny_i * nx + nx_i;
                    double v;
                    if (dx == 0 && dy == 0) {
                        v = dval;
                    } else if (dx == 0 || dy == 0) {
                        /* Symmetric edge average kappa */
                        double x2 = (double)(nx_i + 1) / (double)(nx + 1);
                        double y2 = (double)(ny_i + 1) / (double)(ny + 1);
                        double k2 = 1.0 + 0.65 * sin(3.141592653589793 * x2) * cos(2.0 * 3.141592653589793 * y2)
                                        + 0.35 * x2 * y2;
                        v = -0.5 * (kappa + k2);
                    } else {
                        double x2 = (double)(nx_i + 1) / (double)(nx + 1);
                        double y2 = (double)(ny_i + 1) / (double)(ny + 1);
                        double k2 = 1.0 + 0.65 * sin(3.141592653589793 * x2) * cos(2.0 * 3.141592653589793 * y2)
                                        + 0.35 * x2 * y2;
                        v = -0.11 * (kappa + k2);
                    }
                    cols[cnt] = c;
                    vals[cnt] = v;
                    cnt++;
                }
            }

            /* Adjust diagonal for strict SPD diagonal dominance */
            double off_sum = 0.0;
            int diag_pos = -1;
            for (int t = 0; t < cnt; t++) {
                if (cols[t] == r) diag_pos = t;
                else off_sum += fabs(vals[t]);
            }
            vals[diag_pos] = off_sum + 0.04 + 0.03 * (x + y);
            A->diag[r] = vals[diag_pos];

            for (int t = 0; t < cnt; t++) {
                A->col_idx[nnz] = cols[t];
                A->values[nnz] = vals[t];
                nnz++;
            }
            A->row_ptr[r + 1] = nnz;
        }
    }
    A->nnz = nnz;
    return A;
}

/* 3D 7-point anisotropic SPD stiffness matrix on nx x ny x nz grid */
CsrMatrix *build_aniso_3d_csr(int nx, int ny, int nz) {
    int n = nx * ny * nz;
    CsrMatrix *A = alloc_csr(n, n * 7);
    int nnz = 0;
    A->row_ptr[0] = 0;

    for (int iz = 0; iz < nz; iz++) {
        for (int iy = 0; iy < ny; iy++) {
            for (int ix = 0; ix < nx; ix++) {
                int r = (iz * ny + iy) * nx + ix;
                double wx = 1.4, wy = 0.9, wz = 0.55;
                double diag = 2.0 * (wx + wy + wz) + 0.02 * (1.0 + 0.1 * (double)(ix + iy + iz));
                A->diag[r] = diag;

                if (iz > 0) { A->col_idx[nnz] = r - nx * ny; A->values[nnz++] = -wz; }
                if (iy > 0) { A->col_idx[nnz] = r - nx;      A->values[nnz++] = -wy; }
                if (ix > 0) { A->col_idx[nnz] = r - 1;       A->values[nnz++] = -wx; }
                A->col_idx[nnz] = r;
                A->values[nnz++] = diag;
                if (ix + 1 < nx) { A->col_idx[nnz] = r + 1;       A->values[nnz++] = -wx; }
                if (iy + 1 < ny) { A->col_idx[nnz] = r + nx;      A->values[nnz++] = -wy; }
                if (iz + 1 < nz) { A->col_idx[nnz] = r + nx * ny; A->values[nnz++] = -wz; }
                A->row_ptr[r + 1] = nnz;
            }
        }
    }
    A->nnz = nnz;
    return A;
}

/* Tail-recursive row range kernel for CSR SpMM using Wasm 3.0 musttail + relaxed-simd */
static void spmm_rows_tail(
    const CsrMatrix *A,
    const double *X,
    double *Y,
    int k,
    int r,
    int r_end
) {
    if (r >= r_end) return;

    int start = A->row_ptr[r];
    int end = A->row_ptr[r + 1];
    int n = A->n;
    v128_t mask = wasm_i64x2_splat(-1LL);

    if (k == 4) {
        double acc0 = 0.0, acc1 = 0.0, acc2 = 0.0, acc3 = 0.0;
        for (int p = start; p < end; p++) {
            int c = A->col_idx[p];
            double a = A->values[p];
            v128_t va = wasm_f64x2_splat(a);
            v128_t x01 = wasm_i64x2_relaxed_laneselect(
                wasm_f64x2_make(X[c], X[n + c]),
                wasm_f64x2_splat(0.0),
                mask
            );
            v128_t x23 = wasm_i64x2_relaxed_laneselect(
                wasm_f64x2_make(X[2 * n + c], X[3 * n + c]),
                wasm_f64x2_splat(0.0),
                mask
            );
            v128_t p01 = wasm_f64x2_mul(va, x01);
            v128_t p23 = wasm_f64x2_mul(va, x23);
            acc0 += wasm_f64x2_extract_lane(p01, 0);
            acc1 += wasm_f64x2_extract_lane(p01, 1);
            acc2 += wasm_f64x2_extract_lane(p23, 0);
            acc3 += wasm_f64x2_extract_lane(p23, 1);
        }
        Y[r] = acc0;
        Y[n + r] = acc1;
        Y[2 * n + r] = acc2;
        Y[3 * n + r] = acc3;
    } else {
        for (int col = 0; col < k; col++) {
            double acc = 0.0;
            const double *xcol = X + (size_t)col * (size_t)n;
            for (int p = start; p < end; p++) {
                acc += A->values[p] * xcol[A->col_idx[p]];
            }
            Y[(size_t)col * (size_t)n + (size_t)r] = acc;
        }
    }

    __attribute__((musttail)) return spmm_rows_tail(A, X, Y, k, r + 1, r_end);
}

void csr_spmm(const CsrMatrix *A, const double *X, double *Y, int k) {
    spmm_rows_tail(A, X, Y, k, 0, A->n);
}

/* Symmetric Gauss-Seidel (SSOR) preconditioner M^{-1} R -> W for k columns */
void csr_ssor_precond(const CsrMatrix *A, const double *R, double *W, int k, double omega, int sweeps) {
    int n = A->n;
    for (int col = 0; col < k; col++) {
        const double *rcol = R + (size_t)col * (size_t)n;
        double *wcol = W + (size_t)col * (size_t)n;
        for (int i = 0; i < n; i++) wcol[i] = 0.0;

        for (int sw = 0; sw < sweeps; sw++) {
            for (int i = 0; i < n; i++) {
                int start = A->row_ptr[i];
                int end = A->row_ptr[i + 1];
                double sigma = 0.0;
                for (int p = start; p < end; p++) {
                    int c = A->col_idx[p];
                    if (c != i) sigma += A->values[p] * wcol[c];
                }
                double target = (rcol[i] - sigma) / A->diag[i];
                wcol[i] = (1.0 - omega) * wcol[i] + omega * target;
            }
            for (int i = n - 1; i >= 0; i--) {
                int start = A->row_ptr[i];
                int end = A->row_ptr[i + 1];
                double sigma = 0.0;
                for (int p = start; p < end; p++) {
                    int c = A->col_idx[p];
                    if (c != i) sigma += A->values[p] * wcol[c];
                }
                double target = (rcol[i] - sigma) / A->diag[i];
                wcol[i] = (1.0 - omega) * wcol[i] + omega * target;
            }
        }
    }
}
