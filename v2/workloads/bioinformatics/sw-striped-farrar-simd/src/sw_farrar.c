#include "sw_farrar.h"
#include "glorp_shim.h"
#include <string.h>
#include <wasm_simd128.h>

static inline v128_t shift_up_1byte(v128_t v) {
    const v128_t zero = wasm_i8x16_splat(0);
    return wasm_i8x16_shuffle(zero, v, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30);
}

static inline v128_t shift_up_2bytes(v128_t v) {
    const v128_t zero = wasm_i8x16_splat(0);
    return wasm_i8x16_shuffle(zero, v, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29);
}

static inline int32_t hmax_u8x16(v128_t v) {
    uint8_t lanes[16];
    wasm_v128_store(lanes, v);
    uint8_t m = 0;
    for (int i = 0; i < 16; i++) {
        if (lanes[i] > m) m = lanes[i];
    }
    return (int32_t)m;
}

static inline int32_t hmax_i16x8(v128_t v) {
    int16_t lanes[8];
    wasm_v128_store(lanes, v);
    int16_t m = 0;
    for (int i = 0; i < 8; i++) {
        if (lanes[i] > m) m = lanes[i];
    }
    return (int32_t)m;
}

static sw_result_t sw_farrar_u8(
    const uint8_t *query, int32_t qlen,
    const uint8_t *target, int32_t tlen,
    const sw_scoring_t *sc,
    int *out_overflow
) {
    sw_result_t res = {0, -1, -1, 0, 0, 0};
    *out_overflow = 0;
    if (qlen <= 0 || tlen <= 0) return res;

    const int32_t segLen = (qlen + 15) >> 4;
    const int32_t alpha = sc->alpha_size;
    const int32_t bias = sc->bias;
    const int32_t gapOE = sc->gap_open_only + sc->gap_ext;
    const int32_t gapE = sc->gap_ext;

    if (gapOE > 255 || gapE > 255 || bias >= 128) {
        *out_overflow = 1;
        return res;
    }

    size_t prof_bytes = (size_t)alpha * (size_t)segLen * sizeof(v128_t);
    size_t vec_bytes = (size_t)segLen * sizeof(v128_t);

    v128_t *vProfile = (v128_t *)glorp_malloc(prof_bytes);
    v128_t *pvHLoad  = (v128_t *)glorp_malloc(vec_bytes);
    v128_t *pvHStore = (v128_t *)glorp_malloc(vec_bytes);
    v128_t *pvE      = (v128_t *)glorp_malloc(vec_bytes);

    /* Build striped 16-lane unsigned biased query profile */
    for (int32_t a = 0; a < alpha; a++) {
        uint8_t *dst = (uint8_t *)(vProfile + (size_t)a * (size_t)segLen);
        const int8_t *row = sc->mat + a * alpha;
        for (int32_t s = 0; s < segLen; s++) {
            for (int32_t k = 0; k < 16; k++) {
                int32_t qpos = k * segLen + s;
                uint8_t val = 0;
                if (qpos < qlen) {
                    uint8_t qb = query[qpos];
                    int32_t sc_val = (int32_t)row[qb] + bias;
                    val = (uint8_t)(sc_val < 0 ? 0 : (sc_val > 255 ? 255 : sc_val));
                }
                dst[s * 16 + k] = val;
            }
        }
    }

    memset(pvHStore, 0, vec_bytes);
    memset(pvE, 0, vec_bytes);

    const v128_t vBias = wasm_i8x16_splat((int8_t)(uint8_t)bias);
    const v128_t vGapOE = wasm_i8x16_splat((int8_t)(uint8_t)gapOE);
    const v128_t vGapE = wasm_i8x16_splat((int8_t)(uint8_t)gapE);
    const v128_t vZero = wasm_i8x16_splat(0);
    v128_t vMaxScore = vZero;

    const int32_t overflow_limit = 255 - bias;
    int32_t best_score = 0;
    int32_t best_t = -1;
    int32_t best_seg = 0;

    for (int32_t i = 0; i < tlen; i++) {
        v128_t vF = vZero;
        v128_t vH = shift_up_1byte(pvHStore[segLen - 1]);

        v128_t *tmp = pvHLoad;
        pvHLoad = pvHStore;
        pvHStore = tmp;

        const v128_t *vP = vProfile + (size_t)target[i] * (size_t)segLen;
        v128_t vColMax = vZero;

        for (int32_t s = 0; s < segLen; s++) {
            vH = wasm_u8x16_add_sat(vH, vP[s]);
            vH = wasm_u8x16_sub_sat(vH, vBias);

            v128_t vE = pvE[s];
            vH = wasm_u8x16_max(vH, vE);
            vH = wasm_u8x16_max(vH, vF);
            vColMax = wasm_u8x16_max(vColMax, vH);

            pvHStore[s] = vH;

            v128_t vH_gap = wasm_u8x16_sub_sat(vH, vGapOE);
            vE = wasm_u8x16_sub_sat(vE, vGapE);
            vE = wasm_u8x16_max(vE, vH_gap);
            pvE[s] = vE;

            vF = wasm_u8x16_sub_sat(vF, vGapE);
            vF = wasm_u8x16_max(vF, vH_gap);

            vH = pvHLoad[s];
        }

        /* Lazy-F correction loop */
        vF = shift_up_1byte(vF);
        int32_t seg = 0;
        while (wasm_v128_any_true(wasm_u8x16_sub_sat(vF, wasm_u8x16_sub_sat(pvHStore[seg], vGapOE)))) {
            vH = wasm_u8x16_max(pvHStore[seg], vF);
            pvHStore[seg] = vH;
            vColMax = wasm_u8x16_max(vColMax, vH);

            v128_t vH_gap = wasm_u8x16_sub_sat(vH, vGapOE);
            pvE[seg] = wasm_u8x16_max(pvE[seg], vH_gap);

            vF = wasm_u8x16_sub_sat(vF, vGapE);
            seg++;
            if (seg == segLen) {
                seg = 0;
                vF = shift_up_1byte(vF);
            }
        }

        vMaxScore = wasm_u8x16_max(vMaxScore, vColMax);
        int32_t col_max = hmax_u8x16(vColMax);
        if (col_max >= overflow_limit) {
            *out_overflow = 1;
            glorp_free(pvE);
            glorp_free(pvHStore);
            glorp_free(pvHLoad);
            glorp_free(vProfile);
            return res;
        }
        if (col_max > best_score) {
            best_score = col_max;
            best_t = i;
            /* Identify ending query position inside column */
            best_seg = 0;
            for (int32_t s = 0; s < segLen; s++) {
                uint8_t lanes[16];
                wasm_v128_store(lanes, pvHStore[s]);
                for (int32_t k = 0; k < 16; k++) {
                    if ((int32_t)lanes[k] == col_max) {
                        int32_t qpos = k * segLen + s;
                        if (qpos < qlen) {
                            best_seg = qpos;
                            break;
                        }
                    }
                }
            }
        }
    }

    res.score = hmax_u8x16(vMaxScore);
    if (res.score != best_score) res.score = best_score;
    res.target_end = best_t;
    res.query_end = (best_t >= 0) ? best_seg : -1;

    glorp_free(pvE);
    glorp_free(pvHStore);
    glorp_free(pvHLoad);
    glorp_free(vProfile);
    return res;
}

