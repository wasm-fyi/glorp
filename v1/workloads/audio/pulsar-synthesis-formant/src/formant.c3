module formant;

import lut;
import pulsar;

struct VowelPreset
{
    float f1;
    float f2;
    float f3;
    float a1;
    float a2;
    float a3;
}

struct FormantSynth
{
    pulsar::PulsarVoice v1;
    pulsar::PulsarVoice v2;
    pulsar::PulsarVoice v3;
    float dc_x1;
    float dc_y1;
}

const VowelPreset[5] VOWELS = {
    { 730.0f, 1090.0f, 2440.0f, 0.55f, 0.35f, 0.15f }, // /a/
    { 530.0f, 1840.0f, 2480.0f, 0.50f, 0.38f, 0.18f }, // /e/
    { 270.0f, 2290.0f, 3010.0f, 0.52f, 0.32f, 0.20f }, // /i/
    { 570.0f,  840.0f, 2410.0f, 0.58f, 0.32f, 0.12f }, // /o/
    { 300.0f,  870.0f, 2240.0f, 0.62f, 0.28f, 0.10f }, // /u/
};

fn void init_synth(FormantSynth* s, float sr)
{
    pulsar::init_voice(&s.v1, sr);
    pulsar::init_voice(&s.v2, sr);
    pulsar::init_voice(&s.v3, sr);
    s.v1.p_shape = lut::PulsaretShape.SINE_HANN;
    s.v1.w_shape = lut::WindowShape.RAISED_COS;
    s.v2.p_shape = lut::PulsaretShape.GAUSS_COS;
    s.v2.w_shape = lut::WindowShape.BLACKMAN;
    s.v3.p_shape = lut::PulsaretShape.SINC_HARMONIC;
    s.v3.w_shape = lut::WindowShape.EXP_DECAY;
    s.dc_x1 = 0.0f;
    s.dc_y1 = 0.0f;
}

fn float lerp(float a, float b, float t) @inline
{
    return a + (b - a) * t;
}

fn float soft_clip(float x) @inline
{
    // Fast cubic soft-saturator: x - x^3/3 on [-1,1], clamped outside
    float c = lut::clampf(x, -1.5f, 1.5f);
    if (c > 1.0f) return 0.6666667f;
    if (c < -1.0f) return -0.6666667f;
    return c - (c * c * c) * 0.3333333f;
}

fn void render_block(
    FormantSynth* s,
    lut::LutBank* bank,
    float fund_hz,
    float vowel_pos,
    float* out_buf,
    usz n_frames,
    uint* out_zcr,
    float* out_rms,
    float* out_peak
)
{
    float vp = lut::clampf(vowel_pos, 0.0f, 3.9999f);
    usz idx0 = (usz)vp;
    usz idx1 = idx0 + 1;
    if (idx1 > 4) idx1 = 4;
    float frac = vp - (float)idx0;

    VowelPreset p0 = VOWELS[idx0];
    VowelPreset p1 = VOWELS[idx1];

    float f1 = lerp(p0.f1, p1.f1, frac);
    float f2 = lerp(p0.f2, p1.f2, frac);
    float f3 = lerp(p0.f3, p1.f3, frac);
    float a1 = lerp(p0.a1, p1.a1, frac);
    float a2 = lerp(p0.a2, p1.a2, frac);
    float a3 = lerp(p0.a3, p1.a3, frac);

    pulsar::set_params(&s.v1, fund_hz, f1);
    pulsar::set_params(&s.v2, fund_hz, f2);
    pulsar::set_params(&s.v3, fund_hz, f3);

    float sum_sq = 0.0f;
    float peak = 0.0f;
    uint zcr = 0;
    float prev = 0.0f;

    for (usz i = 0; i < n_frames; i++)
    {
        float raw = a1 * pulsar::step_raw(&s.v1, bank)
                  + a2 * pulsar::step_raw(&s.v2, bank)
                  + a3 * pulsar::step_raw(&s.v3, bank);

        float dc_out = raw - s.dc_x1 + 0.995f * s.dc_y1;
        s.dc_x1 = raw;
        s.dc_y1 = dc_out;

        float y = soft_clip(dc_out * 1.4f);
        out_buf[i] = y;

        sum_sq += y * y;
        float ay = lut::fabsf_c3(y);
        if (ay > peak) peak = ay;
        if (i > 0 && ((prev >= 0.0f && y < 0.0f) || (prev < 0.0f && y >= 0.0f)))
        {
            zcr++;
        }
        prev = y;
    }

    *out_zcr = zcr;
    *out_rms = sum_sq / (float)n_frames;
    *out_peak = peak;
}
