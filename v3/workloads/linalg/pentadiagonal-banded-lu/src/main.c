#include "penta.h"
#include "glorp_shim.h"
#include "math.h"
#include "string.h"
#include "xxhash.h"
#include <wasm_simd128.h>

static PentaStrip alloc_strip(int32_t n) {
    PentaStrip s;
    s.n = n;
    size_t bytes = (size_t)n * sizeof(double);
    s.e = (double *)glorp_malloc(bytes);
    s.c = (double *)glorp_malloc(bytes);
    s.d = (double *)glorp_malloc(bytes);
    s.a = (double *)glorp_malloc(bytes);
    s.b = (double *)glorp_malloc(bytes);
    return s;
}

/* Assemble fourth-order Euler-Bernoulli / biharmonic 5-point stencil:
   (1/h^4) * (u_{i-2} - 4 u_{i-1} + 6 u_i - 4 u_{i+1} + u_{i+2}) + k_i * u_i = f_i
   with clamped boundary conditions at i=0,1 and i=n-2,n-1.
   If inject_singular != 0, inject a near-zero pivot at row n/2 to exercise exception-guarded regularization. */
static void build_beam_operator(PentaStrip *s, double k_base, int32_t inject_singular) {
    int32_t n = s->n;
    double h = 1.0 / (double)(n + 1);
    double inv_h4 = 1.0 / (h * h * h * h);
    /* Normalize by inv_h4 so coefficients remain well-scaled O(1) while preserving stiffness ratio */
    double scale = 1.0;
    double k_scaled = k_base / inv_h4;

    for (int32_t i = 0; i < n; i++) {
        double elastic = k_scaled * (1.0 + 0.35 * sin((double)(i + 1) * 0.09));
        s->e[i] = (i >= 2) ? 1.0 * scale : 0.0;
        s->c[i] = (i >= 1) ? -4.0 * scale : 0.0;
        s->d[i] = (6.0 + elastic) * scale;
        s->a[i] = (i + 1 < n) ? -4.0 * scale : 0.0;
        s->b[i] = (i + 2 < n) ? 1.0 * scale : 0.0;
    }
    /* Clamped boundary stiffening at endpoints (ghost-node reflection u_{-1}=u_1) */
    s->d[0] += 1.0 * scale;
    s->d[n - 1] += 1.0 * scale;

    if (inject_singular && n > 8) {
        int32_t mid = n / 2;
        s->e[mid] = 0.0;
        s->c[mid] = 0.0;
        s->d[mid] = 1e-16;
        s->a[mid] = 0.0;
        s->b[mid] = 0.0;
    }
}

/* Save original 5-band strip into Wasm 3.0 auxiliary memory $aux_mem for residual verification */
static void backup_strip_to_aux(const PentaStrip *s) {
    uint32_t nbytes = (uint32_t)((size_t)s->n * sizeof(double));
    uint32_t off = 0;
    penta_aux_store_strip(s->e, off, nbytes); off += nbytes;
    penta_aux_store_strip(s->c, off, nbytes); off += nbytes;
    penta_aux_store_strip(s->d, off, nbytes); off += nbytes;
    penta_aux_store_strip(s->a, off, nbytes); off += nbytes;
    penta_aux_store_strip(s->b, off, nbytes);
}

static void restore_strip_from_aux(PentaStrip *s) {
    uint32_t nbytes = (uint32_t)((size_t)s->n * sizeof(double));
    uint32_t off = 0;
    penta_aux_load_strip(off, s->e, nbytes); off += nbytes;
    penta_aux_load_strip(off, s->c, nbytes); off += nbytes;
    penta_aux_load_strip(off, s->d, nbytes); off += nbytes;
    penta_aux_load_strip(off, s->a, nbytes); off += nbytes;
    penta_aux_load_strip(off, s->b, nbytes);
}

