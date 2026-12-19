module bh_lobe;

import types;

extern (C) {
    float rt_sinf(float x);
    float rt_cosf(float x);
    float rt_fabsf(float x);
    void rt_sincosf(float x, float* s_out, float* c_out);
    void rt_bh_splat_4x(float* dst_re, float* dst_im, const(float)* w4, float amp_re, float amp_im);
    void rt_ola_accum(float* ola, const(float)* time_buf, const(float)* synth_win, size_t n);
}

private enum float PI = 3.14159265358979323846f;

private float dirichletSinc(float x) {
    if (rt_fabsf(x) < 1e-5f) {
        float px = PI * x;
        return 1.0f - px * px / 6.0f;
    }
    float px = PI * x;
    return rt_sinf(px) / px;
}

/*
 * Exact 4-term Blackman-Harris Fourier mainlobe kernel W_BH(delta_bin)
 * scaled by FFT_SIZE / 2 for real-valued synthesis normalization.
 */
void initBlackmanHarrisLUT(ref SynthWorkspace ws) {
    enum float A0 = 0.35875f;
    enum float A1 = 0.48829f;
    enum float A2 = 0.14128f;
    enum float A3 = 0.01168f;

    for (int idx = 0; idx < LUT_ENTRIES; idx++) {
        float d = (cast(float)idx / cast(float)LUT_SUB) - cast(float)LOBE_RADIUS - 0.5f;
        /* Actually map [0 .. LOBE_TAPS*LUT_SUB] -> [-4.5 .. +4.5] */
        float val = A0 * dirichletSinc(d)
                  - 0.5f * A1 * (dirichletSinc(d - 1.0f) + dirichletSinc(d + 1.0f))
                  + 0.5f * A2 * (dirichletSinc(d - 2.0f) + dirichletSinc(d + 2.0f))
                  - 0.5f * A3 * (dirichletSinc(d - 3.0f) + dirichletSinc(d + 3.0f));
        ws.bh_lobe_lut[idx] = val * (cast(float)FFT_SIZE * 0.5f);
    }

    /* Inverse Blackman-Harris * Hann synthesis window for smooth 4x OLA (hop=512, N=2048) */
    for (size_t n = 0; n < FFT_SIZE; n++) {
        float phi = (2.0f * PI * cast(float)n) / cast(float)(FFT_SIZE - 1);
        float bh = A0
                 - A1 * rt_cosf(phi)
                 + A2 * rt_cosf(2.0f * phi)
                 - A3 * rt_cosf(3.0f * phi);
        float hann = 0.5f * (1.0f - rt_cosf(phi));
        /* Regularized division avoids edge blow-up at n=0, N-1 while preserving flat OLA sum */
        float denom = (bh > 0.002f) ? bh : 0.002f;
        ws.synth_win[n] = (hann * 0.5f) / denom;
    }
}

/*
 * Splat a single partial at fractional bin position `bin` into the 2048-pt complex spectrum
 * using the 9-tap Blackman-Harris spectral lobe + Wasm 3.0 relaxed-simd FMA splatting.
 */
void splatPartial(ref SynthWorkspace ws, float bin, float amp, float phase) {
    if (bin <= 5.0f || bin >= cast(float)(HALF_FFT - 6) || amp < 1e-6f) {
        return;
    }

    int center = cast(int)(bin + 0.5f);
    float frac = bin - cast(float)center; /* in [-0.5, +0.5] */

    float s_ph = 0.0f;
    float c_ph = 0.0f;
    rt_sincosf(phase, &s_ph, &c_ph);
    float amp_re = amp * c_ph;
    float amp_im = amp * s_ph;

    float[8] w8 = void;
    for (int k = 0; k < 8; k++) {
        int off = k - LOBE_RADIUS; /* -4 .. +3 */
        float delta = cast(float)off - frac; /* in [-4.5, +3.5] */
        float pos = (delta + cast(float)LOBE_RADIUS + 0.5f) * cast(float)LUT_SUB;
        int ip = cast(int)pos;
        if (ip < 0) ip = 0;
        if (ip >= LUT_ENTRIES - 1) ip = LUT_ENTRIES - 2;
        float t = pos - cast(float)ip;
        w8[k] = ws.bh_lobe_lut[ip] * (1.0f - t) + ws.bh_lobe_lut[ip + 1] * t;
    }

    /* Splat positive frequency bins [center-4 .. center+3] in two 4-lane relaxed-simd ops */
    int base_bin = center - LOBE_RADIUS;
    rt_bh_splat_4x(&ws.spec_re[base_bin], &ws.spec_im[base_bin], &w8[0], amp_re, amp_im);
    rt_bh_splat_4x(&ws.spec_re[base_bin + 4], &ws.spec_im[base_bin + 4], &w8[4], amp_re, amp_im);

    /* 9th tap (off = +4) */
    {
        float delta = 4.0f - frac;
        float pos = (delta + cast(float)LOBE_RADIUS + 0.5f) * cast(float)LUT_SUB;
        int ip = cast(int)pos;
        if (ip < 0) ip = 0;
        if (ip >= LUT_ENTRIES - 1) ip = LUT_ENTRIES - 2;
        float t = pos - cast(float)ip;
        float w_last = ws.bh_lobe_lut[ip] * (1.0f - t) + ws.bh_lobe_lut[ip + 1] * t;
        ws.spec_re[center + 4] += w_last * amp_re;
        ws.spec_im[center + 4] += w_last * amp_im;

        /* Mirror conjugate into negative frequencies [FFT_SIZE - bin] for real IFFT output */
        for (int k = 0; k < 8; k++) {
            int neg_b = cast(int)FFT_SIZE - (base_bin + k);
            ws.spec_re[neg_b] += w8[k] * amp_re;
            ws.spec_im[neg_b] -= w8[k] * amp_im;
        }
        int neg_last = cast(int)FFT_SIZE - (center + 4);
        ws.spec_re[neg_last] += w_last * amp_re;
        ws.spec_im[neg_last] -= w_last * amp_im;
    }
}
