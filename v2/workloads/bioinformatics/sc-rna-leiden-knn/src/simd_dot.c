#include <math.h>
#include <wasm_simd128.h>

float simd_cosine_dot(const float *a, const float *b, int dim) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int i = 0;
    for (; i + 3 < dim; i += 4) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(va, vb));
    }
    float tmp[4];
    wasm_v128_store(tmp, acc);
    float sum = (tmp[0] + tmp[1]) + (tmp[2] + tmp[3]);
    for (; i < dim; i++) {
        sum += a[i] * b[i];
    }
    return sum;
}

void simd_l2_normalize(float *v, int dim) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int i = 0;
    for (; i + 3 < dim; i += 4) {
        v128_t va = wasm_v128_load(v + i);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(va, va));
    }
    float tmp[4];
    wasm_v128_store(tmp, acc);
    float norm2 = (tmp[0] + tmp[1]) + (tmp[2] + tmp[3]);
    for (; i < dim; i++) {
        norm2 += v[i] * v[i];
    }
    if (norm2 <= 1e-12f) return;
    float inv = 1.0f / sqrtf(norm2);
    v128_t vinv = wasm_f32x4_splat(inv);
    for (i = 0; i + 3 < dim; i += 4) {
        v128_t va = wasm_v128_load(v + i);
        wasm_v128_store(v + i, wasm_f32x4_mul(va, vinv));
    }
    for (; i < dim; i++) {
        v[i] *= inv;
    }
}