/* In-place banded pentadiagonal Gaussian elimination (LU without row pivoting,
   with Wasm 3.0 exception check & Tikhonov pivot stabilization on singular rows).
   Factorizes A into L (stored in e,c) and U (stored in d,a,b), and simultaneously
   eliminates nrhs=2 right-hand-side columns in a single f64x2 relaxed-SIMD vector! */
static int32_t pentadiag_factor_and_solve_2rhs(PentaStrip *s, double *rhs0, double *rhs1, int32_t stage) {
    int32_t n = s->n;
    double *e = s->e, *c = s->c, *d = s->d, *a = s->a, *b = s->b;
    int32_t regularized = 0;

    for (int32_t i = 0; i < n; i++) {
        if (penta_check_pivot_exn(d[i], i, stage) != 0) {
            d[i] = (d[i] >= 0.0 ? 1.0 : -1.0) * 1e-3 + 1e-3;
            regularized++;
        }
        double inv_d = 1.0 / d[i];

        if (i + 1 < n) {
            double l1 = c[i + 1] * inv_d;
            c[i + 1] = l1;
            d[i + 1] -= l1 * a[i];
            a[i + 1] -= l1 * b[i];

            v128_t v_l1 = wasm_f64x2_splat(l1);
            v128_t v_ri = wasm_f64x2_make(rhs0[i], rhs1[i]);
            v128_t v_r1 = wasm_f64x2_make(rhs0[i + 1], rhs1[i + 1]);
            v128_t v_upd = wasm_f64x2_relaxed_nmadd(v_l1, v_ri, v_r1);
            rhs0[i + 1] = wasm_f64x2_extract_lane(v_upd, 0);
            rhs1[i + 1] = wasm_f64x2_extract_lane(v_upd, 1);
        }

        if (i + 2 < n) {
            double l2 = e[i + 2] * inv_d;
            e[i + 2] = l2;
            c[i + 2] -= l2 * a[i];
            d[i + 2] -= l2 * b[i];

            v128_t v_l2 = wasm_f64x2_splat(l2);
            v128_t v_ri = wasm_f64x2_make(rhs0[i], rhs1[i]);
            v128_t v_r2 = wasm_f64x2_make(rhs0[i + 2], rhs1[i + 2]);
            v128_t v_upd = wasm_f64x2_relaxed_nmadd(v_l2, v_ri, v_r2);
            rhs0[i + 2] = wasm_f64x2_extract_lane(v_upd, 0);
            rhs1[i + 2] = wasm_f64x2_extract_lane(v_upd, 1);
        }
    }

    /* Back-substitution for both RHS columns simultaneously via relaxed-SIMD */
    for (int32_t i = n - 1; i >= 0; i--) {
        v128_t v_sum = wasm_f64x2_make(rhs0[i], rhs1[i]);
        if (i + 1 < n) {
            v128_t v_a = wasm_f64x2_splat(a[i]);
            v128_t v_x1 = wasm_f64x2_make(rhs0[i + 1], rhs1[i + 1]);
            v_sum = wasm_f64x2_relaxed_nmadd(v_a, v_x1, v_sum);
        }
        if (i + 2 < n) {
            v128_t v_b = wasm_f64x2_splat(b[i]);
            v128_t v_x2 = wasm_f64x2_make(rhs0[i + 2], rhs1[i + 2]);
            v_sum = wasm_f64x2_relaxed_nmadd(v_b, v_x2, v_sum);
        }
        v128_t v_invd = wasm_f64x2_splat(1.0 / d[i]);
        v128_t v_x = wasm_f64x2_mul(v_sum, v_invd);
        rhs0[i] = wasm_f64x2_extract_lane(v_x, 0);
        rhs1[i] = wasm_f64x2_extract_lane(v_x, 1);
    }
    return regularized;
}

