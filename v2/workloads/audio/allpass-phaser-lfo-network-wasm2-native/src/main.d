module main;

import dsp_math;
import phaser;

extern(C) @nogc nothrow:

enum uint BLOCK_FRAMES = 2048;
private __gshared float[BLOCK_FRAMES] g_in_l;
private __gshared float[BLOCK_FRAMES] g_in_r;
private __gshared float[BLOCK_FRAMES] g_out_l;
private __gshared float[BLOCK_FRAMES] g_out_r;

private ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211UL;
    }
    return h;
}

private uint quantize_sample(float x) {
    float clamped = dsp_clampf(x, -2.0f, 2.0f);
    int q = cast(int)(clamped * 8388608.0f);
    return cast(uint)q;
}

private bool verify_allpass_physics() {
    // 1. Quadrature LFO orthogonality check over 4096 ticks
    QuadLFO lfo;
    lfo_init(&lfo, 1.35f, 48000.0f, 0.25);
    for (uint i = 0; i < 4096; i++) {
        double mag2 = lfo.cos_val * lfo.cos_val + lfo.sin_val * lfo.sin_val;
        if (dsp_fabs(mag2 - 1.0) > 1e-4) return false;
        lfo_tick(&lfo);
    }

    // 2. Single all-pass stage at fc = 1000 Hz, fs = 48000 Hz must have unity gain
    //    and -90 deg phase shift (quadrature dot product ~ 0)
    AllPassStage st;
    st.a = allpass_coeff(1000.0f, 48000.0f);
    st.z1 = 0.0f;

    float in_energy = 0.0f;
    float out_energy = 0.0f;
    float dot = 0.0f;
    double w = TWO_PI * 1000.0 / 48000.0;
    for (uint n = 0; n < 960; n++) {
        float x = cast(float)dsp_sin(w * cast(double)n);
        float y = allpass_process(&st, x);
        if (n >= 480) { // steady-state second half
            in_energy += x * x;
            out_energy += y * y;
            dot += x * y;
        }
    }
    float gain_ratio = dsp_sqrtf(out_energy / in_energy);
    if (dsp_fabsf(gain_ratio - 1.0f) > 1e-3f) return false;
    if (dsp_fabsf(dot / in_energy) > 2e-2f) return false;

    return true;
}

private void synthesize_chord_pad(uint seed_idx, float sample_rate) {
    // Rich multi-harmonic polyphonic saw/pulse chord + percussive attack
    float[4] freqs = [
        110.0f * (1.0f + 0.07f * cast(float)seed_idx),
        164.81f * (1.0f + 0.03f * cast(float)seed_idx),
        220.0f,
        277.18f
    ];
    for (uint n = 0; n < BLOCK_FRAMES; n++) {
        double t = cast(double)n / cast(double)sample_rate;
        float env = cast(float)dsp_exp(-2.2 * t);
        float l = 0.0f;
        float r = 0.0f;
        for (uint v = 0; v < 4; v++) {
            float pan_l = 0.65f - 0.12f * cast(float)v;
            float pan_r = 0.35f + 0.12f * cast(float)v;
            float voice = 0.0f;
            for (uint h = 1; h <= 6; h++) {
                double ph = TWO_PI * cast(double)(freqs[v] * cast(float)h) * t;
                voice += cast(float)dsp_sin(ph) / cast(float)h;
            }
            voice *= 0.22f * env;
            l += voice * pan_l;
            r += voice * pan_r;
        }
        g_in_l[n] = l;
        g_in_r[n] = r;
    }
}

ulong benchmark() {
    if (!verify_allpass_physics()) return 0xDEAD0001UL;

    PhaserParams[4] presets = [
        PhaserParams(48000.0f, 0.45f, 180.0f, 2400.0f,  0.55f, 0.70f, 1.0f),
        PhaserParams(48000.0f, 3.80f, 240.0f, 4200.0f,  0.75f, 0.85f, 0.8f),
        PhaserParams(48000.0f, 1.25f, 120.0f, 3600.0f, -0.68f, 0.65f, 1.0f),
        PhaserParams(44100.0f, 6.20f, 320.0f, 1800.0f,  0.40f, 0.50f, 0.5f)
    ];

    ulong checksum = 14695981039346656037UL;
    StereoPhaser sp;

    for (uint p = 0; p < 4; p++) {
        synthesize_chord_pad(p, presets[p].sample_rate);
        phaser_init(&sp, &presets[p], 0.17 * cast(double)(p + 1));

        for (uint rep = 0; rep < 2; rep++) {
            phaser_process_block(&sp, &g_in_l[0], &g_in_r[0], &g_out_l[0], &g_out_r[0], BLOCK_FRAMES);
            for (uint i = 0; i < BLOCK_FRAMES; i++) {
                checksum = fnv1a64_u32(checksum, quantize_sample(g_out_l[i]));
                checksum = fnv1a64_u32(checksum, quantize_sample(g_out_r[i]));
            }
        }

        // Mix final filter stage coefficients & states into checksum
        for (uint s = 0; s < PHASER_STAGES; s++) {
            checksum = fnv1a64_u32(checksum, quantize_sample(sp.left_stages[s].a));
            checksum = fnv1a64_u32(checksum, quantize_sample(sp.right_stages[s].z1));
        }
    }

    return checksum;
}
