#include <wasm_simd128.h>

double simd_dot_f64(const double *a, const double *b, int n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vb));
    }
    double tmp[2];
    wasm_v128_store(tmp, acc);
    double sum = tmp[0] + tmp[1];
    if (i < n) sum += a[i] * b[i];
    return sum;
}

void simd_matvec_f64(const double *M, const double *v, double *out, int n) {
    for (int r = 0; r < n; r++) {
        out[r] = simd_dot_f64(M + r * n, v, n);
    }
}

void simd_outer_accum_f64(double *C, const double *y, double weight, int n) {
    for (int r = 0; r < n; r++) {
        double yr_w = y[r] * weight;
        v128_t vyw = wasm_f64x2_splat(yr_w);
        double *row = C + r * n;
        int c = 0;
        for (; c + 1 < n; c += 2) {
            v128_t vc = wasm_v128_load(row + c);
            v128_t vy = wasm_v128_load(y + c);
            vc = wasm_f64x2_add(vc, wasm_f64x2_mul(vyw, vy));
            wasm_v128_store(row + c, vc);
        }
        if (c < n) row[c] += yr_w * y[c];
    }
}

void simd_scale_mat_f64(double *C, double factor, int n2) {
    v128_t vf = wasm_f64x2_splat(factor);
    int i = 0;
    for (; i + 1 < n2; i += 2) {
        v128_t vc = wasm_v128_load(C + i);
        wasm_v128_store(C + i, wasm_f64x2_mul(vc, vf));
    }
    if (i < n2) C[i] *= factor;
}
