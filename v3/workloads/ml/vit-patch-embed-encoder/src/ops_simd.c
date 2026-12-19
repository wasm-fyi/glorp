#include "vit.h"

float vit_dot_relaxed(const float *a, const float *b, int32_t n) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f32x4_relaxed_madd(va, vb, acc);
    }
    float sum = wasm_f32x4_extract_lane(acc, 0)
              + wasm_f32x4_extract_lane(acc, 1)
              + wasm_f32x4_extract_lane(acc, 2)
              + wasm_f32x4_extract_lane(acc, 3);
    for (; i < n; i++) {
        sum += a[i] * b[i];
    }
    return sum;
}

void vit_matmul_nt_relaxed(const float *A, const float *B, const float *bias,
                           float *C, int32_t M, int32_t N, int32_t K) {
    for (int32_t m = 0; m < M; m++) {
        const float *a_row = A + m * K;
        float *c_row = C + m * N;
        for (int32_t n = 0; n < N; n++) {
            const float *b_row = B + n * K;
            float acc = bias ? bias[n] : 0.0f;
            acc += vit_dot_relaxed(a_row, b_row, K);
            c_row[n] = acc;
        }
    }
}

void vit_layernorm_rows(const float *x, const float *gamma, const float *beta,
                        float *out, int32_t rows, int32_t dim, float eps) {
    float inv_d = 1.0f / (float)dim;
    for (int32_t r = 0; r < rows; r++) {
        const float *xr = x + r * dim;
        float *yr = out + r * dim;

        v128_t v_sum = wasm_f32x4_splat(0.0f);
        int32_t i = 0;
        for (; i + 4 <= dim; i += 4) {
            v_sum = wasm_f32x4_add(v_sum, wasm_v128_load(xr + i));
        }
        float mean = (wasm_f32x4_extract_lane(v_sum, 0)
                    + wasm_f32x4_extract_lane(v_sum, 1)
                    + wasm_f32x4_extract_lane(v_sum, 2)
                    + wasm_f32x4_extract_lane(v_sum, 3));
        for (; i < dim; i++) {
            mean += xr[i];
        }
        mean *= inv_d;

        v128_t v_mean = wasm_f32x4_splat(mean);
        v128_t v_var = wasm_f32x4_splat(0.0f);
        for (i = 0; i + 4 <= dim; i += 4) {
            v128_t d = wasm_f32x4_sub(wasm_v128_load(xr + i), v_mean);
            v_var = wasm_f32x4_relaxed_madd(d, d, v_var);
        }
        float var = wasm_f32x4_extract_lane(v_var, 0)
                  + wasm_f32x4_extract_lane(v_var, 1)
                  + wasm_f32x4_extract_lane(v_var, 2)
                  + wasm_f32x4_extract_lane(v_var, 3);
        for (; i < dim; i++) {
            float d = xr[i] - mean;
            var += d * d;
        }
        var *= inv_d;

        float inv_std = 1.0f / sqrtf(var + eps);
        v128_t v_inv = wasm_f32x4_splat(inv_std);
        for (i = 0; i + 4 <= dim; i += 4) {
            v128_t vx = wasm_v128_load(xr + i);
            v128_t vg = wasm_v128_load(gamma + i);
            v128_t vb = wasm_v128_load(beta + i);
            v128_t norm = wasm_f32x4_mul(wasm_f32x4_sub(vx, v_mean), v_inv);
            v128_t res = wasm_f32x4_relaxed_madd(norm, vg, vb);
            wasm_v128_store(yr + i, res);
        }
        for (; i < dim; i++) {
            yr[i] = ((xr[i] - mean) * inv_std) * gamma[i] + beta[i];
        }
    }
}

void vit_softmax_row(float *x, int32_t n) {
    v128_t vmax = wasm_f32x4_splat(-1e30f);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        vmax = wasm_f32x4_relaxed_max(vmax, wasm_v128_load(x + i));
    }
    float m = wasm_f32x4_extract_lane(vmax, 0);
    float m1 = wasm_f32x4_extract_lane(vmax, 1);
    float m2 = wasm_f32x4_extract_lane(vmax, 2);
    float m3 = wasm_f32x4_extract_lane(vmax, 3);
    if (m1 > m) m = m1;
    if (m2 > m) m = m2;
    if (m3 > m) m = m3;
    for (; i < n; i++) {
        if (x[i] > m) m = x[i];
    }

    float sum = 0.0f;
    for (i = 0; i < n; i++) {
        float diff = x[i] - m;
        float e = (diff < -80.0f) ? 0.0f : expf(diff);
        x[i] = e;
        sum += e;
    }
    float inv_z = (sum > 1e-12f) ? (1.0f / sum) : 1.0f;
    v128_t v_inv = wasm_f32x4_splat(inv_z);
    for (i = 0; i + 4 <= n; i += 4) {
        wasm_v128_store(x + i, wasm_f32x4_mul(wasm_v128_load(x + i), v_inv));
    }
    for (; i < n; i++) {
        x[i] *= inv_z;
    }
}

void vit_gelu_inplace(float *x, int32_t n) {
    const float k_sqrt_2_over_pi = 0.7978845608f;
    for (int32_t i = 0; i < n; i++) {
        float v = x[i];
        float inner = k_sqrt_2_over_pi * (v + 0.044715f * v * v * v);
        float z = 2.0f * inner;
        if (z > 20.0f) z = 20.0f;
        if (z < -20.0f) z = -20.0f;
        float ez = expf(z);
        float th = (ez - 1.0f) / (ez + 1.0f);
        x[i] = 0.5f * v * (1.0f + th);
    }
}

void vit_residual_add(float *dst, const float *src, int32_t n) {
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vd = wasm_v128_load(dst + i);
        v128_t vs = wasm_v128_load(src + i);
        wasm_v128_store(dst + i, wasm_f32x4_add(vd, vs));
    }
    for (; i < n; i++) {
        dst[i] += src[i];
    }
}
