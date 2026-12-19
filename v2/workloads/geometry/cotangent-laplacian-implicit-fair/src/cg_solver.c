#include "cg_solver.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static double simd_dot_f64(const double *a, const double *b, int32_t n) {
    v128_t acc = wasm_f64x2_const(0.0, 0.0);
    int32_t i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vb));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; i++) sum += a[i] * b[i];
    return sum;
}

static void simd_axpy_f64(double alpha, const double *x, double *y, int32_t n) {
    v128_t va = wasm_f64x2_splat(alpha);
    int32_t i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t vx = wasm_v128_load(x + i);
        v128_t vy = wasm_v128_load(y + i);
        wasm_v128_store(y + i, wasm_f64x2_add(vy, wasm_f64x2_mul(va, vx)));
    }
    for (; i < n; i++) y[i] += alpha * x[i];
}

static void csr_spmv(const CotanCSR *csr, const double *x, double *y) {
    int32_t n = csr->n;
    for (int32_t r = 0; r < n; r++) {
        double sum = 0.0;
        int32_t start = csr->row_ptr[r];
        int32_t end = csr->row_ptr[r + 1];
        for (int32_t k = start; k < end; k++) {
            sum += csr->sys_val[k] * x[csr->col_idx[k]];
        }
        y[r] = sum;
    }
}

static int32_t solve_pcg_channel(
    const CotanCSR *csr,
    const TriMesh *m,
    double *x,
    double *b,
    double *r,
    double *z,
    double *p,
    double *Ap,
    int32_t max_iters,
    double tol,
    double *out_res
) {
    int32_t n = csr->n;
    // RHS b = M * x_old; for open boundary vertices keep b_i = M_i * x_i
    for (int32_t i = 0; i < n; i++) {
        b[i] = csr->mass_diag[i] * x[i];
    }
    csr_spmv(csr, x, Ap);
    for (int32_t i = 0; i < n; i++) {
        r[i] = m->is_boundary[i] ? 0.0 : (b[i] - Ap[i]);
        z[i] = csr->inv_diag[i] * r[i];
        p[i] = z[i];
    }

    double rz_old = simd_dot_f64(r, z, n);
    double r0_norm2 = simd_dot_f64(r, r, n);
    double tol2 = tol * tol * (r0_norm2 > 1.0 ? r0_norm2 : 1.0);
    if (r0_norm2 <= tol2) {
        *out_res = sqrt(r0_norm2);
        return 0;
    }

    int32_t iter = 0;
    for (; iter < max_iters; iter++) {
        csr_spmv(csr, p, Ap);
        for (int32_t i = 0; i < n; i++) {
            if (m->is_boundary[i]) Ap[i] = 0.0;
        }
        double pAp = simd_dot_f64(p, Ap, n);
        if (pAp <= 1e-24) break;

        double alpha = rz_old / pAp;
        simd_axpy_f64(alpha, p, x, n);
        simd_axpy_f64(-alpha, Ap, r, n);

        double rn2 = simd_dot_f64(r, r, n);
        if (rn2 <= tol2) {
            *out_res = sqrt(rn2);
            return iter + 1;
        }

        for (int32_t i = 0; i < n; i++) {
            z[i] = csr->inv_diag[i] * r[i];
        }
        double rz_new = simd_dot_f64(r, z, n);
        double beta = rz_new / rz_old;
        for (int32_t i = 0; i < n; i++) {
            p[i] = z[i] + beta * p[i];
        }
        rz_old = rz_new;
    }
    *out_res = sqrt(simd_dot_f64(r, r, n));
    return iter;
}

CGStats implicit_fair_step(const CotanCSR *csr, TriMesh *m, int32_t max_iters, double tol) {
    size_t bytes = (size_t)csr->n * sizeof(double);
    double *b  = (double *)glorp_malloc(bytes);
    double *r  = (double *)glorp_malloc(bytes);
    double *z  = (double *)glorp_malloc(bytes);
    double *p  = (double *)glorp_malloc(bytes);
    double *Ap = (double *)glorp_malloc(bytes);

    double rx = 0.0, ry = 0.0, rz = 0.0;
    int32_t it_x = solve_pcg_channel(csr, m, m->vx, b, r, z, p, Ap, max_iters, tol, &rx);
    int32_t it_y = solve_pcg_channel(csr, m, m->vy, b, r, z, p, Ap, max_iters, tol, &ry);
    int32_t it_z = solve_pcg_channel(csr, m, m->vz, b, r, z, p, Ap, max_iters, tol, &rz);

    CGStats st;
    st.total_cg_iters = it_x + it_y + it_z;
    st.final_residual = rx + ry + rz;
    return st;
}
