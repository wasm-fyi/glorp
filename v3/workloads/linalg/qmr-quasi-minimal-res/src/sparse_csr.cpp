#include "qmr.hpp"
#include "glorp_shim.h"
#include "math.h"
#include "string.h"
#include <wasm_simd128.h>

Cplx cplx_div(Cplx a, Cplx b) {
    double br = fabs(b.re), bi = fabs(b.im);
    if (br >= bi) {
        double r = b.im / b.re;
        double den = b.re + r * b.im;
        return {(a.re + r * a.im) / den, (a.im - r * a.re) / den};
    } else {
        double r = b.re / b.im;
        double den = b.im + r * b.re;
        return {(r * a.re + a.im) / den, (r * a.im - a.re) / den};
    }
}

double cplx_abs(Cplx a) {
    double x = fabs(a.re), y = fabs(a.im);
    if (x < y) { double t = x; x = y; y = t; }
    if (x == 0.0) return 0.0;
    double r = y / x;
    return x * sqrt(1.0 + r * r);
}

static CsrCplx alloc_csr(int32_t n, int32_t max_nnz) {
    CsrCplx A;
    A.n = n;
    A.nnz = 0;
    A.row_ptr = (int32_t *)glorp_malloc((size_t)(n + 1) * sizeof(int32_t));
    A.col_idx = (int32_t *)glorp_malloc((size_t)max_nnz * sizeof(int32_t));
    A.vals = (Cplx *)glorp_malloc((size_t)max_nnz * sizeof(Cplx));
    A.diag_inv = (Cplx *)glorp_malloc((size_t)n * sizeof(Cplx));
    return A;
}

/* Nonsymmetric 2D convection-diffusion-reaction finite difference operator on nx*ny grid */
CsrCplx build_convection_diffusion_csr(int32_t nx, int32_t ny, double peclet) {
    int32_t n = nx * ny;
    CsrCplx A = alloc_csr(n, n * 5);
    double h = 1.0 / (double)(nx + 1);
    double diff = 1.0 / (h * h);
    double conv_x = peclet / (2.0 * h);
    double conv_y = (0.75 * peclet) / (2.0 * h);
    /* Scale by h^2 for clean O(1) conditioning */
    double s = h * h;

    int32_t pos = 0;
    A.row_ptr[0] = 0;
    for (int32_t iy = 0; iy < ny; iy++) {
        for (int32_t ix = 0; ix < nx; ix++) {
            int32_t row = iy * nx + ix;
            double react = 0.05 + 0.02 * sin((double)(ix + 1) * 0.21) * cos((double)(iy + 1) * 0.17);
            if (iy > 0) {
                A.col_idx[pos] = row - nx;
                A.vals[pos++] = {(-diff - conv_y) * s, 0.0};
            }
            if (ix > 0) {
                A.col_idx[pos] = row - 1;
                A.vals[pos++] = {(-diff - conv_x) * s, 0.0};
            }
            Cplx diag = {(4.0 * diff) * s + react, 0.0};
            A.col_idx[pos] = row;
            A.vals[pos++] = diag;
            A.diag_inv[row] = cplx_div({1.0, 0.0}, diag);
            if (ix + 1 < nx) {
                A.col_idx[pos] = row + 1;
                A.vals[pos++] = {(-diff + conv_x) * s, 0.0};
            }
            if (iy + 1 < ny) {
                A.col_idx[pos] = row + nx;
                A.vals[pos++] = {(-diff + conv_y) * s, 0.0};
            }
            A.row_ptr[row + 1] = pos;
        }
    }
    A.nnz = pos;
    return A;
}

