#include "simd_ica.h"
#include <math.h>
#include <wasm_simd128.h>

static inline float hsum_f32x4(v128_t v) {
    v128_t s1 = wasm_f32x4_add(v, wasm_i32x4_shuffle(v, v, 2, 3, 0, 1));
    v128_t s2 = wasm_f32x4_add(s1, wasm_i32x4_shuffle(s1, s1, 1, 0, 3, 2));
    return wasm_f32x4_extract_lane(s2, 0);
}

static inline float fast_tanhf(float x) {
    if (x > 10.0f) return 1.0f;
    if (x < -10.0f) return -1.0f;
    float e2 = expf(2.0f * x);
    return (e2 - 1.0f) / (e2 + 1.0f);
}

void ica_simd_center_and_cov(float *X, float *cov, int C, int N) {
    float inv_n = 1.0f / (float)N;
    for (int i = 0; i < C; i++) {
        float *row = X + i * N;
        v128_t acc = wasm_f32x4_splat(0.0f);
        int t = 0;
        for (; t + 4 <= N; t += 4) {
            acc = wasm_f32x4_add(acc, wasm_v128_load(row + t));
        }
        float mean = hsum_f32x4(acc);
        for (; t < N; t++) mean += row[t];
        mean *= inv_n;

        v128_t vmean = wasm_f32x4_splat(mean);
        t = 0;
        for (; t + 4 <= N; t += 4) {
            v128_t x = wasm_v128_load(row + t);
            wasm_v128_store(row + t, wasm_f32x4_sub(x, vmean));
        }
        for (; t < N; t++) row[t] -= mean;
    }

    for (int i = 0; i < C; i++) {
        const float *ri = X + i * N;
        for (int j = i; j < C; j++) {
            const float *rj = X + j * N;
            v128_t acc = wasm_f32x4_splat(0.0f);
            int t = 0;
            for (; t + 4 <= N; t += 4) {
                v128_t a = wasm_v128_load(ri + t);
                v128_t b = wasm_v128_load(rj + t);
                acc = wasm_f32x4_add(acc, wasm_f32x4_mul(a, b));
            }
            float dot = hsum_f32x4(acc);
            for (; t < N; t++) dot += ri[t] * rj[t];
            float v = dot * inv_n;
            cov[i * C + j] = v;
            cov[j * C + i] = v;
        }
    }
}

void ica_simd_matmul_cn(const float *M, const float *X, float *Y, int C, int N) {
    for (int i = 0; i < C; i++) {
        float *y_row = Y + i * N;
        int t = 0;
        for (; t + 4 <= N; t += 4) {
            v128_t acc = wasm_f32x4_splat(0.0f);
            for (int k = 0; k < C; k++) {
                v128_t mk = wasm_f32x4_splat(M[i * C + k]);
                v128_t xk = wasm_v128_load(X + k * N + t);
                acc = wasm_f32x4_add(acc, wasm_f32x4_mul(mk, xk));
            }
            wasm_v128_store(y_row + t, acc);
        }
        for (; t < N; t++) {
            float acc = 0.0f;
            for (int k = 0; k < C; k++) acc += M[i * C + k] * X[k * N + t];
            y_row[t] = acc;
        }
    }
}

void ica_simd_logcosh_step(const float *W, const float *Z, float *W_new, float *U_buf, int C, int N, float alpha) {
    ica_simd_matmul_cn(W, Z, U_buf, C, N);
    float inv_n = 1.0f / (float)N;

    for (int i = 0; i < C; i++) {
        const float *u_row = U_buf + i * N;
        float gp_sum = 0.0f;
        /* Store g(u) back into U_buf[i] while accumulating g'(u) */
        float *g_row = U_buf + i * N;
        for (int t = 0; t < N; t++) {
            float th = fast_tanhf(alpha * u_row[t]);
            g_row[t] = th;
            gp_sum += alpha * (1.0f - th * th);
        }
        float gp_mean = gp_sum * inv_n;

        for (int k = 0; k < C; k++) {
            const float *z_row = Z + k * N;
            v128_t acc = wasm_f32x4_splat(0.0f);
            int t = 0;
            for (; t + 4 <= N; t += 4) {
                v128_t vg = wasm_v128_load(g_row + t);
                v128_t vz = wasm_v128_load(z_row + t);
                acc = wasm_f32x4_add(acc, wasm_f32x4_mul(vg, vz));
            }
            float dot = hsum_f32x4(acc);
            for (; t < N; t++) dot += g_row[t] * z_row[t];
            W_new[i * C + k] = dot * inv_n - gp_mean * W[i * C + k];
        }
    }
}

void ica_simd_kurtosis_step(const float *W, const float *Z, float *W_new, float *U_buf, int C, int N) {
    ica_simd_matmul_cn(W, Z, U_buf, C, N);
    float inv_n = 1.0f / (float)N;
    v128_t v_three = wasm_f32x4_splat(3.0f);

    for (int i = 0; i < C; i++) {
        float *u_row = U_buf + i * N;
        v128_t gp_acc = wasm_f32x4_splat(0.0f);
        int t = 0;
        for (; t + 4 <= N; t += 4) {
            v128_t u = wasm_v128_load(u_row + t);
            v128_t u2 = wasm_f32x4_mul(u, u);
            v128_t u3 = wasm_f32x4_mul(u2, u);
            wasm_v128_store(u_row + t, u3);
            gp_acc = wasm_f32x4_add(gp_acc, wasm_f32x4_mul(v_three, u2));
        }
        float gp_sum = hsum_f32x4(gp_acc);
        for (; t < N; t++) {
            float u = u_row[t];
            float u2 = u * u;
            u_row[t] = u2 * u;
            gp_sum += 3.0f * u2;
        }
        float gp_mean = gp_sum * inv_n;

        for (int k = 0; k < C; k++) {
            const float *z_row = Z + k * N;
            v128_t acc = wasm_f32x4_splat(0.0f);
            t = 0;
            for (; t + 4 <= N; t += 4) {
                v128_t vg = wasm_v128_load(u_row + t);
                v128_t vz = wasm_v128_load(z_row + t);
                acc = wasm_f32x4_add(acc, wasm_f32x4_mul(vg, vz));
            }
            float dot = hsum_f32x4(acc);
            for (; t < N; t++) dot += u_row[t] * z_row[t];
            W_new[i * C + k] = dot * inv_n - gp_mean * W[i * C + k];
        }
    }
}
