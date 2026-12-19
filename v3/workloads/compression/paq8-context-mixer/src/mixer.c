#include "paq8.h"
#include <wasm_simd128.h>

static void mixer_layer_reset(MixerLayer *layer, uint32_t num_ctx, int16_t init_w) {
    layer->num_ctx = num_ctx;
    layer->last_pred = 0;
    layer->last_ctx = 0;
    for (uint32_t c = 0; c < num_ctx; c++) {
        for (int i = 0; i < PAQ_NUM_INPUTS; i++) {
            layer->weights[c][i] = init_w;
        }
    }
}

void paq_mixer_reset(NeuralMixer *m) {
    /* Initialize each mixer layer with balanced uniform logistic weights */
    mixer_layer_reset(&m->layer_a, PAQ_MIXER_CTX_A, 128);
    mixer_layer_reset(&m->layer_b, PAQ_MIXER_CTX_B, 128);
    mixer_layer_reset(&m->layer_c, PAQ_MIXER_CTX_C, 128);
    mixer_layer_reset(&m->meta, PAQ_META_CTX, 256);
    m->last_meta_d = 0;
    m->total_simd_dots = 0;

    /* Initialize 2D SSE table along the identity sigmoid curve */
    for (uint32_t c = 0; c < PAQ_SSE_CTX; c++) {
        for (uint32_t b = 0; b < PAQ_SSE_BINS; b++) {
            /* Map bin 0..32 -> p in [128..3968] */
            uint32_t p = 128U + b * 120U;
            if (p > 4095U) p = 4095U;
            m->sse[c][b] = (p << 20) | 16U; /* initial count = 16 for stability */
        }
    }
}

static inline int32_t hsum_i32x4(v128_t v) {
    return wasm_i32x4_extract_lane(v, 0) +
           wasm_i32x4_extract_lane(v, 1) +
           wasm_i32x4_extract_lane(v, 2) +
           wasm_i32x4_extract_lane(v, 3);
}

/*
 * Deterministic Wasm 3.0 Relaxed-SIMD 16-lane logistic-regression dot product:
 *   - Uses `wasm_i32x4_relaxed_dot_i8x16_i7x16_add` with positive/negative
 *     decomposed non-negative int7 weights strictly in [0, 127] (100% bit-exact
 *     across x86_64/ARM64 and V8/Wasmtime!).
 *   - Combines with Q15 fine-precision residual via `wasm_i16x8_relaxed_q15mulr`
 *     (inputs clamped away from -32768) and `wasm_i16x8_relaxed_laneselect`.
 */