/* Complex nonsymmetric damped Helmholtz / Sommerfeld radiation CSR operator */
CsrCplx build_complex_helmholtz_csr(int32_t nx, int32_t ny, double wave_k, double damping) {
    int32_t n = nx * ny;
    CsrCplx A = alloc_csr(n, n * 5);
    double h = 1.0 / (double)(nx + 1);
    double inv_h2 = 1.0 / (h * h);
    double s = h * h;

    int32_t pos = 0;
    A.row_ptr[0] = 0;
    for (int32_t iy = 0; iy < ny; iy++) {
        for (int32_t ix = 0; ix < nx; ix++) {
            int32_t row = iy * nx + ix;
            double pml = (ix == 0 || ix == nx - 1 || iy == 0 || iy == ny - 1) ? 0.45 : 0.08;
            if (iy > 0) {
                A.col_idx[pos] = row - nx;
                A.vals[pos++] = {-inv_h2 * s, 0.02 * (double)((iy % 3) - 1)};
            }
            if (ix > 0) {
                A.col_idx[pos] = row - 1;
                A.vals[pos++] = {-inv_h2 * s, -0.015};
            }
            Cplx diag = {(4.0 * inv_h2 - wave_k * wave_k) * s, damping + pml};
            A.col_idx[pos] = row;
            A.vals[pos++] = diag;
            A.diag_inv[row] = cplx_div({1.0, 0.0}, diag);
            if (ix + 1 < nx) {
                A.col_idx[pos] = row + 1;
                A.vals[pos++] = {-inv_h2 * s, 0.015};
            }
            if (iy + 1 < ny) {
                A.col_idx[pos] = row + nx;
                A.vals[pos++] = {-inv_h2 * s, -0.02 * (double)((ix % 3) - 1)};
            }
            A.row_ptr[row + 1] = pos;
        }
    }
    A.nnz = pos;
    return A;
}

/* Matrix with skew-symmetric off-diagonal couplings to induce near-breakdowns in Bi-Lanczos */
CsrCplx build_lookahead_stress_csr(int32_t n) {
    CsrCplx A = alloc_csr(n, n * 5);
    int32_t pos = 0;
    A.row_ptr[0] = 0;
    for (int32_t i = 0; i < n; i++) {
        if (i >= 4) {
            A.col_idx[pos] = i - 4;
            A.vals[pos++] = {-0.38, 0.09};
        }
        if (i >= 1) {
            A.col_idx[pos] = i - 1;
            A.vals[pos++] = {-0.85, -0.22};
        }
        Cplx diag = {2.4 + 0.15 * sin((double)i * 0.13), 0.35 * cos((double)i * 0.07)};
        A.col_idx[pos] = i;
        A.vals[pos++] = diag;
        A.diag_inv[i] = cplx_div({1.0, 0.0}, diag);
        if (i + 1 < n) {
            A.col_idx[pos] = i + 1;
            A.vals[pos++] = {0.85, 0.22};
        }
        if (i + 4 < n) {
            A.col_idx[pos] = i + 4;
            A.vals[pos++] = {0.38, -0.09};
        }
        A.row_ptr[i + 1] = pos;
    }
    A.nnz = pos;
    return A;
}

/* Build transpose CSR A^T (unconjugated transpose for bi-orthogonal Lanczos) */
CsrCplx build_transpose_csr(const CsrCplx &A) {
    int32_t n = A.n;
    CsrCplx AT = alloc_csr(n, A.nnz);
    AT.nnz = A.nnz;
    int32_t *counts = (int32_t *)glorp_calloc((size_t)(n + 1), sizeof(int32_t));
    for (int32_t k = 0; k < A.nnz; k++) {
        counts[A.col_idx[k] + 1]++;
    }
    for (int32_t i = 0; i < n; i++) counts[i + 1] += counts[i];
    memcpy(AT.row_ptr, counts, (size_t)(n + 1) * sizeof(int32_t));

    for (int32_t r = 0; r < n; r++) {
        for (int32_t k = A.row_ptr[r]; k < A.row_ptr[r + 1]; k++) {
            int32_t c = A.col_idx[k];
            int32_t dst = counts[c]++;
            AT.col_idx[dst] = r;
            AT.vals[dst] = A.vals[k];
        }
    }
    memcpy(AT.diag_inv, A.diag_inv, (size_t)n * sizeof(Cplx));
    glorp_free(counts);
    return AT;
}

/* Complex SpMV using relaxed-SIMD f64x2 lanes:
   Each Cplx (re, im) fits in a single v128_t!
   (a.re, a.im) * (x.re, x.im) = a.re*(x.re, x.im) + a.im*(-x.im, x.re) */
void spmv_cplx(const CsrCplx &A, const Cplx *x, Cplx *y) {
    int32_t n = A.n;
    for (int32_t i = 0; i < n; i++) {
        v128_t acc = wasm_f64x2_splat(0.0);
        int32_t start = A.row_ptr[i];
        int32_t end = A.row_ptr[i + 1];
        for (int32_t k = start; k < end; k++) {
            Cplx a = A.vals[k];
            Cplx xk = x[A.col_idx[k]];
            v128_t vx = wasm_f64x2_make(xk.re, xk.im);
            v128_t vx_swap = wasm_f64x2_make(-xk.im, xk.re);
            acc = wasm_f64x2_relaxed_madd(wasm_f64x2_splat(a.re), vx, acc);
            acc = wasm_f64x2_relaxed_madd(wasm_f64x2_splat(a.im), vx_swap, acc);
        }
        wasm_v128_store(&y[i], acc);
    }
}

