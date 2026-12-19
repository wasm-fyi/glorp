#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

void *memcpy(void *dst, const void *src, size_t n) {
    __builtin_memcpy(dst, src, n);
    return dst;
}

void *memmove(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

void *memset(void *dst, int c, size_t n) {
    __builtin_memset(dst, c, n);
    return dst;
}

/* SIMD CG vector kernels (using Wasm SIMD128 + relaxed-simd laneselect for branch-free masking) */

double cg_dot_simd(const double *a, const double *b, size_t n) {
    v128_t acc0 = wasm_f64x2_splat(0.0);
    v128_t acc1 = wasm_f64x2_splat(0.0);
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t va0 = wasm_v128_load(a + i);
        v128_t vb0 = wasm_v128_load(b + i);
        v128_t va1 = wasm_v128_load(a + i + 2);
        v128_t vb1 = wasm_v128_load(b + i + 2);
        acc0 = wasm_f64x2_add(acc0, wasm_f64x2_mul(va0, vb0));
        acc1 = wasm_f64x2_add(acc1, wasm_f64x2_mul(va1, vb1));
    }
    v128_t acc = wasm_f64x2_add(acc0, acc1);
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; i++) {
        sum += a[i] * b[i];
    }
    return sum;
}

void cg_axpy_simd(double *y, double alpha, const double *x, size_t n) {
    v128_t va = wasm_f64x2_splat(alpha);
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vy0 = wasm_v128_load(y + i);
        v128_t vx0 = wasm_v128_load(x + i);
        v128_t vy1 = wasm_v128_load(y + i + 2);
        v128_t vx1 = wasm_v128_load(x + i + 2);
        wasm_v128_store(y + i,     wasm_f64x2_add(vy0, wasm_f64x2_mul(va, vx0)));
        wasm_v128_store(y + i + 2, wasm_f64x2_add(vy1, wasm_f64x2_mul(va, vx1)));
    }
    for (; i < n; i++) {
        y[i] += alpha * x[i];
    }
}

void cg_xpay_simd(double *p, const double *z, double beta, size_t n) {
    v128_t vb = wasm_f64x2_splat(beta);
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vp0 = wasm_v128_load(p + i);
        v128_t vz0 = wasm_v128_load(z + i);
        v128_t vp1 = wasm_v128_load(p + i + 2);
        v128_t vz1 = wasm_v128_load(z + i + 2);
        wasm_v128_store(p + i,     wasm_f64x2_add(vz0, wasm_f64x2_mul(vb, vp0)));
        wasm_v128_store(p + i + 2, wasm_f64x2_add(vz1, wasm_f64x2_mul(vb, vp1)));
    }
    for (; i < n; i++) {
        p[i] = z[i] + beta * p[i];
    }
}

double cg_precond_dot_simd(double *z, const double *inv_diag, const double *r, size_t n) {
    v128_t acc0 = wasm_f64x2_splat(0.0);
    v128_t acc1 = wasm_f64x2_splat(0.0);
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vd0 = wasm_v128_load(inv_diag + i);
        v128_t vr0 = wasm_v128_load(r + i);
        v128_t vz0 = wasm_f64x2_mul(vd0, vr0);
        wasm_v128_store(z + i, vz0);
        acc0 = wasm_f64x2_add(acc0, wasm_f64x2_mul(vr0, vz0));

        v128_t vd1 = wasm_v128_load(inv_diag + i + 2);
        v128_t vr1 = wasm_v128_load(r + i + 2);
        v128_t vz1 = wasm_f64x2_mul(vd1, vr1);
        wasm_v128_store(z + i + 2, vz1);
        acc1 = wasm_f64x2_add(acc1, wasm_f64x2_mul(vr1, vz1));
    }
    v128_t acc = wasm_f64x2_add(acc0, acc1);
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; i++) {
        double zi = inv_diag[i] * r[i];
        z[i] = zi;
        sum += r[i] * zi;
    }
    return sum;
}

/* Branch-free Dirichlet zeroing using Wasm 3.0 relaxed-simd laneselect on 64-bit lanes */
void cg_apply_mask_relaxed(double *v, const uint64_t *free_mask, size_t n) {
    v128_t zero = wasm_i64x2_splat(0);
    size_t i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t vv = wasm_v128_load(v + i);
        v128_t vm = wasm_v128_load(free_mask + i);
        v128_t sel = wasm_i64x2_relaxed_laneselect(vv, zero, vm);
        wasm_v128_store(v + i, sel);
    }
    for (; i < n; i++) {
        if (free_mask[i] == 0) v[i] = 0.0;
    }
}
