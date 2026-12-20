module main;

import dsp_math;
import cytomic_svf;

const uint BLOCK_FRAMES = 2048;
float[BLOCK_FRAMES] g_input;

fn ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (ulong)((v >> s) & 0xFF);
        h *= 1099511628211;
    }
    return h;
}

fn uint quantize_sample(float x) {
    float c = dsp_math::clampf(x, -8.0f, 8.0f);
    return (uint)((int)(c * 2097152.0f));
}

fn bool verify_zdf_svf_identities() {
    float fs = 48000.0f;
    CytomicSvf svf;
    cytomic_svf::svf_reset(&svf);
    cytomic_svf::svf_set_params(&svf, SvfMode.LOWPASS, 1500.0f, 3.5f, 0.0f, fs);

    // 1. Complementary ZDF node sum: lp + k*bp + hp == v0 at every sample
    for (uint n = 0; n < 512; n++) {
        float x = (float)dsp_math::dsin(dsp_math::TWO_PI * 730.0 * (double)n / (double)fs);
        float lp = 0.0f;
        float bp = 0.0f;
        float hp = 0.0f;
        cytomic_svf::svf_tick_outputs(&svf, x, &lp, &bp, &hp);
        float recon = lp + svf.k * bp + hp;
        if (dsp_math::fabsf(recon - x) > 1e-4f) return false;
    }

    // 2. High-Q rapid audio-rate FM modulation must remain strictly bounded (ZDF stability!)
    cytomic_svf::svf_reset(&svf);
    for (uint n = 0; n < 2048; n++) {
        double t = (double)n / (double)fs;
        float mod_fc = 2400.0f + 2200.0f * (float)dsp_math::dsin(dsp_math::TWO_PI * 310.0 * t);
        cytomic_svf::svf_set_params(&svf, SvfMode.BANDPASS, mod_fc, 12.0f, 0.0f, fs);
        float x = (float)dsp_math::dsin(dsp_math::TWO_PI * 440.0 * t);
        float y = cytomic_svf::svf_process_sample(&svf, x);
        if (dsp_math::fabsf(y) > 25.0f) return false;
    }

    // 3. Notch at 1000 Hz strongly rejects 1000 Hz sine in steady state
    cytomic_svf::svf_reset(&svf);
    cytomic_svf::svf_set_params(&svf, SvfMode.NOTCH, 1000.0f, 2.0f, 0.0f, fs);
    double notch_e = 0.0;
    for (uint n = 0; n < 1024; n++) {
        float x = (float)dsp_math::dsin(dsp_math::TWO_PI * 1000.0 * (double)n / (double)fs);
        float y = cytomic_svf::svf_process_sample(&svf, x);
        if (n >= 512) notch_e += (double)y * (double)y;
    }
    if (notch_e > 0.05) return false;

    return true;
}

fn void synth_saw_chord(uint seed, float fs) {
    float base = 65.41f * (1.0f + 0.08f * (float)seed);
    for (uint n = 0; n < BLOCK_FRAMES; n++) {
        double t = (double)n / (double)fs;
        float env = (float)dsp_math::dexp(-1.8 * t);
        float s = 0.0f;
        for (uint h = 1; h <= 8; h++) {
            s += (float)dsp_math::dsin(dsp_math::TWO_PI * (double)(base * (float)h) * t) / (float)h;
        }
        s += 0.35f * (float)dsp_math::dsin(dsp_math::TWO_PI * (double)(base * 1.498f) * t);
        g_input[n] = 0.45f * s * env;
    }
}

fn uint benchmark() @export("benchmark") {
    if (!verify_zdf_svf_identities()) return 0xDEAD0001;

    SvfMode[9] modes = {
        SvfMode.LOWPASS,
        SvfMode.BANDPASS,
        SvfMode.HIGHPASS,
        SvfMode.NOTCH,
        SvfMode.PEAK,
        SvfMode.ALLPASS,
        SvfMode.BELL,
        SvfMode.LOW_SHELF,
        SvfMode.HIGH_SHELF,
    };

    float fs = 48000.0f;
    ulong checksum = 14695981039346656037;
    CytomicSvf svf;

    for (uint m = 0; m < 9; m++) {
        synth_saw_chord(m, fs);
        cytomic_svf::svf_reset(&svf);

        float gain_db = (m == 6) ? 6.0f : ((m == 7) ? -4.5f : 5.0f);
        float base_q = 0.85f + 0.65f * (float)(m & 3);

        for (uint n = 0; n < BLOCK_FRAMES; n++) {
            // Audio-rate LFO + exponential envelope cutoff modulation
            double t = (double)n / (double)fs;
            float lfo = 0.5f + 0.5f * (float)dsp_math::dsin(dsp_math::TWO_PI * (2.5 + 1.1 * (double)m) * t);
            float env = (float)dsp_math::dexp(-6.0 * t);
            float fc = 140.0f + 3800.0f * (0.35f * lfo + 0.65f * env);
            float q_mod = base_q + 2.5f * lfo;

            // Update filter coefficients every 4 samples (or every sample for audio-rate FM on modes 0..2)
            if (m < 3 || (n & 3) == 0) {
                cytomic_svf::svf_set_params(&svf, modes[m], fc, q_mod, gain_db, fs);
            }
            float y = cytomic_svf::svf_process_sample(&svf, g_input[n]);
            checksum = fnv1a64_u32(checksum, quantize_sample(y));
        }

        checksum = fnv1a64_u32(checksum, quantize_sample(svf.ic1eq));
        checksum = fnv1a64_u32(checksum, quantize_sample(svf.ic2eq));
    }

    return (uint)(checksum ^ (checksum >> 32));
}
