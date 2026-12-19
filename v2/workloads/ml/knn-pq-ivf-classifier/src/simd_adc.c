#include "simd_adc.h"
#include <wasm_simd128.h>

static inline float hsum_f32x4(v128_t v) {
    v128_t s1 = wasm_f32x4_add(v, wasm_i32x4_shuffle(v, v, 2, 3, 0, 1));
    v128_t s2 = wasm_f32x4_add(s1, wasm_i32x4_shuffle(s1, s1, 1, 0, 3, 2));
    return wasm_f32x4_extract_lane(s2, 0);
}

float pq_simd_l2_sq(const float *a, const float *b, int dim) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int i = 0;
    for (; i + 4 <= dim; i += 4) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t diff = wasm_f32x4_sub(va, vb);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(diff, diff));
    }
    float total = hsum_f32x4(acc);
    for (; i < dim; i++) {
        float d = a[i] - b[i];
        total += d * d;
    }
    return total;
}

void pq_simd_sub_vec(const float *a, const float *b, float *out, int dim) {
    int i = 0;
    for (; i + 4 <= dim; i += 4) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        wasm_v128_store(out + i, wasm_f32x4_sub(va, vb));
    }
    for (; i < dim; i++) {
        out[i] = a[i] - b[i];
    }
}

void pq_simd_build_lut(const float *residual, const float *subCentroids, float *lut, int M, int K_sub, int d_sub) {
    /* Fast path for d_sub == 8 (two f32x4 chunks per subspace) */
    if (d_sub == 8) {
        for (int m = 0; m < M; m++) {
            const float *rq = residual + m * 8;
            v128_t r0 = wasm_v128_load(rq);
            v128_t r1 = wasm_v128_load(rq + 4);
            const float *centBase = subCentroids + m * K_sub * 8;
            float *lutRow = lut + m * K_sub;

            for (int k = 0; k < K_sub; k++) {
                const float *c = centBase + k * 8;
                v128_t d0 = wasm_f32x4_sub(r0, wasm_v128_load(c));
                v128_t d1 = wasm_f32x4_sub(r1, wasm_v128_load(c + 4));
                v128_t sq = wasm_f32x4_add(wasm_f32x4_mul(d0, d0), wasm_f32x4_mul(d1, d1));
                lutRow[k] = hsum_f32x4(sq);
            }
        }
        return;
    }

    for (int m = 0; m < M; m++) {
        const float *rq = residual + m * d_sub;
        const float *centBase = subCentroids + m * K_sub * d_sub;
        float *lutRow = lut + m * K_sub;
        for (int k = 0; k < K_sub; k++) {
            lutRow[k] = pq_simd_l2_sq(rq, centBase + k * d_sub, d_sub);
        }
    }
}

void pq_simd_adc_scan(const uint8_t *codes, int count, const float *lut, int K_sub, float *outDists) {
    /* M == 8 subspaces; process 4 vectors per SIMD128 iteration */
    const float *l0 = lut + 0 * K_sub;
    const float *l1 = lut + 1 * K_sub;
    const float *l2 = lut + 2 * K_sub;
    const float *l3 = lut + 3 * K_sub;
    const float *l4 = lut + 4 * K_sub;
    const float *l5 = lut + 5 * K_sub;
    const float *l6 = lut + 6 * K_sub;
    const float *l7 = lut + 7 * K_sub;

    int i = 0;
    for (; i + 4 <= count; i += 4) {
        const uint8_t *c0 = codes + (i + 0) * 8;
        const uint8_t *c1 = codes + (i + 1) * 8;
        const uint8_t *c2 = codes + (i + 2) * 8;
        const uint8_t *c3 = codes + (i + 3) * 8;

        v128_t s0 = wasm_f32x4_make(l0[c0[0]], l0[c1[0]], l0[c2[0]], l0[c3[0]]);
        v128_t s1 = wasm_f32x4_make(l1[c0[1]], l1[c1[1]], l1[c2[1]], l1[c3[1]]);
        v128_t s2 = wasm_f32x4_make(l2[c0[2]], l2[c1[2]], l2[c2[2]], l2[c3[2]]);
        v128_t s3 = wasm_f32x4_make(l3[c0[3]], l3[c1[3]], l3[c2[3]], l3[c3[3]]);
        v128_t s4 = wasm_f32x4_make(l4[c0[4]], l4[c1[4]], l4[c2[4]], l4[c3[4]]);
        v128_t s5 = wasm_f32x4_make(l5[c0[5]], l5[c1[5]], l5[c2[5]], l5[c3[5]]);
        v128_t s6 = wasm_f32x4_make(l6[c0[6]], l6[c1[6]], l6[c2[6]], l6[c3[6]]);
        v128_t s7 = wasm_f32x4_make(l7[c0[7]], l7[c1[7]], l7[c2[7]], l7[c3[7]]);

        v128_t sum01 = wasm_f32x4_add(s0, s1);
        v128_t sum23 = wasm_f32x4_add(s2, s3);
        v128_t sum45 = wasm_f32x4_add(s4, s5);
        v128_t sum67 = wasm_f32x4_add(s6, s7);
        v128_t total = wasm_f32x4_add(wasm_f32x4_add(sum01, sum23), wasm_f32x4_add(sum45, sum67));
        wasm_v128_store(outDists + i, total);
    }

    for (; i < count; i++) {
        const uint8_t *c = codes + i * 8;
        outDists[i] =
            l0[c[0]] + l1[c[1]] + l2[c[2]] + l3[c[3]] +
            l4[c[4]] + l5[c[5]] + l6[c[6]] + l7[c[7]];
    }
}
