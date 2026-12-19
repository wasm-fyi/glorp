#include "pairhmm.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>
#include <math.h>
#include <string.h>

double pairhmm_forward_scalar(const PairHmmTables *tbl, const PairHmmRead *read, const PairHmmHaplotype *hap) {
    const int rlen = (int)read->len;
    const int hlen = (int)hap->len;

    float M_prev[PAIRHMM_MAX_HAP_LEN + 1];
    float I_prev[PAIRHMM_MAX_HAP_LEN + 1];
    float D_prev[PAIRHMM_MAX_HAP_LEN + 1];
    float M_curr[PAIRHMM_MAX_HAP_LEN + 1];
    float I_curr[PAIRHMM_MAX_HAP_LEN + 1];
    float D_curr[PAIRHMM_MAX_HAP_LEN + 1];

    const float init_d = 1.0f / (float)hlen;
    for (int j = 0; j <= hlen; j++) {
        M_prev[j] = 0.0f;
        I_prev[j] = 0.0f;
        D_prev[j] = init_d;
    }

    double log_scale = 0.0;

    for (int i = 1; i <= rlen; i++) {
        const char rb = read->bases[i - 1];
        const uint8_t bq = read->base_quals[i - 1];
        const uint8_t iq = read->ins_quals[i - 1];
        const uint8_t dq = read->del_quals[i - 1];
        const uint8_t gq = read->gcp_quals[i - 1];

        const float p_match = tbl->qual_to_match[bq];
        const float p_err   = tbl->qual_to_error[bq];
        const float m2m     = tbl->match_to_match[iq][dq];
        const float m2i     = tbl->match_to_ins[iq];
        const float m2d     = tbl->match_to_del[dq];
        const float i2m     = tbl->indel_to_match[gq];
        const float i2i     = tbl->indel_to_indel[gq];

        M_curr[0] = 0.0f;
        I_curr[0] = 0.0f;
        D_curr[0] = 0.0f;

        float row_max = 0.0f;
        for (int j = 1; j <= hlen; j++) {
            const float prior = (rb == hap->bases[j - 1]) ? p_match : p_err;
            const float m_val = prior * (m2m * M_prev[j - 1] + i2m * (I_prev[j - 1] + D_prev[j - 1]));
            const float i_val = m2i * M_prev[j] + i2i * I_prev[j];
            const float d_val = m2d * M_curr[j - 1] + i2i * D_curr[j - 1];

            M_curr[j] = m_val;
            I_curr[j] = i_val;
            D_curr[j] = d_val;

            if (m_val > row_max) row_max = m_val;
            if (d_val > row_max) row_max = d_val;
        }

        if (row_max > 0.0f && (row_max < PAIRHMM_LOW_THRESH || row_max > PAIRHMM_HIGH_THRESH)) {
            float factor = (row_max < PAIRHMM_LOW_THRESH) ? PAIRHMM_RESCALE_UP : PAIRHMM_RESCALE_DN;
            log_scale += (row_max < PAIRHMM_LOW_THRESH) ? -PAIRHMM_LOG_SCALE40 : PAIRHMM_LOG_SCALE40;
            for (int j = 1; j <= hlen; j++) {
                M_curr[j] *= factor;
                I_curr[j] *= factor;
                D_curr[j] *= factor;
            }
        }

        memcpy(M_prev, M_curr, (size_t)(hlen + 1) * sizeof(float));
        memcpy(I_prev, I_curr, (size_t)(hlen + 1) * sizeof(float));
        memcpy(D_prev, D_curr, (size_t)(hlen + 1) * sizeof(float));
    }

    double sum_end = 0.0;
    for (int j = 1; j <= hlen; j++) {
        sum_end += (double)M_prev[j] + (double)I_prev[j];
    }
    if (sum_end <= 0.0) return -1e9;
    return log(sum_end) + log_scale;
}