void apply_jacobi_precond(const CsrCplx &A, const Cplx *r, Cplx *z) {
    int32_t n = A.n;
    for (int32_t i = 0; i < n; i++) {
        Cplx d = A.diag_inv[i];
        Cplx ri = r[i];
        v128_t vr = wasm_f64x2_make(ri.re, ri.im);
        v128_t vr_swap = wasm_f64x2_make(-ri.im, ri.re);
        v128_t prod = wasm_f64x2_mul(wasm_f64x2_splat(d.re), vr);
        prod = wasm_f64x2_relaxed_madd(wasm_f64x2_splat(d.im), vr_swap, prod);
        wasm_v128_store(&z[i], prod);
    }
}

void spmv_precond(const CsrCplx &A, const Cplx *x, Cplx *y) {
    Cplx *tmp = (Cplx *)glorp_malloc((size_t)A.n * sizeof(Cplx));
    spmv_cplx(A, x, tmp);
    apply_jacobi_precond(A, tmp, y);
    glorp_free(tmp);
}

Cplx vec_dot_uconj(int32_t n, const Cplx *x, const Cplx *y) {
    v128_t acc = wasm_f64x2_splat(0.0);
    for (int32_t i = 0; i < n; i++) {
        v128_t vy = wasm_v128_load(&y[i]);
        v128_t vy_swap = wasm_f64x2_make(-y[i].im, y[i].re);
        acc = wasm_f64x2_relaxed_madd(wasm_f64x2_splat(x[i].re), vy, acc);
        acc = wasm_f64x2_relaxed_madd(wasm_f64x2_splat(x[i].im), vy_swap, acc);
    }
    return {wasm_f64x2_extract_lane(acc, 0), wasm_f64x2_extract_lane(acc, 1)};
}

Cplx vec_dot_herm(int32_t n, const Cplx *x, const Cplx *y) {
    v128_t acc = wasm_f64x2_splat(0.0);
    for (int32_t i = 0; i < n; i++) {
        v128_t vy = wasm_v128_load(&y[i]);
        v128_t vy_swap = wasm_f64x2_make(y[i].im, -y[i].re);
        acc = wasm_f64x2_relaxed_madd(wasm_f64x2_splat(x[i].re), vy, acc);
        acc = wasm_f64x2_relaxed_madd(wasm_f64x2_splat(x[i].im), vy_swap, acc);
    }
    return {wasm_f64x2_extract_lane(acc, 0), wasm_f64x2_extract_lane(acc, 1)};
}

double vec_norm2(int32_t n, const Cplx *x) {
    v128_t acc = wasm_f64x2_splat(0.0);
    for (int32_t i = 0; i < n; i++) {
        v128_t vx = wasm_v128_load(&x[i]);
        acc = wasm_f64x2_relaxed_madd(vx, vx, acc);
    }
    return sqrt(wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1));
}

void vec_axpy(int32_t n, Cplx alpha, const Cplx *x, Cplx *y) {
    v128_t va_re = wasm_f64x2_splat(alpha.re);
    v128_t va_im = wasm_f64x2_splat(alpha.im);
    for (int32_t i = 0; i < n; i++) {
        v128_t vy = wasm_v128_load(&y[i]);
        v128_t vx = wasm_v128_load(&x[i]);
        v128_t vx_swap = wasm_f64x2_make(-x[i].im, x[i].re);
        vy = wasm_f64x2_relaxed_madd(va_re, vx, vy);
        vy = wasm_f64x2_relaxed_madd(va_im, vx_swap, vy);
        wasm_v128_store(&y[i], vy);
    }
}

void vec_copy(int32_t n, const Cplx *src, Cplx *dst) {
    memcpy(dst, src, (size_t)n * sizeof(Cplx));
}

void vec_scale(int32_t n, Cplx alpha, Cplx *x) {
    v128_t va_re = wasm_f64x2_splat(alpha.re);
    v128_t va_im = wasm_f64x2_splat(alpha.im);
    for (int32_t i = 0; i < n; i++) {
        v128_t vx = wasm_v128_load(&x[i]);
        v128_t vx_swap = wasm_f64x2_make(-x[i].im, x[i].re);
        v128_t prod = wasm_f64x2_mul(va_re, vx);
        prod = wasm_f64x2_relaxed_madd(va_im, vx_swap, prod);
        wasm_v128_store(&x[i], prod);
    }
}
