#include <wasm_simd128.h>
#include <stdint.h>

double svt_simd_dot_f64(const double *a, const double *b, int32_t n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vb));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < n) {
        sum += a[i] * b[i];
    }
    return sum;
}

double svt_simd_norm2_sq_f64(const double *a, int32_t n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t va = wasm_v128_load(a + i);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, va));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < n) {
        sum += a[i] * a[i];
    }
    return sum;
}

void svt_simd_axpy_f64(double *y, const double *x, double alpha, int32_t n) {
    v128_t va = wasm_f64x2_splat(alpha);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vx = wasm_v128_load(x + i);
        v128_t vy = wasm_v128_load(y + i);
        wasm_v128_store(y + i, wasm_f64x2_add(vy, wasm_f64x2_mul(va, vx)));
    }
    if (i < n) {
        y[i] += alpha * x[i];
    }
}

void svt_simd_scale_f64(double *x, double alpha, int32_t n) {
    v128_t va = wasm_f64x2_splat(alpha);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vx = wasm_v128_load(x + i);
        wasm_v128_store(x + i, wasm_f64x2_mul(vx, va));
    }
    if (i < n) {
        x[i] *= alpha;
    }
}

void svt_simd_givens_f64(double *p, double *q, double c, double s, int32_t n) {
    v128_t vc = wasm_f64x2_splat(c);
    v128_t vs = wasm_f64x2_splat(s);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vp = wasm_v128_load(p + i);
        v128_t vq = wasm_v128_load(q + i);
        v128_t np = wasm_f64x2_add(wasm_f64x2_mul(vc, vp), wasm_f64x2_mul(vs, vq));
        v128_t nq = wasm_f64x2_sub(wasm_f64x2_mul(vc, vq), wasm_f64x2_mul(vs, vp));
        wasm_v128_store(p + i, np);
        wasm_v128_store(q + i, nq);
    }
    if (i < n) {
        double pi = p[i];
        double qi = q[i];
        p[i] = c * pi + s * qi;
        q[i] = -s * pi + c * qi;
    }
}

void svt_simd_csr_matvec_f64(
    const int32_t *row_ptr,
    const int32_t *col_idx,
    const double *vals,
    const double *x,
    double *y,
    int32_t m
) {
    for (int32_t r = 0; r < m; r++) {
        int32_t start = row_ptr[r];
        int32_t end = row_ptr[r + 1];
        v128_t acc = wasm_f64x2_splat(0.0);
        int32_t k = start;
        for (; k + 1 < end; k += 2) {
            v128_t vv = wasm_v128_load(vals + k);
            v128_t vx = wasm_f64x2_make(x[col_idx[k]], x[col_idx[k + 1]]);
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(vv, vx));
        }
        double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        if (k < end) {
            sum += vals[k] * x[col_idx[k]];
        }
        y[r] = sum;
    }
}

void svt_simd_csr_matvec_t_f64(
    const int32_t *row_ptr,
    const int32_t *col_idx,
    const double *vals,
    const double *x,
    double *y,
    int32_t m,
    int32_t n
) {
    for (int32_t j = 0; j < n; j++) {
        y[j] = 0.0;
    }
    for (int32_t r = 0; r < m; r++) {
        double xr = x[r];
        if (xr == 0.0) continue;
        int32_t start = row_ptr[r];
        int32_t end = row_ptr[r + 1];
        v128_t vxr = wasm_f64x2_splat(xr);
        int32_t k = start;
        for (; k + 1 < end; k += 2) {
            v128_t vv = wasm_v128_load(vals + k);
            v128_t prod = wasm_f64x2_mul(vv, vxr);
            y[col_idx[k]] += wasm_f64x2_extract_lane(prod, 0);
            y[col_idx[k + 1]] += wasm_f64x2_extract_lane(prod, 1);
        }
        if (k < end) {
            y[col_idx[k]] += vals[k] * xr;
        }
    }
}
