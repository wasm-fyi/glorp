#include "lpc_vocoder.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

void vocoder_init(LpcVocoder *v) {
    memset(v, 0, sizeof(*v));
    v->noise_state = 0xACE13579U;
    float two_pi = 2.0f * (float)M_PI;
    for (int i = 0; i < FRAME_LEN; i++) {
        v->hamming[i] = 0.54f - 0.46f * cosf(two_pi * (float)i / (float)(FRAME_LEN - 1));
    }
    /* 60 Hz Gaussian lag window for spectral smoothing */
    float w0 = two_pi * 60.0f / VOC_SR;
    v->lag_win[0] = 1.0002f;
    for (int lag = 1; lag <= LPC_ORDER; lag++) {
        float x = w0 * (float)lag;
        v->lag_win[lag] = expf(-0.5f * x * x);
    }
}

static inline float hsum_f32x4(v128_t v) {
    float tmp[4];
    wasm_v128_store(tmp, v);
    return (tmp[0] + tmp[1]) + (tmp[2] + tmp[3]);
}

bool lpc_analyze_frame(LpcVocoder *v, const float *frame_pcm, LpcFrameParams *out) {
    float pre[FRAME_LEN + 8];
    float win[FRAME_LEN + 8];
    memset(pre, 0, sizeof(pre));
    memset(win, 0, sizeof(win));

    /* Pre-emphasis (1 - 0.97 z^-1) */
    float prev = v->preemph_mem;
    for (int i = 0; i < FRAME_LEN; i++) {
        float x = frame_pcm[i];
        pre[i] = x - 0.97f * prev;
        prev = x;
    }
    v->preemph_mem = frame_pcm[HOP_LEN - 1];

    /* SIMD128 Hamming windowing */
    for (int i = 0; i < FRAME_LEN; i += 4) {
        v128_t vx = wasm_v128_load(pre + i);
        v128_t vw = wasm_v128_load(v->hamming + i);
        wasm_v128_store(win + i, wasm_f32x4_mul(vx, vw));
    }

    /* SIMD128 Autocorrelation R[0..LPC_ORDER] */
    float r[LPC_ORDER + 1];
    for (int lag = 0; lag <= LPC_ORDER; lag++) {
        v128_t acc = wasm_f32x4_splat(0.0f);
        int limit = FRAME_LEN - lag;
        int i = 0;
        for (; i + 4 <= limit; i += 4) {
            v128_t a = wasm_v128_load(win + i);
            v128_t b = wasm_v128_load(win + i + lag);
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(a, b));
        }
        float sum = hsum_f32x4(acc);
        for (; i < limit; i++) {
            sum += win[i] * win[i + lag];
        }
        r[lag] = sum * v->lag_win[lag];
    }

    memset(out, 0, sizeof(*out));
    if (r[0] <= 1e-7f) {
        out->pred_error = 1e-7f;
        return true;
    }

    /* O(p^2) Levinson-Durbin recursion */
    float a_prev[LPC_ORDER + 1];
    float a_curr[LPC_ORDER + 1];
    memset(a_prev, 0, sizeof(a_prev));
    memset(a_curr, 0, sizeof(a_curr));

    float err = r[0];
    for (int m = 1; m <= LPC_ORDER; m++) {
        float num = r[m];
        for (int j = 1; j < m; j++) {
            num -= a_prev[j] * r[m - j];
        }
        float km = num / err;
        /* Stability guard: Schur-Cohn reflection coefficients must satisfy |k_m| < 1 */
        if (km >= 0.999f) km = 0.999f;
        if (km <= -0.999f) km = -0.999f;

        out->k[m] = km;
        a_curr[m] = km;
        for (int j = 1; j < m; j++) {
            a_curr[j] = a_prev[j] - km * a_prev[m - j];
        }
        err *= (1.0f - km * km);
        if (err <= 1e-8f) err = 1e-8f;
        for (int j = 1; j <= m; j++) {
            a_prev[j] = a_curr[j];
        }
    }

    for (int j = 1; j <= LPC_ORDER; j++) {
        out->a[j] = a_curr[j];
        if (fabsf(out->k[j]) >= 1.0f) {
            return false;
        }
    }
    out->pred_error = err;
    out->pred_gain_db = 10.0f * logf(r[0] / err) / logf(10.0f);

    /* Pitch / voicing detection via inverse-filtered residual autocorrelation (lags 32..160) */
    float res[FRAME_LEN + 8];
    memset(res, 0, sizeof(res));
    for (int n = LPC_ORDER; n < FRAME_LEN; n++) {
        float pred = 0.0f;
        for (int j = 1; j <= LPC_ORDER; j++) {
            pred += out->a[j] * pre[n - j];
        }
        res[n] = pre[n] - pred;
    }

    /* Residual zero-lag energy */
    v128_t e0_acc = wasm_f32x4_splat(0.0f);
    for (int n = LPC_ORDER; n < FRAME_LEN; n += 4) {
        v128_t rv = wasm_v128_load(res + n);
        e0_acc = wasm_f32x4_add(e0_acc, wasm_f32x4_mul(rv, rv));
    }
    float res_e0 = hsum_f32x4(e0_acc) + 1e-9f;

    int best_lag = 0;
    float best_norm = 0.0f;
    for (int lag = 32; lag <= 156; lag++) {
        v128_t acc = wasm_f32x4_splat(0.0f);
        int limit = FRAME_LEN - lag;
        int n = LPC_ORDER;
        for (; n + 4 <= limit; n += 4) {
            v128_t a = wasm_v128_load(res + n);
            v128_t b = wasm_v128_load(res + n + lag);
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(a, b));
        }
        float sum = hsum_f32x4(acc);
        for (; n < limit; n++) {
            sum += res[n] * res[n + lag];
        }
        float norm = sum / res_e0;
        if (norm > best_norm) {
            best_norm = norm;
            best_lag = lag;
        }
    }

    out->voicing_strength = best_norm;
    out->pitch_lag = (best_norm > 0.28f) ? best_lag : 0;
    return true;
}