static int16_t mixer_layer_dot_relaxed(
    MixerLayer *layer,
    uint32_t ctx,
    const int16_t tx16[PAQ_NUM_INPUTS],
    const int8_t tx8[PAQ_NUM_INPUTS],
    uint64_t *dot_counter
) {
    layer->last_ctx = ctx;
    const int16_t *w = layer->weights[ctx];

    /* Load 16 int16 weights in two v128 vectors and clamp safely to [-16383, 16383] */
    const v128_t zero16 = wasm_i16x8_splat(0);
    const v128_t w_lo = wasm_v128_load(&w[0]);
    const v128_t w_hi = wasm_v128_load(&w[8]);

    /* Quantize weights into coarse [0, 127] positive & negative components for i7x16 relaxed dot */
    v128_t w_pos_lo = wasm_i16x8_shr(wasm_i16x8_relaxed_laneselect(w_lo, zero16, wasm_i16x8_gt(w_lo, zero16)), 5);
    v128_t w_pos_hi = wasm_i16x8_shr(wasm_i16x8_relaxed_laneselect(w_hi, zero16, wasm_i16x8_gt(w_hi, zero16)), 5);
    v128_t neg_lo = wasm_i16x8_neg(w_lo);
    v128_t neg_hi = wasm_i16x8_neg(w_hi);
    v128_t w_neg_lo = wasm_i16x8_shr(wasm_i16x8_relaxed_laneselect(neg_lo, zero16, wasm_i16x8_gt(neg_lo, zero16)), 5);
    v128_t w_neg_hi = wasm_i16x8_shr(wasm_i16x8_relaxed_laneselect(neg_hi, zero16, wasm_i16x8_gt(neg_hi, zero16)), 5);

    const v128_t cap127 = wasm_i16x8_splat(127);
    w_pos_lo = wasm_i16x8_relaxed_laneselect(cap127, w_pos_lo, wasm_i16x8_gt(w_pos_lo, cap127));
    w_pos_hi = wasm_i16x8_relaxed_laneselect(cap127, w_pos_hi, wasm_i16x8_gt(w_pos_hi, cap127));
    w_neg_lo = wasm_i16x8_relaxed_laneselect(cap127, w_neg_lo, wasm_i16x8_gt(w_neg_lo, cap127));
    w_neg_hi = wasm_i16x8_relaxed_laneselect(cap127, w_neg_hi, wasm_i16x8_gt(w_neg_hi, cap127));

    /* Pack to 16 unsigned-in-[0..127] int8 lanes (strictly within i7x16 deterministic domain) */
    v128_t w_pos8 = wasm_u8x16_narrow_i16x8(w_pos_lo, w_pos_hi);
    v128_t w_neg8 = wasm_u8x16_narrow_i16x8(w_neg_lo, w_neg_hi);
    v128_t vx8 = wasm_v128_load(tx8);

    v128_t acc_pos = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(vx8, w_pos8, wasm_i32x4_splat(0));
    v128_t acc_neg = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(vx8, w_neg8, wasm_i32x4_splat(0));
    int32_t coarse_dot = hsum_i32x4(wasm_i32x4_sub(acc_pos, acc_neg));

    /* Fine-grained Q15 dot term using relaxed q15mulr on full 12-bit stretched inputs */
    v128_t vx_lo = wasm_i16x8_shl(wasm_v128_load(&tx16[0]), 3); /* [-16376..16376] */
    v128_t vx_hi = wasm_i16x8_shl(wasm_v128_load(&tx16[8]), 3);
    v128_t prod_lo = wasm_i16x8_relaxed_q15mulr(vx_lo, w_lo);
    v128_t prod_hi = wasm_i16x8_relaxed_q15mulr(vx_hi, w_hi);

    /* Horizontal sum of 16 int16 Q15 products */
    v128_t sum_lo = wasm_i32x4_add(wasm_i32x4_extend_low_i16x8(prod_lo), wasm_i32x4_extend_high_i16x8(prod_lo));
    v128_t sum_hi = wasm_i32x4_add(wasm_i32x4_extend_low_i16x8(prod_hi), wasm_i32x4_extend_high_i16x8(prod_hi));
    int32_t fine_dot = hsum_i32x4(wasm_i32x4_add(sum_lo, sum_hi));

    /* Blend coarse int7 relaxed-dot and fine Q15 relaxed-mulr in stretched log-odds domain */
    int32_t total = (coarse_dot >> 2) + fine_dot;
    if (total < PAQ_STRETCH_MIN) total = PAQ_STRETCH_MIN;
    if (total > PAQ_STRETCH_MAX) total = PAQ_STRETCH_MAX;

    (*dot_counter)++;
    layer->last_pred = (int16_t)total;
    return (int16_t)total;
}

/*
 * Online logistic-regression SGD weight update across all 16 lanes using Relaxed SIMD:
 *   w[i] = clamp(w[i] + q15mulr(tx[i] << 3, err_q15), -16000, 16000)
 */
static void mixer_layer_train_relaxed(
    MixerLayer *layer,
    const int16_t tx16[PAQ_NUM_INPUTS],
    int32_t err,
    int shift
) {
    int16_t *w = layer->weights[layer->last_ctx];
    int32_t step = err >> shift;
    if (step > 16383) step = 16383;
    if (step < -16383) step = -16383;

    const v128_t vstep = wasm_i16x8_splat((int16_t)step);
    const v128_t wmin = wasm_i16x8_splat(-16000);
    const v128_t wmax = wasm_i16x8_splat(16000);

    v128_t vx_lo = wasm_i16x8_shl(wasm_v128_load(&tx16[0]), 3);
    v128_t vx_hi = wasm_i16x8_shl(wasm_v128_load(&tx16[8]), 3);

    v128_t dw_lo = wasm_i16x8_relaxed_q15mulr(vx_lo, vstep);
    v128_t dw_hi = wasm_i16x8_relaxed_q15mulr(vx_hi, vstep);

    v128_t nw_lo = wasm_i16x8_add_sat(wasm_v128_load(&w[0]), dw_lo);
    v128_t nw_hi = wasm_i16x8_add_sat(wasm_v128_load(&w[8]), dw_hi);

    nw_lo = wasm_i16x8_relaxed_laneselect(wmax, nw_lo, wasm_i16x8_gt(nw_lo, wmax));
    nw_lo = wasm_i16x8_relaxed_laneselect(wmin, nw_lo, wasm_i16x8_lt(nw_lo, wmin));
    nw_hi = wasm_i16x8_relaxed_laneselect(wmax, nw_hi, wasm_i16x8_gt(nw_hi, wmax));
    nw_hi = wasm_i16x8_relaxed_laneselect(wmin, nw_hi, wasm_i16x8_lt(nw_hi, wmin));

    wasm_v128_store(&w[0], nw_lo);
    wasm_v128_store(&w[8], nw_hi);
}

