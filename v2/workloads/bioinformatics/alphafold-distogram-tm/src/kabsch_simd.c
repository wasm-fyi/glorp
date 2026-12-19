#include "kabsch_simd.h"
#include <wasm_simd128.h>
#include <math.h>

void kabsch_centroid_f32(const Vec4 *pts, int32_t n, float *out_cx, float *out_cy, float *out_cz) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int32_t i = 0; i < n; i++) {
        v128_t v = wasm_v128_load(&pts[i]);
        acc = wasm_f32x4_add(acc, v);
    }
    float tmp[4] __attribute__((aligned(16)));
    wasm_v128_store(tmp, acc);
    float inv = n > 0 ? (1.0f / (float)n) : 0.0f;
    *out_cx = tmp[0] * inv;
    *out_cy = tmp[1] * inv;
    *out_cz = tmp[2] * inv;
}

void kabsch_covariance_f32(
    const Vec4 *p,
    const Vec4 *q,
    const float *weights,
    int32_t n,
    float pcx, float pcy, float pcz,
    float qcx, float qcy, float qcz,
    double *out_cov9
) {
    v128_t pc = wasm_f32x4_make(pcx, pcy, pcz, 0.0f);
    v128_t qc = wasm_f32x4_make(qcx, qcy, qcz, 0.0f);

    v128_t row0 = wasm_f32x4_splat(0.0f);
    v128_t row1 = wasm_f32x4_splat(0.0f);
    v128_t row2 = wasm_f32x4_splat(0.0f);

    for (int32_t i = 0; i < n; i++) {
        v128_t pv = wasm_f32x4_sub(wasm_v128_load(&p[i]), pc);
        v128_t qv = wasm_f32x4_sub(wasm_v128_load(&q[i]), qc);
        if (weights != 0) {
            v128_t w = wasm_f32x4_splat(weights[i]);
            pv = wasm_f32x4_mul(pv, w);
        }
        v128_t px = wasm_i32x4_shuffle(pv, pv, 0, 0, 0, 0);
        v128_t py = wasm_i32x4_shuffle(pv, pv, 1, 1, 1, 1);
        v128_t pz = wasm_i32x4_shuffle(pv, pv, 2, 2, 2, 2);

        row0 = wasm_f32x4_add(row0, wasm_f32x4_mul(px, qv));
        row1 = wasm_f32x4_add(row1, wasm_f32x4_mul(py, qv));
        row2 = wasm_f32x4_add(row2, wasm_f32x4_mul(pz, qv));
    }

    float r0[4] __attribute__((aligned(16)));
    float r1[4] __attribute__((aligned(16)));
    float r2[4] __attribute__((aligned(16)));
    wasm_v128_store(r0, row0);
    wasm_v128_store(r1, row1);
    wasm_v128_store(r2, row2);

    out_cov9[0] = (double)r0[0]; out_cov9[1] = (double)r0[1]; out_cov9[2] = (double)r0[2];
    out_cov9[3] = (double)r1[0]; out_cov9[4] = (double)r1[1]; out_cov9[5] = (double)r1[2];
    out_cov9[6] = (double)r2[0]; out_cov9[7] = (double)r2[1]; out_cov9[8] = (double)r2[2];
}

double kabsch_transform_rmsd_f32(
    const Vec4 *p,
    const Vec4 *q,
    int32_t n,
    const float *rot9,
    float pcx, float pcy, float pcz,
    float qcx, float qcy, float qcz,
    float *out_dists
) {
    v128_t pc = wasm_f32x4_make(pcx, pcy, pcz, 0.0f);
    v128_t qc = wasm_f32x4_make(qcx, qcy, qcz, 0.0f);

    /* Columns of rot9 for SIMD matrix-vector multiply: R * pv */
    v128_t col0 = wasm_f32x4_make(rot9[0], rot9[3], rot9[6], 0.0f);
    v128_t col1 = wasm_f32x4_make(rot9[1], rot9[4], rot9[7], 0.0f);
    v128_t col2 = wasm_f32x4_make(rot9[2], rot9[5], rot9[8], 0.0f);

    double sum_sq = 0.0;
    for (int32_t i = 0; i < n; i++) {
        v128_t pv = wasm_f32x4_sub(wasm_v128_load(&p[i]), pc);
        v128_t qv = wasm_f32x4_sub(wasm_v128_load(&q[i]), qc);

        v128_t px = wasm_i32x4_shuffle(pv, pv, 0, 0, 0, 0);
        v128_t py = wasm_i32x4_shuffle(pv, pv, 1, 1, 1, 1);
        v128_t pz = wasm_i32x4_shuffle(pv, pv, 2, 2, 2, 2);

        v128_t rp = wasm_f32x4_add(
            wasm_f32x4_mul(col0, px),
            wasm_f32x4_add(wasm_f32x4_mul(col1, py), wasm_f32x4_mul(col2, pz))
        );
        v128_t diff = wasm_f32x4_sub(rp, qv);
        v128_t d2 = wasm_f32x4_mul(diff, diff);

        float buf[4] __attribute__((aligned(16)));
        wasm_v128_store(buf, d2);
        double dist2 = (double)buf[0] + (double)buf[1] + (double)buf[2];
        sum_sq += dist2;
        if (out_dists != 0) {
            out_dists[i] = (float)sqrt(dist2);
        }
    }
    return n > 0 ? sqrt(sum_sq / (double)n) : 0.0;
}

void kabsch_quantize_scores_i32(const float *scores4, int32_t *out4) {
    v128_t v = wasm_v128_load(scores4);
    v128_t q = wasm_i32x4_trunc_sat_f32x4(v);
    wasm_v128_store(out4, q);
}