static inline float next_white_noise(LpcVocoder *v) {
    uint32_t x = v->noise_state;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    v->noise_state = x;
    return ((float)(int32_t)(x >> 16) / 32768.0f) - 1.0f;
}

/* 12-stage all-pole Schur-lattice synthesis filter + de-emphasis */
void lpc_synthesize_lattice(LpcVocoder *v, const LpcFrameParams *params, float *out_pcm, int hop_len) {
    float gain = sqrtf(params->pred_error / (float)FRAME_LEN);

    for (int n = 0; n < hop_len; n++) {
        float exc = 0.0f;
        if (params->pitch_lag > 0) {
            v->exc_phase += 1.0f;
            if (v->exc_phase >= (float)params->pitch_lag) {
                v->exc_phase -= (float)params->pitch_lag;
                exc = sqrtf((float)params->pitch_lag) * 0.85f;
            }
            exc += 0.08f * next_white_noise(v);
        } else {
            exc = 0.65f * next_white_noise(v);
        }
        exc *= gain;

        /* All-pole lattice recursion: f_{m-1} = f_m + k_m * b_{m-1}, b_m = b_{m-1} - k_m * f_{m-1} */
        float f = exc;
        for (int m = LPC_ORDER; m >= 1; m--) {
            float km = params->k[m];
            float b_prev = v->lattice_b[m - 1];
            f = f + km * b_prev;
            v->lattice_b[m] = b_prev - km * f;
        }
        v->lattice_b[0] = f;

        /* De-emphasis 1 / (1 - 0.97 z^-1) */
        float y = f + 0.97f * v->deemph_mem;
        v->deemph_mem = y;
        out_pcm[n] = y;
    }
}