sw_result_t sw_farrar_i16(
    const uint8_t *query, int32_t qlen,
    const uint8_t *target, int32_t tlen,
    const sw_scoring_t *sc
) {
    sw_result_t res = {0, -1, -1, 0, 0, 1};
    if (qlen <= 0 || tlen <= 0) return res;

    const int32_t segLen = (qlen + 7) >> 3;
    const int32_t alpha = sc->alpha_size;
    const int32_t gapOE = sc->gap_open_only + sc->gap_ext;
    const int32_t gapE = sc->gap_ext;

    size_t prof_bytes = (size_t)alpha * (size_t)segLen * sizeof(v128_t);
    size_t vec_bytes = (size_t)segLen * sizeof(v128_t);

    v128_t *vProfile = (v128_t *)glorp_malloc(prof_bytes);
    v128_t *pvHLoad  = (v128_t *)glorp_malloc(vec_bytes);
    v128_t *pvHStore = (v128_t *)glorp_malloc(vec_bytes);
    v128_t *pvE      = (v128_t *)glorp_malloc(vec_bytes);

    for (int32_t a = 0; a < alpha; a++) {
        int16_t *dst = (int16_t *)(vProfile + (size_t)a * (size_t)segLen);
        const int8_t *row = sc->mat + a * alpha;
        for (int32_t s = 0; s < segLen; s++) {
            for (int32_t k = 0; k < 8; k++) {
                int32_t qpos = k * segLen + s;
                dst[s * 8 + k] = (qpos < qlen) ? (int16_t)row[query[qpos]] : 0;
            }
        }
    }

    memset(pvHStore, 0, vec_bytes);
    memset(pvE, 0, vec_bytes);

    const v128_t vGapOE = wasm_i16x8_splat((int16_t)gapOE);
    const v128_t vGapE = wasm_i16x8_splat((int16_t)gapE);
    const v128_t vZero = wasm_i16x8_splat(0);

    int32_t best_score = 0;
    int32_t best_t = -1;
    int32_t best_q = -1;

    for (int32_t i = 0; i < tlen; i++) {
        v128_t vF = vZero;
        v128_t vH = shift_up_2bytes(pvHStore[segLen - 1]);

        v128_t *tmp = pvHLoad;
        pvHLoad = pvHStore;
        pvHStore = tmp;

        const v128_t *vP = vProfile + (size_t)target[i] * (size_t)segLen;
        v128_t vColMax = vZero;

        for (int32_t s = 0; s < segLen; s++) {
            vH = wasm_i16x8_add_sat(vH, vP[s]);
            v128_t vE = pvE[s];
            vH = wasm_i16x8_max(vH, vE);
            vH = wasm_i16x8_max(vH, vF);
            vH = wasm_i16x8_max(vH, vZero);

            vColMax = wasm_i16x8_max(vColMax, vH);
            pvHStore[s] = vH;

            v128_t vH_gap = wasm_i16x8_max(wasm_i16x8_sub_sat(vH, vGapOE), vZero);
            vE = wasm_i16x8_max(wasm_i16x8_sub_sat(vE, vGapE), vH_gap);
            pvE[s] = vE;

            vF = wasm_i16x8_max(wasm_i16x8_sub_sat(vF, vGapE), vH_gap);
            vH = pvHLoad[s];
        }

        /* Lazy-F correction loop */
        vF = shift_up_2bytes(vF);
        int32_t seg = 0;
        while (wasm_v128_any_true(wasm_i16x8_gt(
            vF,
            wasm_i16x8_max(wasm_i16x8_sub_sat(pvHStore[seg], vGapOE), vZero)
        ))) {
            vH = wasm_i16x8_max(pvHStore[seg], vF);
            pvHStore[seg] = vH;
            vColMax = wasm_i16x8_max(vColMax, vH);

            v128_t vH_gap = wasm_i16x8_max(wasm_i16x8_sub_sat(vH, vGapOE), vZero);
            pvE[seg] = wasm_i16x8_max(pvE[seg], vH_gap);

            vF = wasm_i16x8_max(wasm_i16x8_sub_sat(vF, vGapE), vZero);
            seg++;
            if (seg == segLen) {
                seg = 0;
                vF = shift_up_2bytes(vF);
            }
        }

        int32_t col_max = hmax_i16x8(vColMax);
        if (col_max > best_score) {
            best_score = col_max;
            best_t = i;
            for (int32_t s = 0; s < segLen; s++) {
                int16_t lanes[8];
                wasm_v128_store(lanes, pvHStore[s]);
                for (int32_t k = 0; k < 8; k++) {
                    if ((int32_t)lanes[k] == col_max) {
                        int32_t qpos = k * segLen + s;
                        if (qpos < qlen) {
                            best_q = qpos;
                            break;
                        }
                    }
                }
            }
        }
    }

    res.score = best_score;
    res.target_end = best_t;
    res.query_end = best_q;

    glorp_free(pvE);
    glorp_free(pvHStore);
    glorp_free(pvHLoad);
    glorp_free(vProfile);
    return res;
}

sw_result_t sw_farrar_align(
    const uint8_t *query, int32_t qlen,
    const uint8_t *target, int32_t tlen,
    const sw_scoring_t *sc
) {
    int overflow = 0;
    sw_result_t r = sw_farrar_u8(query, qlen, target, tlen, sc, &overflow);
    if (overflow) {
        r = sw_farrar_i16(query, qlen, target, tlen, sc);
    }
    return r;
}
