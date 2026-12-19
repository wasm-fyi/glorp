#include "spec.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>

typedef struct {
    const LapGraph *g;
    double *x;
    double *r;
    double *z;
    double *p;
    double *Ap;
    double *inv_diag;
    double rz_old;
    double tol2;
    int32_t n;
    int32_t iter;
    int32_t max_iters;
} CGState;

static double simd_dot(int32_t n, const double *a, const double *b) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vb));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; ++i) sum += a[i] * b[i];
    return sum;
}

static void simd_axpy_update(int32_t n, double alpha, const double *p, const double *Ap, double *x, double *r) {
    v128_t valpha = wasm_f64x2_splat(alpha);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vx = wasm_v128_load(&x[i]);
        v128_t vp = wasm_v128_load(&p[i]);
        v128_t vr = wasm_v128_load(&r[i]);
        v128_t vAp = wasm_v128_load(&Ap[i]);
        wasm_v128_store(&x[i], wasm_f64x2_add(vx, wasm_f64x2_mul(valpha, vp)));
        wasm_v128_store(&r[i], wasm_f64x2_sub(vr, wasm_f64x2_mul(valpha, vAp)));
    }
    for (; i < n; ++i) {
        x[i] += alpha * p[i];
        r[i] -= alpha * Ap[i];
    }
}

__attribute__((noinline))
static int32_t cg_step_tail(CGState *st) {
    if (st->iter >= st->max_iters) return st->iter;

    lap_matvec(st->g, st->p, st->Ap);
    double pAp = simd_dot(st->n, st->p, st->Ap);
    if (pAp <= 1e-18) return st->iter;

    double alpha = st->rz_old / pAp;
    simd_axpy_update(st->n, alpha, st->p, st->Ap, st->x, st->r);

    double r2 = simd_dot(st->n, st->r, st->r);
    if (r2 <= st->tol2) return st->iter + 1;

    for (int32_t i = 0; i < st->n; ++i) {
        st->z[i] = st->inv_diag[i] * st->r[i];
    }
    project_zero_mean(st->n, st->z);

    double rz_new = simd_dot(st->n, st->r, st->z);
    if (rz_new <= 1e-24) return st->iter + 1;

    double beta = rz_new / st->rz_old;
    v128_t vbeta = wasm_f64x2_splat(beta);
    int32_t i = 0;
    for (; i + 1 < st->n; i += 2) {
        v128_t vz = wasm_v128_load(&st->z[i]);
        v128_t vp = wasm_v128_load(&st->p[i]);
        wasm_v128_store(&st->p[i], wasm_f64x2_add(vz, wasm_f64x2_mul(vbeta, vp)));
    }
    for (; i < st->n; ++i) {
        st->p[i] = st->z[i] + beta * st->p[i];
    }

    st->rz_old = rz_new;
    st->iter++;
    __attribute__((musttail)) return cg_step_tail(st);
}

int32_t cg_solve_laplacian(const LapGraph *g, const double *b, double *x, double tol, int32_t max_iters) {
    const int32_t n = g->n;
    double *r = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *z = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *p = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *Ap = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *inv_diag = (double *)glorp_malloc((size_t)n * sizeof(double));

    for (int32_t i = 0; i < n; ++i) {
        x[i] = 0.0;
        r[i] = b[i];
        inv_diag[i] = (g->diag[i] > 1e-12) ? (1.0 / g->diag[i]) : 1.0;
        z[i] = inv_diag[i] * r[i];
    }
    project_zero_mean(n, z);
    for (int32_t i = 0; i < n; ++i) p[i] = z[i];

    double b2 = simd_dot(n, b, b);
    int32_t iters = 0;
    if (b2 > 1e-20) {
        CGState st = {
            g, x, r, z, p, Ap, inv_diag,
            simd_dot(n, r, z),
            tol * tol * b2,
            n, 0, max_iters
        };
        if (st.rz_old > 1e-24) {
            iters = cg_step_tail(&st);
        }
    }
    project_zero_mean(n, x);

    glorp_free(r);
    glorp_free(z);
    glorp_free(p);
    glorp_free(Ap);
    glorp_free(inv_diag);
    return iters;
}
