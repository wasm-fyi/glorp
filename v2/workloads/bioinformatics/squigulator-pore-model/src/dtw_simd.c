#include "dtw_simd.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

void squig_zscore_simd(const float *raw, float *norm_out, int n, float *out_mean, float *out_std) {
    if (n <= 0) {
        *out_mean = 0.0f;
        *out_std = 1.0f;
        return;
    }

    v128_t vsum = wasm_f32x4_splat(0.0f);
    int i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t v = wasm_v128_load(raw + i);
        vsum = wasm_f32x4_add(vsum, v);
    }
    float sum = wasm_f32x4_extract_lane(vsum, 0) + wasm_f32x4_extract_lane(vsum, 1) +
                wasm_f32x4_extract_lane(vsum, 2) + wasm_f32x4_extract_lane(vsum, 3);
    for (; i < n; i++) {
        sum += raw[i];
    }
    float mean = sum / (float)n;

    v128_t vmean = wasm_f32x4_splat(mean);
    v128_t vvsum = wasm_f32x4_splat(0.0f);
    i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t d = wasm_f32x4_sub(wasm_v128_load(raw + i), vmean);
        vvsum = wasm_f32x4_add(vvsum, wasm_f32x4_mul(d, d));
    }
    float vsum_s = wasm_f32x4_extract_lane(vvsum, 0) + wasm_f32x4_extract_lane(vvsum, 1) +
                   wasm_f32x4_extract_lane(vvsum, 2) + wasm_f32x4_extract_lane(vvsum, 3);
    for (; i < n; i++) {
        float d = raw[i] - mean;
        vsum_s += d * d;
    }
    float std_dev = sqrtf(vsum_s / (float)n);
    if (std_dev < 1e-4f) std_dev = 1.0f;
    float inv_std = 1.0f / std_dev;
    v128_t vinv = wasm_f32x4_splat(inv_std);

    i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t v = wasm_v128_load(raw + i);
        v128_t z = wasm_f32x4_mul(wasm_f32x4_sub(v, vmean), vinv);
        wasm_v128_store(norm_out + i, z);
    }
    for (; i < n; i++) {
        norm_out[i] = (raw[i] - mean) * inv_std;
    }

    *out_mean = mean;
    *out_std = std_dev;
}

int squig_quantize_sat_i16(const float *src, int16_t *dst, int n, float scale) {
    v128_t vscale = wasm_f32x4_splat(scale);
    int i = 0;
    for (; i + 8 <= n; i += 8) {
        v128_t a = wasm_f32x4_mul(wasm_v128_load(src + i), vscale);
        v128_t b = wasm_f32x4_mul(wasm_v128_load(src + i + 4), vscale);
        v128_t ia = wasm_i32x4_trunc_sat_f32x4(a);
        v128_t ib = wasm_i32x4_trunc_sat_f32x4(b);
        v128_t packed = wasm_i16x8_narrow_i32x4(ia, ib);
        wasm_v128_store(dst + i, packed);
    }
    for (; i < n; i++) {
        float v = src[i] * scale;
        if (v > 32767.0f) v = 32767.0f;
        if (v < -32768.0f) v = -32768.0f;
        dst[i] = (int16_t)v;
    }
    return n;
}

