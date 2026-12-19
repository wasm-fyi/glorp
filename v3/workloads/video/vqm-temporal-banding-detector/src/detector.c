#include "vqm.h"
#include <wasm_simd128.h>

/*
 * Detects flat-gradient contour banding (CAMBI-inspired) and 8x8 macroblock
 * boundary discontinuities using Wasm 3.0 relaxed-SIMD intrinsics.
 */
void vqm_analyze_banding(const uint8_t *frame, uint8_t *mask_out, vqm_frame_metrics_t *out) {
    uint32_t flat_cnt = 0;
    uint32_t contour_cnt = 0;
    uint32_t multi_scale_hits = 0;

    for (int y = 0; y < VQM_H; y++) {
        mask_out[y * VQM_W + 0] = 0;
        mask_out[y * VQM_W + VQM_W - 1] = 0;
    }
    for (int x = 0; x < VQM_W; x++) {
        mask_out[x] = 0;
        mask_out[(VQM_H - 1) * VQM_W + x] = 0;
    }

    const v128_t thresh2 = wasm_i8x16_splat(2);
    const v128_t thresh0 = wasm_i8x16_splat(0);
    const v128_t ones_mask = wasm_i8x16_splat(1);
    const v128_t dot_w = wasm_i8x16_const(1, 1, 1, 1, 1, 1, 1, 1,
                                          1, 1, 1, 1, 1, 1, 1, 1);

    /* Pass 1: Build flat-gradient mask (|dx| <= 2 && |dy| <= 2) via SIMD + relaxed-dot count */
    for (int y = 1; y < VQM_H - 1; y++) {
        const uint8_t *row_c = frame + y * VQM_W;
        const uint8_t *row_u = frame + (y - 1) * VQM_W;
        const uint8_t *row_d = frame + (y + 1) * VQM_W;
        uint8_t *m_row = mask_out + y * VQM_W;

        v128_t row_flat_acc = wasm_i32x4_const(0, 0, 0, 0);

        for (int x = 1; x + 16 <= VQM_W - 1; x += 16) {
            v128_t vc = wasm_v128_load((const v128_t *)(row_c + x));
            v128_t vl = wasm_v128_load((const v128_t *)(row_c + x - 1));
            v128_t vr = wasm_v128_load((const v128_t *)(row_c + x + 1));
            v128_t vu = wasm_v128_load((const v128_t *)(row_u + x));
            v128_t vd = wasm_v128_load((const v128_t *)(row_d + x));

            v128_t adx1 = wasm_v128_or(wasm_u8x16_sub_sat(vc, vl), wasm_u8x16_sub_sat(vl, vc));
            v128_t adx2 = wasm_v128_or(wasm_u8x16_sub_sat(vc, vr), wasm_u8x16_sub_sat(vr, vc));
            v128_t ady1 = wasm_v128_or(wasm_u8x16_sub_sat(vc, vu), wasm_u8x16_sub_sat(vu, vc));
            v128_t ady2 = wasm_v128_or(wasm_u8x16_sub_sat(vc, vd), wasm_u8x16_sub_sat(vd, vc));

            v128_t max_g = wasm_u8x16_max(wasm_u8x16_max(adx1, adx2), wasm_u8x16_max(ady1, ady2));
            /* Flat if max_g <= 2 */
            v128_t is_flat = wasm_u8x16_le(max_g, thresh2);
            /* Relaxed-SIMD laneselect to produce 0/1 flat byte mask */
            v128_t mask_bytes = wasm_i8x16_relaxed_laneselect(ones_mask, thresh0, is_flat);
            wasm_v128_store((v128_t *)(m_row + x), mask_bytes);

            /* Count flat pixels via relaxed signed/unsigned dot product */
            row_flat_acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(mask_bytes, dot_w, row_flat_acc);
        }

        flat_cnt += (uint32_t)(wasm_i32x4_extract_lane(row_flat_acc, 0) +
                               wasm_i32x4_extract_lane(row_flat_acc, 1) +
                               wasm_i32x4_extract_lane(row_flat_acc, 2) +
                               wasm_i32x4_extract_lane(row_flat_acc, 3));

        /* Handle remaining border pixels in row */
        for (int x = 113; x < VQM_W - 1; x++) {
            int c = row_c[x];
            int mg = 0;
            int d1 = c - row_c[x - 1]; if (d1 < 0) d1 = -d1; if (d1 > mg) mg = d1;
            int d2 = c - row_c[x + 1]; if (d2 < 0) d2 = -d2; if (d2 > mg) mg = d2;
            int d3 = c - row_u[x];     if (d3 < 0) d3 = -d3; if (d3 > mg) mg = d3;
            int d4 = c - row_d[x];     if (d4 < 0) d4 = -d4; if (d4 > mg) mg = d4;
            uint8_t fl = (mg <= 2) ? 1 : 0;
            m_row[x] = fl;
            flat_cnt += fl;
        }
    }

    /* Pass 2: Multi-scale stair-step contour detection inside flat regions.
       A contour occurs when an extended flat plateau (step=4 or step=8) exhibits a
       quantized 1..3 LSB jump with zero local texture activity on either side. */
    static const int steps[3] = {2, 4, 8};
    for (int s = 0; s < 3; s++) {
        int d = steps[s];
        uint32_t scale_hits = 0;
        for (int y = d; y < VQM_H - d; y++) {
            const uint8_t *row = frame + y * VQM_W;
            uint8_t *m_row = mask_out + y * VQM_W;
            for (int x = d; x < VQM_W - d; x++) {
                if ((m_row[x] & 1) == 0) continue;
                int c = row[x];
                int h_diff = c - row[x - d];
                int v_diff = c - frame[(y - d) * VQM_W + x];
                int ah = h_diff < 0 ? -h_diff : h_diff;
                int av = v_diff < 0 ? -v_diff : v_diff;

                /* Classic 8-bit contour step: 1 <= |diff| <= 3 across a flat run */
                int h_flat = (m_row[x - d] & 1) && (row[x - 1] == c) && (row[x - d] == row[x - d + 1]);
                int v_flat = (mask_out[(y - d) * VQM_W + x] & 1) &&
                             (frame[(y - 1) * VQM_W + x] == c) &&
                             (frame[(y - d) * VQM_W + x] == frame[(y - d + 1) * VQM_W + x]);

                if (h_flat && ah >= 1 && ah <= 3) {
                    scale_hits++;
                    m_row[x] |= 2;
                }
                if (v_flat && av >= 1 && av <= 3) {
                    scale_hits++;
                    m_row[x] |= 4;
                }
            }
        }
        if (s == 1) contour_cnt = scale_hits;
        multi_scale_hits += scale_hits * (uint32_t)(s + 1);
    }

    out->flat_pixels = flat_cnt;
    out->contour_edges = contour_cnt;
    out->banding_score_q8 = (flat_cnt > 128) ? ((multi_scale_hits * 256u) / (flat_cnt + 1u)) : 0u;
}