uint32_t paq_mixer_predict(Paq8Engine *e) {
    NeuralMixer *m = &e->mixer;
    const uint32_t c1 = e->c4 & 0xFFU;
    const uint32_t bpos = e->bpos;

    /* 3 independent context-specialized first-level mixers */
    uint32_t ctx_a = (((c1 >> 4) << 2) | (bpos >> 1)) & (PAQ_MIXER_CTX_A - 1U);
    uint32_t mlen = e->match_mod.active ? e->match_mod.match_len : 0U;
    uint32_t mbucket = (mlen >= 16U) ? 3U : (mlen >= 6U ? 2U : (mlen >= 2U ? 1U : 0U));
    uint32_t ctx_b = ((mbucket << 3) | bpos) & (PAQ_MIXER_CTX_B - 1U);
    uint32_t rbucket = (e->run_stat.run_len >= 8U) ? 3U : (e->run_stat.run_len >= 3U ? 2U : (e->run_stat.run_len >= 1U ? 1U : 0U));
    uint32_t ctx_c = ((rbucket << 2) | (e->word_mod.char_class & 3U)) & (PAQ_MIXER_CTX_C - 1U);

    int16_t d_a = mixer_layer_dot_relaxed(&m->layer_a, ctx_a, e->pred_tx, e->pred_tx8, &m->total_simd_dots);
    int16_t d_b = mixer_layer_dot_relaxed(&m->layer_b, ctx_b, e->pred_tx, e->pred_tx8, &m->total_simd_dots);
    int16_t d_c = mixer_layer_dot_relaxed(&m->layer_c, ctx_c, e->pred_tx, e->pred_tx8, &m->total_simd_dots);

    /* Nonlinear gain LUT via wasm_i8x16_relaxed_swizzle (indices masked strictly to [0..15]) */
    const v128_t gain_lut = wasm_i8x16_const(
        16, 18, 20, 22, 24, 26, 28, 30,
        32, 34, 36, 38, 40, 42, 44, 46
    );
    v128_t idx_v = wasm_v128_and(wasm_i8x16_abs(wasm_v128_load(e->pred_tx8)), wasm_i8x16_splat(0x0F));
    v128_t gains = wasm_i8x16_relaxed_swizzle(gain_lut, idx_v);
    int32_t avg_gain = wasm_i8x16_extract_lane(gains, 0) + wasm_i8x16_extract_lane(gains, 11);

    /* Assemble 16 inputs for second-level meta-mixer */
    m->last_meta_inputs[0] = d_a;
    m->last_meta_inputs[1] = d_b;
    m->last_meta_inputs[2] = d_c;
    m->last_meta_inputs[3] = (int16_t)((d_a + d_b + d_c) / 3);
    m->last_meta_inputs[4] = e->pred_tx[0];
    m->last_meta_inputs[5] = e->pred_tx[2];
    m->last_meta_inputs[6] = e->pred_tx[3];
    m->last_meta_inputs[7] = e->pred_tx[4];
    m->last_meta_inputs[8] = e->pred_tx[5];
    m->last_meta_inputs[9] = e->pred_tx[6];
    m->last_meta_inputs[10] = e->pred_tx[10];
    m->last_meta_inputs[11] = e->pred_tx[11];
    m->last_meta_inputs[12] = e->pred_tx[12];
    m->last_meta_inputs[13] = e->pred_tx[13];
    m->last_meta_inputs[14] = e->pred_tx[14];
    m->last_meta_inputs[15] = e->pred_tx[15];

    int8_t meta_tx8[PAQ_NUM_INPUTS] __attribute__((aligned(16)));
    for (int i = 0; i < PAQ_NUM_INPUTS; i++) {
        int32_t q = m->last_meta_inputs[i] >> 4;
        if (q < -127) q = -127;
        if (q > 127) q = 127;
        meta_tx8[i] = (int8_t)q;
    }

    uint32_t meta_ctx = ((mbucket << 2) | (bpos >> 1)) & (PAQ_META_CTX - 1U);
    int16_t d_meta = mixer_layer_dot_relaxed(&m->meta, meta_ctx, m->last_meta_inputs, meta_tx8, &m->total_simd_dots);
    /* Blend meta-mixer with direct average of primary mixers */
    int32_t d_final = (d_meta * 3 + d_a + d_b + d_c) / 6;
    if (avg_gain > 70 && (d_final > 128 || d_final < -128)) {
        d_final += (d_final >> 4);
    }
    if (d_final < PAQ_STRETCH_MIN) d_final = PAQ_STRETCH_MIN;
    if (d_final > PAQ_STRETCH_MAX) d_final = PAQ_STRETCH_MAX;
    m->last_meta_d = (int16_t)d_final;

    uint32_t p_direct = paq_squash(&e->tables, d_final);

    /* Secondary Symbol Estimation (SSE): piecewise-linear 33-bin probability refinement */
    uint32_t sse_ctx = (((c1 >> 5) << 3) | bpos) & (PAQ_SSE_CTX - 1U);
    int32_t scaled = (d_final + 2048) * 32; /* [0 .. 4095 * 32] */
    uint32_t bin = (uint32_t)(scaled >> 12);
    if (bin >= PAQ_SSE_BINS - 1U) bin = PAQ_SSE_BINS - 2U;
    uint32_t frac = (uint32_t)(scaled & 4095); /* interpolation weight in [0..4095] */

    uint32_t p0 = m->sse[sse_ctx][bin] >> 20;
    uint32_t p1 = m->sse[sse_ctx][bin + 1U] >> 20;
    uint32_t p_sse = ((p0 * (4096U - frac)) + (p1 * frac)) >> 12;

    m->last_sse_ctx = sse_ctx;
    m->last_sse_bin = bin;
    m->last_sse_frac = frac;

    /* Final blended probability: 75% SSE + 25% direct squashed logistic output */
    uint32_t p_out = (p_sse * 3U + p_direct) >> 2;
    if (p_out < 1U) p_out = 1U;
    if (p_out > 4095U) p_out = 4095U;
    return p_out;
}

