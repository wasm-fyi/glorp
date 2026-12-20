module phaser;

import dsp_math;

extern(C) @nogc nothrow:

enum uint PHASER_STAGES = 6;

struct AllPassStage {
    float a;
    float z1;
}

struct QuadLFO {
    double cos_val;
    double sin_val;
    double cos_step;
    double sin_step;
    uint renorm_counter;
}

struct PhaserParams {
    float sample_rate;
    float lfo_rate_hz;
    float min_freq_hz;
    float max_freq_hz;
    float feedback;
    float wet_mix;
    float stereo_spread;
}

struct StereoPhaser {
    AllPassStage[PHASER_STAGES] left_stages;
    AllPassStage[PHASER_STAGES] right_stages;
    QuadLFO lfo;
    float fb_left;
    float fb_right;
    PhaserParams params;
}

float allpass_coeff(float cutoff_hz, float sample_rate) {
    float nyquist_limit = sample_rate * 0.45f;
    float fc = dsp_clampf(cutoff_hz, 20.0f, nyquist_limit);
    double t = dsp_tan(PI * cast(double)fc / cast(double)sample_rate);
    double a = (t - 1.0) / (t + 1.0);
    return cast(float)a;
}

float allpass_process(AllPassStage* st, float x) {
    float y = st.a * x + st.z1;
    st.z1 = x - st.a * y;
    return y;
}

void lfo_init(QuadLFO* lfo, float rate_hz, float sample_rate, double initial_phase) {
    double w = TWO_PI * cast(double)rate_hz / cast(double)sample_rate;
    lfo.cos_val = dsp_cos(initial_phase);
    lfo.sin_val = dsp_sin(initial_phase);
    lfo.cos_step = dsp_cos(w);
    lfo.sin_step = dsp_sin(w);
    lfo.renorm_counter = 0;
}

void lfo_tick(QuadLFO* lfo) {
    double c = lfo.cos_val * lfo.cos_step - lfo.sin_val * lfo.sin_step;
    double s = lfo.sin_val * lfo.cos_step + lfo.cos_val * lfo.sin_step;
    lfo.renorm_counter++;
    if ((lfo.renorm_counter & 63u) == 0u) {
        double r2 = c * c + s * s;
        double inv = 1.5 - 0.5 * r2;
        c *= inv;
        s *= inv;
    }
    lfo.cos_val = c;
    lfo.sin_val = s;
}

void phaser_init(StereoPhaser* p, const PhaserParams* params, double initial_phase) {
    p.params = *params;
    p.fb_left = 0.0f;
    p.fb_right = 0.0f;
    float init_a = allpass_coeff(params.min_freq_hz, params.sample_rate);
    for (uint i = 0; i < PHASER_STAGES; i++) {
        p.left_stages[i].a = init_a;
        p.left_stages[i].z1 = 0.0f;
        p.right_stages[i].a = init_a;
        p.right_stages[i].z1 = 0.0f;
    }
    lfo_init(&p.lfo, params.lfo_rate_hz, params.sample_rate, initial_phase);
}

private float sweep_freq(float min_hz, float max_hz, float lfo_norm) {
    // Exponential sweep in [min_hz, max_hz] for lfo_norm in [-1, 1]
    double u = 0.5 * (cast(double)lfo_norm + 1.0);
    if (u < 0.0) u = 0.0;
    if (u > 1.0) u = 1.0;
    double ratio = cast(double)max_hz / cast(double)min_hz;
    // ratio is bounded (~2..30), approximate exp(u * ln(ratio)) via log-free Taylor/power
    // Compute ln(ratio) via binary search or fast log
    double y = (ratio - 1.0) / (ratio + 1.0);
    double y2 = y * y;
    double ln_r = 2.0 * y * (1.0 + y2 * (1.0 / 3.0 + y2 * (1.0 / 5.0 + y2 * (1.0 / 7.0 + y2 / 9.0))));
    // Better accuracy for larger ratios using range reduction by 2
    double r_copy = ratio;
    int e = 0;
    while (r_copy > 1.41421356237) { r_copy *= 0.5; e++; }
    while (r_copy < 0.70710678118) { r_copy *= 2.0; e--; }
    double t = (r_copy - 1.0) / (r_copy + 1.0);
    double t2 = t * t;
    double ln_m = 2.0 * t * (1.0 + t2 * (1.0 / 3.0 + t2 * (1.0 / 5.0 + t2 * (1.0 / 7.0 + t2 / 9.0))));
    ln_r = ln_m + cast(double)e * LN2;
    return cast(float)(cast(double)min_hz * dsp_exp(u * ln_r));
}

void phaser_process_block(
    StereoPhaser* p,
    const float* in_l,
    const float* in_r,
    float* out_l,
    float* out_r,
    uint num_frames
) {
    float fb = dsp_clampf(p.params.feedback, -0.92f, 0.92f);
    float wet = dsp_clampf(p.params.wet_mix, 0.0f, 1.0f);
    float dry = 1.0f - 0.5f * wet;
    float spread = dsp_clampf(p.params.stereo_spread, 0.0f, 1.0f);

    for (uint n = 0; n < num_frames; n++) {
        float lfo_l = cast(float)p.lfo.sin_val;
        float lfo_r = cast(float)(p.lfo.sin_val * (1.0 - spread) + p.lfo.cos_val * spread);

        float fc_l = sweep_freq(p.params.min_freq_hz, p.params.max_freq_hz, lfo_l);
        float fc_r = sweep_freq(p.params.min_freq_hz, p.params.max_freq_hz, lfo_r);

        float a_l = allpass_coeff(fc_l, p.params.sample_rate);
        float a_r = allpass_coeff(fc_r, p.params.sample_rate);

        float xl = in_l[n];
        float xr = in_r[n];

        float sig_l = xl + fb * dsp_tanhf(p.fb_left);
        float sig_r = xr + fb * dsp_tanhf(p.fb_right);

        for (uint s = 0; s < PHASER_STAGES; s++) {
            // Slight stagger per stage (0.94..1.06) spreads notch comb organically
            float stagger = 1.0f + (cast(float)s - 2.5f) * 0.02f;
            p.left_stages[s].a = dsp_clampf(a_l * stagger, -0.995f, 0.995f);
            p.right_stages[s].a = dsp_clampf(a_r * stagger, -0.995f, 0.995f);
            sig_l = allpass_process(&p.left_stages[s], sig_l);
            sig_r = allpass_process(&p.right_stages[s], sig_r);
        }

        p.fb_left = sig_l;
        p.fb_right = sig_r;

        out_l[n] = dry * xl + wet * sig_l;
        out_r[n] = dry * xr + wet * sig_r;

        lfo_tick(&p.lfo);
    }
}