void pairhmm_forward_4reads_relaxed(const PairHmmTables *tbl, const PairHmmRead *reads4[4],
                                    const PairHmmHaplotype *hap, double out_log_ll[4]) {
    const int hlen = (int)hap->len;
    int max_rlen = 0;
    for (int k = 0; k < 4; k++) {
        if ((int)reads4[k]->len > max_rlen) max_rlen = (int)reads4[k]->len;
    }

    v128_t M_prev[PAIRHMM_MAX_HAP_LEN + 1];
    v128_t I_prev[PAIRHMM_MAX_HAP_LEN + 1];
    v128_t D_prev[PAIRHMM_MAX_HAP_LEN + 1];
    v128_t M_curr[PAIRHMM_MAX_HAP_LEN + 1];
    v128_t I_curr[PAIRHMM_MAX_HAP_LEN + 1];
    v128_t D_curr[PAIRHMM_MAX_HAP_LEN + 1];

    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_init_d = wasm_f32x4_splat(1.0f / (float)hlen);

    for (int j = 0; j <= hlen; j++) {
        M_prev[j] = v_zero;
        I_prev[j] = v_zero;
        D_prev[j] = v_init_d;
    }

    double log_scale[4] = { 0.0, 0.0, 0.0, 0.0 };
    float end_sums[4] = { 0.0f, 0.0f, 0.0f, 0.0f };

    for (int i = 1; i <= max_rlen; i++) {
        char rb[4];
        float p_match[4], p_err[4], m2m[4], m2i[4], m2d[4], i2m[4], i2i[4];
        int active_mask[4];

        for (int k = 0; k < 4; k++) {
            const PairHmmRead *r = reads4[k];
            if (i <= (int)r->len) {
                active_mask[k] = 1;
                rb[k] = r->bases[i - 1];
                uint8_t bq = r->base_quals[i - 1];
                uint8_t iq = r->ins_quals[i - 1];
                uint8_t dq = r->del_quals[i - 1];
                uint8_t gq = r->gcp_quals[i - 1];
                p_match[k] = tbl->qual_to_match[bq];
                p_err[k]   = tbl->qual_to_error[bq];
                m2m[k]     = tbl->match_to_match[iq][dq];
                m2i[k]     = tbl->match_to_ins[iq];
                m2d[k]     = tbl->match_to_del[dq];
                i2m[k]     = tbl->indel_to_match[gq];
                i2i[k]     = tbl->indel_to_indel[gq];
            } else {
                active_mask[k] = 0;
                rb[k] = 'N';
                p_match[k] = 1.0f; p_err[k] = 1.0f;
                m2m[k] = 1.0f; m2i[k] = 0.0f; m2d[k] = 0.0f;
                i2m[k] = 0.0f; i2i[k] = 0.0f;
            }
        }

        const v128_t v_pm  = wasm_v128_load(p_match);
        const v128_t v_pe  = wasm_v128_load(p_err);
        const v128_t v_m2m = wasm_v128_load(m2m);
        const v128_t v_m2i = wasm_v128_load(m2i);
        const v128_t v_m2d = wasm_v128_load(m2d);
        const v128_t v_i2m = wasm_v128_load(i2m);
        const v128_t v_i2i = wasm_v128_load(i2i);

        M_curr[0] = v_zero;
        I_curr[0] = v_zero;
        D_curr[0] = v_zero;

        v128_t v_row_max = v_zero;

        for (int j = 1; j <= hlen; j++) {
            const char hb = hap->bases[j - 1];
            const v128_t eq_mask = wasm_i32x4_make(
                rb[0] == hb ? -1 : 0,
                rb[1] == hb ? -1 : 0,
                rb[2] == hb ? -1 : 0,
                rb[3] == hb ? -1 : 0
            );
            const v128_t v_prior = wasm_i8x16_relaxed_laneselect(v_pm, v_pe, eq_mask);

            /* Relaxed-SIMD FMA inner DP recurrence */
            const v128_t id_sum = wasm_f32x4_add(I_prev[j - 1], D_prev[j - 1]);
            const v128_t m_acc  = wasm_f32x4_relaxed_madd(v_m2m, M_prev[j - 1], wasm_f32x4_mul(v_i2m, id_sum));
            const v128_t m_val  = wasm_f32x4_mul(v_prior, m_acc);

            const v128_t i_val  = wasm_f32x4_relaxed_madd(v_m2i, M_prev[j], wasm_f32x4_mul(v_i2i, I_prev[j]));
            const v128_t d_val  = wasm_f32x4_relaxed_madd(v_m2d, M_curr[j - 1], wasm_f32x4_mul(v_i2i, D_curr[j - 1]));

            M_curr[j] = m_val;
            I_curr[j] = i_val;
            D_curr[j] = d_val;

            v_row_max = wasm_f32x4_max(v_row_max, wasm_f32x4_max(m_val, d_val));
        }

        float lanes_max[4];
        wasm_v128_store(lanes_max, v_row_max);

        /* Record end-of-read likelihood for any read ending at row i */
        for (int k = 0; k < 4; k++) {
            if (active_mask[k] && i == (int)reads4[k]->len) {
                float s = 0.0f;
                for (int j = 1; j <= hlen; j++) {
                    float m_arr[4], i_arr[4];
                    wasm_v128_store(m_arr, M_curr[j]);
                    wasm_v128_store(i_arr, I_curr[j]);
                    s += m_arr[k] + i_arr[k];
                }
                end_sums[k] = s;
                out_log_ll[k] = (s > 0.0f) ? (log((double)s) + log_scale[k]) : -1e9;
            }
        }

        /* Mantissa guard across active lanes using WAT multivalue + branch-hinted classifier */
        float min_active = 1e30f;
        float max_active = 0.0f;
        for (int k = 0; k < 4; k++) {
            if (active_mask[k] && i < (int)reads4[k]->len && lanes_max[k] > 0.0f) {
                if (lanes_max[k] < min_active) min_active = lanes_max[k];
                if (lanes_max[k] > max_active) max_active = lanes_max[k];
            }
        }
        if (max_active > 0.0f) {
            int32_t guard = hmm_guard_classify(min_active, max_active, PAIRHMM_LOW_THRESH, PAIRHMM_HIGH_THRESH);
            if (guard >> 8) {
                float sf[4] = { 1.0f, 1.0f, 1.0f, 1.0f };
                int any_rescale = 0;
                for (int k = 0; k < 4; k++) {
                    if (active_mask[k] && i < (int)reads4[k]->len && lanes_max[k] > 0.0f) {
                        if (lanes_max[k] < PAIRHMM_LOW_THRESH) {
                            sf[k] = PAIRHMM_RESCALE_UP;
                            log_scale[k] -= PAIRHMM_LOG_SCALE40;
                            any_rescale = 1;
                        } else if (lanes_max[k] > PAIRHMM_HIGH_THRESH) {
                            sf[k] = PAIRHMM_RESCALE_DN;
                            log_scale[k] += PAIRHMM_LOG_SCALE40;
                            any_rescale = 1;
                        }
                    }
                }
                if (any_rescale) {
                    const v128_t v_sf = wasm_v128_load(sf);
                    for (int j = 1; j <= hlen; j++) {
                        M_curr[j] = wasm_f32x4_mul(M_curr[j], v_sf);
                        I_curr[j] = wasm_f32x4_mul(I_curr[j], v_sf);
                        D_curr[j] = wasm_f32x4_mul(D_curr[j], v_sf);
                    }
                }
            }
        }

        memcpy(M_prev, M_curr, (size_t)(hlen + 1) * sizeof(v128_t));
        memcpy(I_prev, I_curr, (size_t)(hlen + 1) * sizeof(v128_t));
        memcpy(D_prev, D_curr, (size_t)(hlen + 1) * sizeof(v128_t));
    }
    (void)end_sums;
}
