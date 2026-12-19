#include "shaper.h"
#include <math.h>

static inline float clampf(float x, float lo, float hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

static inline float tau_to_coeff(float tau_sec, float sr) {
    if (tau_sec <= 0.0f) return 0.0f;
    return expf(-1.0f / (tau_sec * sr));
}

static inline float soft_clip(float x, uint32_t *clip_cnt) {
    float ax = fabsf(x);
    if (ax <= 0.85f) return x;
    (*clip_cnt)++;
    /* Rational soft-knee limiter approaching +-0.98 asymptote */
    float excess = ax - 0.85f;
    float shaped = 0.85f + (0.13f * excess) / (0.13f + excess);
    return (x >= 0.0f) ? shaped : -shaped;
}

void shaper_init(TransientShaper *ts, float sample_rate) {
    ts->sample_rate = sample_rate;
    ts->fast_attack_coeff  = tau_to_coeff(0.0005f, sample_rate); /* 0.5 ms */
    ts->fast_release_coeff = tau_to_coeff(0.0080f, sample_rate); /* 8 ms */
    ts->slow_attack_coeff  = tau_to_coeff(0.0080f, sample_rate); /* 8 ms */
    ts->slow_release_coeff = tau_to_coeff(0.1800f, sample_rate); /* 180 ms */
    ts->attack_amt = 0.0f;
    ts->sustain_amt = 0.0f;
    ts->output_trim = 1.0f;
    shaper_reset(ts);
}

void shaper_reset(TransientShaper *ts) {
    ts->env_fast = 0.0f;
    ts->env_slow = 0.0f;
    ts->gain_smooth = 1.0f;
    ts->clip_events = 0u;
    ts->max_attack_diff = 0.0f;
    ts->max_sustain_diff = 0.0f;
}

void shaper_set_params(TransientShaper *ts, float attack_amt, float sustain_amt, float output_trim) {
    ts->attack_amt = clampf(attack_amt, -1.0f, 1.0f);
    ts->sustain_amt = clampf(sustain_amt, -1.0f, 1.0f);
    ts->output_trim = clampf(output_trim, 0.25f, 2.0f);
}

void shaper_process_block(TransientShaper *ts, float *left, float *right, size_t n_frames) {
    const float fa = ts->fast_attack_coeff;
    const float fr = ts->fast_release_coeff;
    const float sa = ts->slow_attack_coeff;
    const float sr = ts->slow_release_coeff;

    for (size_t i = 0; i < n_frames; i++) {
        float l = left[i];
        float r = right[i];
        float al = fabsf(l);
        float ar = fabsf(r);
        float det = (al > ar) ? al : ar;

        /* Dual-speed asymmetric peak followers */
        float c_fast = (det > ts->env_fast) ? fa : fr;
        ts->env_fast = c_fast * ts->env_fast + (1.0f - c_fast) * det;

        float c_slow = (det > ts->env_slow) ? sa : sr;
        ts->env_slow = c_slow * ts->env_slow + (1.0f - c_slow) * det;

        /* Differential transient (fast > slow) and sustain (slow > fast) */
        float diff = ts->env_fast - ts->env_slow;
        float att_env = (diff > 0.0f) ? diff : 0.0f;
        float sus_env = (diff < 0.0f) ? -diff : 0.0f;

        if (att_env > ts->max_attack_diff) ts->max_attack_diff = att_env;
        if (sus_env > ts->max_sustain_diff) ts->max_sustain_diff = sus_env;

        /* Normalize differential control signal and map to dB gain */
        float norm_denom = ts->env_fast + ts->env_slow + 0.02f;
        float att_ctrl = att_env / norm_denom;
        float sus_ctrl = sus_env / norm_denom;

        float gain_db = ts->attack_amt * att_ctrl * 16.0f + ts->sustain_amt * sus_ctrl * 14.0f;
        gain_db = clampf(gain_db, -18.0f, 18.0f);

        /* 10^(dB/20) = exp(dB * ln(10)/20) */
        float target_gain = expf(gain_db * 0.11512925f) * ts->output_trim;
        ts->gain_smooth = 0.88f * ts->gain_smooth + 0.12f * target_gain;

        left[i]  = soft_clip(l * ts->gain_smooth, &ts->clip_events);
        right[i] = soft_clip(r * ts->gain_smooth, &ts->clip_events);
    }
}