float squig_dtw_band_simd(
    const float *query, int qlen,
    const float *ref_sig, int rlen,
    int band_radius,
    int16_t *path_q, int16_t *path_r,
    int *out_path_len
) {
    if (qlen <= 0 || rlen <= 0) {
        *out_path_len = 0;
        return 0.0f;
    }

    const float INF = 1e30f;
    int band_w = 2 * band_radius + 1;
    int stride = band_w + 4;

    float *dp_prev = (float *)glorp_malloc((size_t)(rlen + 4) * sizeof(float));
    float *dp_curr = (float *)glorp_malloc((size_t)(rlen + 4) * sizeof(float));
    float *row_dist = (float *)glorp_malloc((size_t)(rlen + 4) * sizeof(float));
    uint8_t *bp = (uint8_t *)glorp_malloc((size_t)qlen * (size_t)stride);
    int *row_jlo = (int *)glorp_malloc((size_t)qlen * sizeof(int));

    for (int j = 0; j < rlen; j++) {
        dp_prev[j] = INF;
        dp_curr[j] = INF;
    }

    for (int i = 0; i < qlen; i++) {
        int center = (qlen > 1) ? (int)(((int64_t)i * (int64_t)(rlen - 1)) / (qlen - 1)) : 0;
        int jlo = center - band_radius;
        int jhi = center + band_radius;
        if (jlo < 0) jlo = 0;
        if (jhi >= rlen) jhi = rlen - 1;
        row_jlo[i] = jlo;

        v128_t vq = wasm_f32x4_splat(query[i]);
        int j = jlo;
        for (; j + 4 <= jhi + 1; j += 4) {
            v128_t vr = wasm_v128_load(ref_sig + j);
            v128_t diff = wasm_f32x4_sub(vq, vr);
            v128_t sq = wasm_f32x4_mul(diff, diff);
            wasm_v128_store(row_dist + j, sq);
        }
        for (; j <= jhi; j++) {
            float d = query[i] - ref_sig[j];
            row_dist[j] = d * d;
        }

        uint8_t *bp_row = bp + (size_t)i * (size_t)stride;
        if (i == 0) {
            dp_curr[0] = row_dist[0];
            bp_row[0] = 0;
            for (j = 1; j <= jhi; j++) {
                dp_curr[j] = dp_curr[j - 1] + row_dist[j];
                bp_row[j - jlo] = 2; /* left */
            }
        } else {
            if (jlo > 0) {
                dp_curr[jlo - 1] = INF;
            }
            for (j = jlo; j <= jhi; j++) {
                float c_diag = (j > 0) ? dp_prev[j - 1] : INF;
                float c_up   = dp_prev[j];
                float c_left = (j > jlo) ? dp_curr[j - 1] : INF;

                float best = c_diag;
                uint8_t dir = 0; /* diag */
                if (c_up < best) {
                    best = c_up;
                    dir = 1; /* up */
                }
                if (c_left < best) {
                    best = c_left;
                    dir = 2; /* left */
                }
                dp_curr[j] = best + row_dist[j];
                bp_row[j - jlo] = dir;
            }
        }

        /* Swap rows and clear unused prev slots outside next window */
        float *tmp = dp_prev;
        dp_prev = dp_curr;
        dp_curr = tmp;
        for (j = jlo; j <= jhi; j++) {
            dp_curr[j] = INF;
        }
    }

    float total_cost = dp_prev[rlen - 1];

    /* Traceback from (qlen - 1, rlen - 1) back to (0, 0) */
    int max_path = qlen + rlen;
    int plen = 0;
    int ci = qlen - 1;
    int cj = rlen - 1;
    while (plen < max_path) {
        path_q[plen] = (int16_t)ci;
        path_r[plen] = (int16_t)cj;
        plen++;
        if (ci == 0 && cj == 0) break;
        int jlo = row_jlo[ci];
        int off = cj - jlo;
        uint8_t dir = (off >= 0 && off < stride) ? bp[(size_t)ci * (size_t)stride + (size_t)off] : 0;
        if (ci == 0) {
            cj--;
        } else if (cj == 0) {
            ci--;
        } else if (dir == 0) {
            ci--;
            cj--;
        } else if (dir == 1) {
            ci--;
        } else {
            cj--;
        }
    }

    /* Reverse path in place so it goes forward from (0,0) */
    for (int a = 0, b = plen - 1; a < b; a++, b--) {
        int16_t tq = path_q[a]; path_q[a] = path_q[b]; path_q[b] = tq;
        int16_t tr = path_r[a]; path_r[a] = path_r[b]; path_r[b] = tr;
    }

    *out_path_len = plen;

    glorp_free(row_jlo);
    glorp_free(bp);
    glorp_free(row_dist);
    glorp_free(dp_curr);
    glorp_free(dp_prev);

    return total_cost;
}