/* Tail-recursive multi-stage beam solve (Wasm 3.0 return_call) */
__attribute__((noinline))
static uint64_t solve_beam_stages(int32_t stage, int32_t max_stages, uint64_t acc_hash) {
    if (stage >= max_stages) {
        return acc_hash;
    }

    int32_t n = (stage == 0) ? 128 : (stage == 1 ? 256 : 512);
    int32_t inject_sing = (stage == 1) ? 1 : 0;
    double k_base = (stage == 0) ? 45.0 : (stage == 1 ? 120.0 : 400.0);

    PentaStrip s = alloc_strip(n);
    build_beam_operator(&s, k_base, inject_sing);
    backup_strip_to_aux(&s);

    double *b0 = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *b1 = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *x0 = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *x1 = (double *)glorp_malloc((size_t)n * sizeof(double));

    for (int32_t i = 0; i < n; i++) {
        double t = (double)(i + 1) / (double)(n + 1);
        b0[i] = sin(3.14159265358979323846 * t) + 0.25 * cos(6.283185307179586 * t);
        b1[i] = t * (1.0 - t) * (1.0 + 0.5 * sin(9.42477796076938 * t));
        x0[i] = b0[i];
        x1[i] = b1[i];
    }

    int32_t reg_count = pentadiag_factor_and_solve_2rhs(&s, x0, x1, stage);

    /* Restore original unfactored strip from auxiliary memory to compute exact residual ||Ax - b||_2 */
    restore_strip_from_aux(&s);
    v128_t v_res_sq = wasm_f64x2_splat(0.0);
    for (int32_t i = 0; i < n; i++) {
        v128_t ax = wasm_f64x2_mul(wasm_f64x2_splat(s.d[i]), wasm_f64x2_make(x0[i], x1[i]));
        if (i >= 2) ax = wasm_f64x2_relaxed_madd(wasm_f64x2_splat(s.e[i]), wasm_f64x2_make(x0[i - 2], x1[i - 2]), ax);
        if (i >= 1) ax = wasm_f64x2_relaxed_madd(wasm_f64x2_splat(s.c[i]), wasm_f64x2_make(x0[i - 1], x1[i - 1]), ax);
        if (i + 1 < n) ax = wasm_f64x2_relaxed_madd(wasm_f64x2_splat(s.a[i]), wasm_f64x2_make(x0[i + 1], x1[i + 1]), ax);
        if (i + 2 < n) ax = wasm_f64x2_relaxed_madd(wasm_f64x2_splat(s.b[i]), wasm_f64x2_make(x0[i + 2], x1[i + 2]), ax);
        v128_t diff = wasm_f64x2_sub(ax, wasm_f64x2_make(b0[i], b1[i]));
        v_res_sq = wasm_f64x2_relaxed_madd(diff, diff, v_res_sq);
    }

    double res0 = sqrt(wasm_f64x2_extract_lane(v_res_sq, 0));
    double res1 = sqrt(wasm_f64x2_extract_lane(v_res_sq, 1));

    /* Quantize solution vectors and residuals cleanly for bit-exact digesting */
    size_t digest_words = (size_t)n * 2u + 2u;
    uint64_t *qbuf = (uint64_t *)glorp_malloc(digest_words * sizeof(uint64_t));
    for (int32_t i = 0; i < n; i++) {
        int64_t v0 = (int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(x0[i] * 1e6);
        int64_t v1 = (int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(x1[i] * 1e6);
        qbuf[(size_t)i * 2u] = (uint64_t)v0;
        qbuf[(size_t)i * 2u + 1u] = (uint64_t)v1;
    }
    qbuf[(size_t)n * 2u] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(res0 * 1e9);
    qbuf[(size_t)n * 2u + 1u] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(res1 * 1e9);
    uint64_t next_hash = XXH64(qbuf, digest_words * sizeof(uint64_t), acc_hash ^ (uint64_t)(uint32_t)reg_count);

    __attribute__((musttail))
    return solve_beam_stages(stage + 1, max_stages, next_hash);
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    penta_aux_reset();
    uint64_t h = solve_beam_stages(0, 3, 0x9e3779b97f4a7c15ULL);
    h ^= (uint64_t)penta_aux_fault_digest();
    return h;
}
