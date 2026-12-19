module cytomic_svf;

import dsp_math;

enum SvfMode : char {
    LOWPASS,
    BANDPASS,
    HIGHPASS,
    NOTCH,
    PEAK,
    ALLPASS,
    BELL,
    LOW_SHELF,
    HIGH_SHELF,
}

struct CytomicSvf {
    float g;
    float k;
    float a1;
    float a2;
    float a3;
    float m0;
    float m1;
    float m2;
    float ic1eq;
    float ic2eq;
}

fn void svf_reset(CytomicSvf* s) {
    s.ic1eq = 0.0f;
    s.ic2eq = 0.0f;
}

fn void svf_set_params(CytomicSvf* s, SvfMode mode, float cutoff_hz, float q, float gain_db, float sample_rate) {
    float fc = dsp_math::clampf(cutoff_hz, 15.0f, sample_rate * 0.47f);
    float q_safe = q < 0.05f ? 0.05f : q;

    double g = dsp_math::dtan(dsp_math::PI * (double)fc / (double)sample_rate);
    double k = 1.0 / (double)q_safe;
    double amp = dsp_math::dpow10((double)gain_db / 40.0);

    double m0 = 0.0;
    double m1 = 0.0;
    double m2 = 0.0;

    switch (mode) {
        case SvfMode.LOWPASS:
            m0 = 0.0; m1 = 0.0; m2 = 1.0;
        case SvfMode.BANDPASS:
            m0 = 0.0; m1 = 1.0; m2 = 0.0;
        case SvfMode.HIGHPASS:
            m0 = 1.0; m1 = -k; m2 = -1.0;
        case SvfMode.NOTCH:
            m0 = 1.0; m1 = -k; m2 = 0.0;
        case SvfMode.PEAK:
            m0 = 1.0; m1 = -k; m2 = -2.0;
        case SvfMode.ALLPASS:
            m0 = 1.0; m1 = -2.0 * k; m2 = 0.0;
        case SvfMode.BELL:
            k = 1.0 / ((double)q_safe * amp);
            m0 = 1.0; m1 = k * (amp * amp - 1.0); m2 = 0.0;
        case SvfMode.LOW_SHELF:
            g /= dsp_math::dsqrt(amp);
            m0 = 1.0; m1 = k * (amp - 1.0); m2 = amp * amp - 1.0;
        case SvfMode.HIGH_SHELF:
            g *= dsp_math::dsqrt(amp);
            m0 = amp * amp; m1 = k * (1.0 - amp) * amp; m2 = 1.0 - amp * amp;
    }

    double a1 = 1.0 / (1.0 + g * (g + k));
    double a2 = g * a1;
    double a3 = g * a2;

    s.g = (float)g;
    s.k = (float)k;
    s.a1 = (float)a1;
    s.a2 = (float)a2;
    s.a3 = (float)a3;
    s.m0 = (float)m0;
    s.m1 = (float)m1;
    s.m2 = (float)m2;
}

fn void svf_tick_outputs(CytomicSvf* s, float v0, float* out_lp, float* out_bp, float* out_hp) {
    float v3 = v0 - s.ic2eq;
    float v1 = s.a1 * s.ic1eq + s.a2 * v3;
    float v2 = s.ic2eq + s.a2 * s.ic1eq + s.a3 * v3;
    s.ic1eq = 2.0f * v1 - s.ic1eq;
    s.ic2eq = 2.0f * v2 - s.ic2eq;

    *out_lp = v2;
    *out_bp = v1;
    *out_hp = v0 - s.k * v1 - v2;
}

fn float svf_process_sample(CytomicSvf* s, float v0) {
    float v3 = v0 - s.ic2eq;
    float v1 = s.a1 * s.ic1eq + s.a2 * v3;
    float v2 = s.ic2eq + s.a2 * s.ic1eq + s.a3 * v3;
    s.ic1eq = 2.0f * v1 - s.ic1eq;
    s.ic2eq = 2.0f * v2 - s.ic2eq;
    return s.m0 * v0 + s.m1 * v1 + s.m2 * v2;
}