static inline void sse_update_cell(uint32_t *cell, const PaqTables *tbl, uint32_t y) {
    uint32_t entry = *cell;
    uint32_t n = entry & 1023U;
    uint32_t p = entry >> 10;
    if (n < 511U) n++;
    int32_t err = ((int32_t)y << 22) - (int32_t)p;
    int32_t delta = (int32_t)(((int64_t)err * (int64_t)tbl->dt[n]) >> 14);
    int32_t np = (int32_t)p + delta;
    if (np < 1024) np = 1024;
    if (np > ((4095 << 10) + 1023)) np = (4095 << 10) + 1023;
    *cell = ((uint32_t)np << 10) | n;
}

void paq_mixer_update(Paq8Engine *e, uint32_t y, uint32_t final_p) {
    NeuralMixer *m = &e->mixer;

    /* Train all 3 primary mixers using their individual logistic prediction errors */
    int32_t err_a = ((int32_t)y << 12) - (int32_t)paq_squash(&e->tables, m->layer_a.last_pred);
    int32_t err_b = ((int32_t)y << 12) - (int32_t)paq_squash(&e->tables, m->layer_b.last_pred);
    int32_t err_c = ((int32_t)y << 12) - (int32_t)paq_squash(&e->tables, m->layer_c.last_pred);
    int32_t err_meta = ((int32_t)y << 12) - (int32_t)final_p;

    mixer_layer_train_relaxed(&m->layer_a, e->pred_tx, err_a, 2);
    mixer_layer_train_relaxed(&m->layer_b, e->pred_tx, err_b, 2);
    mixer_layer_train_relaxed(&m->layer_c, e->pred_tx, err_c, 2);
    mixer_layer_train_relaxed(&m->meta, m->last_meta_inputs, err_meta, 3);

    /* Update adjacent SSE interpolation bin */
    uint32_t bin = m->last_sse_bin + (m->last_sse_frac >= 2048U ? 1U : 0U);
    if (bin >= PAQ_SSE_BINS) bin = PAQ_SSE_BINS - 1U;
    sse_update_cell(&m->sse[m->last_sse_ctx][bin], &e->tables, y);
}
