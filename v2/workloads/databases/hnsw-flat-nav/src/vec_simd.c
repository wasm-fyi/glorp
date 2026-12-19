#include <wasm_simd128.h>
#include <stdint.h>

float hnsw_l2_sq_simd(const float* a, const float* b, uint32_t dim) {
    v128_t acc0 = wasm_f32x4_const_splat(0.0f);
    v128_t acc1 = wasm_f32x4_const_splat(0.0f);
    uint32_t i = 0;
    for (; i + 8 <= dim; i += 8) {
        v128_t d0 = wasm_f32x4_sub(wasm_v128_load(a + i), wasm_v128_load(b + i));
        v128_t d1 = wasm_f32x4_sub(wasm_v128_load(a + i + 4), wasm_v128_load(b + i + 4));
        acc0 = wasm_f32x4_add(acc0, wasm_f32x4_mul(d0, d0));
        acc1 = wasm_f32x4_add(acc1, wasm_f32x4_mul(d1, d1));
    }
    for (; i + 4 <= dim; i += 4) {
        v128_t d = wasm_f32x4_sub(wasm_v128_load(a + i), wasm_v128_load(b + i));
        acc0 = wasm_f32x4_add(acc0, wasm_f32x4_mul(d, d));
    }
    v128_t sum = wasm_f32x4_add(acc0, acc1);
    float total = wasm_f32x4_extract_lane(sum, 0) +
                  wasm_f32x4_extract_lane(sum, 1) +
                  wasm_f32x4_extract_lane(sum, 2) +
                  wasm_f32x4_extract_lane(sum, 3);
    for (; i < dim; i++) {
        float d = a[i] - b[i];
        total += d * d;
    }
    return total;
}

void hnsw_l2_batch4_simd(
    const float* q,
    const float* v0,
    const float* v1,
    const float* v2,
    const float* v3,
    uint32_t dim,
    float* out4
) {
    v128_t s0 = wasm_f32x4_const_splat(0.0f);
    v128_t s1 = wasm_f32x4_const_splat(0.0f);
    v128_t s2 = wasm_f32x4_const_splat(0.0f);
    v128_t s3 = wasm_f32x4_const_splat(0.0f);
    uint32_t i = 0;
    for (; i + 4 <= dim; i += 4) {
        v128_t qv = wasm_v128_load(q + i);
        v128_t d0 = wasm_f32x4_sub(qv, wasm_v128_load(v0 + i));
        v128_t d1 = wasm_f32x4_sub(qv, wasm_v128_load(v1 + i));
        v128_t d2 = wasm_f32x4_sub(qv, wasm_v128_load(v2 + i));
        v128_t d3 = wasm_f32x4_sub(qv, wasm_v128_load(v3 + i));
        s0 = wasm_f32x4_add(s0, wasm_f32x4_mul(d0, d0));
        s1 = wasm_f32x4_add(s1, wasm_f32x4_mul(d1, d1));
        s2 = wasm_f32x4_add(s2, wasm_f32x4_mul(d2, d2));
        s3 = wasm_f32x4_add(s3, wasm_f32x4_mul(d3, d3));
    }
    v128_t t01 = wasm_f32x4_add(
        wasm_i32x4_shuffle(s0, s1, 0, 1, 4, 5),
        wasm_i32x4_shuffle(s0, s1, 2, 3, 6, 7)
    );
    v128_t t23 = wasm_f32x4_add(
        wasm_i32x4_shuffle(s2, s3, 0, 1, 4, 5),
        wasm_i32x4_shuffle(s2, s3, 2, 3, 6, 7)
    );
    out4[0] = wasm_f32x4_extract_lane(t01, 0) + wasm_f32x4_extract_lane(t01, 1);
    out4[1] = wasm_f32x4_extract_lane(t01, 2) + wasm_f32x4_extract_lane(t01, 3);
    out4[2] = wasm_f32x4_extract_lane(t23, 0) + wasm_f32x4_extract_lane(t23, 1);
    out4[3] = wasm_f32x4_extract_lane(t23, 2) + wasm_f32x4_extract_lane(t23, 3);
    for (; i < dim; i++) {
        float qx = q[i];
        float a0 = qx - v0[i]; out4[0] += a0 * a0;
        float a1 = qx - v1[i]; out4[1] += a1 * a1;
        float a2 = qx - v2[i]; out4[2] += a2 * a2;
        float a3 = qx - v3[i]; out4[3] += a3 * a3;
    }
}

void hnsw_normalize_simd(float* v, uint32_t dim) {
    v128_t acc = wasm_f32x4_const_splat(0.0f);
    uint32_t i = 0;
    for (; i + 4 <= dim; i += 4) {
        v128_t x = wasm_v128_load(v + i);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(x, x));
    }
    float norm2 = wasm_f32x4_extract_lane(acc, 0) +
                  wasm_f32x4_extract_lane(acc, 1) +
                  wasm_f32x4_extract_lane(acc, 2) +
                  wasm_f32x4_extract_lane(acc, 3);
    for (; i < dim; i++) {
        norm2 += v[i] * v[i];
    }
    if (norm2 <= 1e-12f) return;
    // Newton-Raphson rsqrt for zero-libc determinism
    float xhalf = 0.5f * norm2;
    union { float f; uint32_t u; } conv = { .f = norm2 };
    conv.u = 0x5f3759dfU - (conv.u >> 1);
    float inv = conv.f;
    inv = inv * (1.5f - xhalf * inv * inv);
    inv = inv * (1.5f - xhalf * inv * inv);
    inv = inv * (1.5f - xhalf * inv * inv);
    v128_t vinv = wasm_f32x4_splat(inv);
    for (i = 0; i + 4 <= dim; i += 4) {
        v128_t x = wasm_v128_load(v + i);
        wasm_v128_store(v + i, wasm_f32x4_mul(x, vinv));
    }
    for (; i < dim; i++) {
        v[i] *= inv;
    }
}
