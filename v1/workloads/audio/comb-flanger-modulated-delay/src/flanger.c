#include "flanger.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static inline float clampf(float x, float lo, float hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

static inline float fast_tanhf(float x) {
    if (x > 4.0f) return 1.0f;
    if (x < -4.0f) return -1.0f;
    float x2 = x * x;
    return x * (27.0f + x2) / (27.0f + 9.0f * x2);
}

int flanger_init(StereoFlanger *f, const FlangerParams *params) {
    f->buf_l = (float *)glorp_calloc(DELAY_BUF_SIZE, sizeof(float));
    f->buf_r = (float *)glorp_calloc(DELAY_BUF_SIZE, sizeof(float));
    if (!f->buf_l || !f->buf_r) return -1;

    f->write_pos = 0;
    f->lfo_phase = 0.0;
    f->lfo_inc = (double)params->lfo_rate_hz / (double)params->sample_rate;
    f->dc_x_l = 0.0f;
    f->dc_y_l = 0.0f;
    f->dc_x_r = 0.0f;
    f->dc_y_r = 0.0f;
    f->params = *params;
    return 0;
}

float delay_read_linear(const float *buf, uint32_t write_pos, float delay_samples) {
    float d = clampf(delay_samples, 1.0f, (float)(DELAY_BUF_SIZE - 4u));
    uint32_t id = (uint32_t)d;
    float frac = d - (float)id;
    uint32_t idx0 = (write_pos - id) & DELAY_BUF_MASK;
    uint32_t idx1 = (write_pos - id - 1u) & DELAY_BUF_MASK;
    return buf[idx0] * (1.0f - frac) + buf[idx1] * frac;
}

float delay_read_hermite(const float *buf, uint32_t write_pos, float delay_samples) {
    float d = clampf(delay_samples, 2.0f, (float)(DELAY_BUF_SIZE - 4u));
    uint32_t id = (uint32_t)d;
    float t = d - (float)id;

    float ym1 = buf[(write_pos - id + 1u) & DELAY_BUF_MASK];
    float y0  = buf[(write_pos - id) & DELAY_BUF_MASK];
    float y1  = buf[(write_pos - id - 1u) & DELAY_BUF_MASK];
    float y2  = buf[(write_pos - id - 2u) & DELAY_BUF_MASK];

    float c0 = y0;
    float c1 = 0.5f * (y1 - ym1);
    float c2 = ym1 - 2.5f * y0 + 2.0f * y1 - 0.5f * y2;
    float c3 = 0.5f * (y2 - ym1) + 1.5f * (y0 - y1);
    return ((c3 * t + c2) * t + c1) * t + c0;
}

static inline float eval_lfo(double phase01, LfoShape shape) {
    double p = phase01 - floor(phase01);
    if (shape == LFO_SINE) {
        return 0.5f + 0.5f * (float)sin(2.0 * M_PI * p);
    }
    /* Triangle in [0, 1] */
    return (p < 0.5) ? (float)(2.0 * p) : (float)(2.0 * (1.0 - p));
}

void flanger_process_block(
    StereoFlanger *f,
    const float *in_l,
    const float *in_r,
    float *out_l,
    float *out_r,
    size_t num_frames
) {
    float ms_to_samp = f->params.sample_rate * 0.001f;
    float fb = clampf(f->params.feedback, -0.92f, 0.92f);
    float wet = clampf(f->params.wet_mix, 0.0f, 1.0f);
    float dry = 1.0f - 0.4f * wet;

    for (size_t n = 0; n < num_frames; n++) {
        float lfo_l = eval_lfo(f->lfo_phase, f->params.lfo_shape);
        float lfo_r = eval_lfo(f->lfo_phase + (double)f->params.stereo_phase, f->params.lfo_shape);

        float del_l = (f->params.base_delay_ms + f->params.mod_depth_ms * lfo_l) * ms_to_samp;
        float del_r = (f->params.base_delay_ms + f->params.mod_depth_ms * lfo_r) * ms_to_samp;

        float tap_l = (f->params.interp == INTERP_HERMITE)
            ? delay_read_hermite(f->buf_l, f->write_pos, del_l)
            : delay_read_linear(f->buf_l, f->write_pos, del_l);
        float tap_r = (f->params.interp == INTERP_HERMITE)
            ? delay_read_hermite(f->buf_r, f->write_pos, del_r)
            : delay_read_linear(f->buf_r, f->write_pos, del_r);

        /* Subtle DC blocker on feedback path */
        float dc_l = tap_l - f->dc_x_l + 0.995f * f->dc_y_l;
        f->dc_x_l = tap_l;
        f->dc_y_l = dc_l;

        float dc_r = tap_r - f->dc_x_r + 0.995f * f->dc_y_r;
        f->dc_x_r = tap_r;
        f->dc_y_r = dc_r;

        float xl = in_l[n];
        float xr = in_r[n];

        f->buf_l[f->write_pos] = xl + fb * fast_tanhf(dc_l);
        f->buf_r[f->write_pos] = xr + fb * fast_tanhf(dc_r);

        out_l[n] = dry * xl + wet * tap_l;
        out_r[n] = dry * xr + wet * tap_r;

        f->write_pos = (f->write_pos + 1u) & DELAY_BUF_MASK;
        f->lfo_phase += f->lfo_inc;
        if (f->lfo_phase >= 1.0) f->lfo_phase -= 1.0;
    }
}