void vqm_analyze_blockiness(const uint8_t *frame, vqm_frame_metrics_t *out) {
    uint32_t b_sum = 0;
    uint32_t w_sum = 0;
    uint32_t b_count = 0;
    uint32_t discont = 0;

    /* Vertical 8x8 macroblock boundaries (x = 8, 16, ..., 120) */
    for (int y = 0; y < VQM_H; y++) {
        const uint8_t *row = frame + y * VQM_W;
        for (int x = 8; x < VQM_W - 8; x += 8) {
            int b = (int)row[x] - (int)row[x - 1];
            if (b < 0) b = -b;
            int w1 = (int)row[x - 1] - (int)row[x - 2];
            if (w1 < 0) w1 = -w1;
            int w2 = (int)row[x + 1] - (int)row[x];
            if (w2 < 0) w2 = -w2;
            int w_avg = (w1 + w2) >> 1;

            if (b <= 28) {
                b_sum += (uint32_t)b;
                w_sum += (uint32_t)w_avg;
                b_count++;
                if (b >= 3 && b > (w_avg * 2 + 1)) {
                    discont++;
                }
            }
        }
    }

    /* Horizontal 8x8 macroblock boundaries (y = 8, 16, ..., 88) */
    for (int y = 8; y < VQM_H - 8; y += 8) {
        for (int x = 0; x < VQM_W; x++) {
            int b = (int)frame[y * VQM_W + x] - (int)frame[(y - 1) * VQM_W + x];
            if (b < 0) b = -b;
            int w1 = (int)frame[(y - 1) * VQM_W + x] - (int)frame[(y - 2) * VQM_W + x];
            if (w1 < 0) w1 = -w1;
            int w2 = (int)frame[(y + 1) * VQM_W + x] - (int)frame[y * VQM_W + x];
            if (w2 < 0) w2 = -w2;
            int w_avg = (w1 + w2) >> 1;

            if (b <= 28) {
                b_sum += (uint32_t)b;
                w_sum += (uint32_t)w_avg;
                b_count++;
                if (b >= 3 && b > (w_avg * 2 + 1)) {
                    discont++;
                }
            }
        }
    }

    uint32_t ratio_q8 = (b_sum * 256u) / (w_sum + b_count / 4u + 1u);
    out->block_discont_count = discont;
    out->blockiness_q8 = ratio_q8;
    out->flagged = (out->banding_score_q8 >= 24u || discont >= 360u) ? 1u : 0u;
}
