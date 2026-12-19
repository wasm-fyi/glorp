module partials;

import types;
import bh_lobe;

extern (C) {
    float rt_sinf(float x);
    float rt_expf(float x);
}

private enum float TWO_PI = 6.28318530717958647692f;

private uint splitmix32(ref uint state) {
    state += 0x9E3779B9u;
    uint z = state;
    z = (z ^ (z >> 16)) * 0x85EBCA6Bu;
    z = (z ^ (z >> 13)) * 0xC2B2AE35u;
    return z ^ (z >> 16);
}

void init512Partials(ref SynthWorkspace ws) {
    uint rng = 0x512ADD17u;
    for (size_t i = 0; i < NUM_PARTIALS; i++) {
        float u0 = cast(float)(splitmix32(rng) & 0xFFFFu) / 65536.0f;
        float u1 = cast(float)(splitmix32(rng) & 0xFFFFu) / 65536.0f;
        ref Partial p = ws.partials[i];

        if (i < 160) {
            /* Stretched inharmonic bell / vibraphone cluster */
            float f0 = 110.0f * (1.0f + 0.015f * cast(float)(i % 5));
            float h = cast(float)(i / 5 + 1);
            float stretch = 1.0f + 0.012f * h * (0.5f + u0);
            p.freq_hz = f0 * h * stretch;
            p.freq_end_hz = p.freq_hz * (1.0f + 0.004f * (u1 - 0.5f));
            p.amp = 0.045f / (1.0f + 0.35f * h);
            p.decay = 0.04f + 0.03f * u0;
        } else if (i < 320) {
            /* Evolving harmonic choir/brass pad with expressive pitch glide */
            size_t j = i - 160;
            float base = (j < 80) ? 146.83f : 220.0f;
            float h = cast(float)((j % 80) + 1);
            p.freq_hz = base * h;
            p.freq_end_hz = p.freq_hz * 1.018f;
            p.amp = 0.038f / (0.8f + 0.28f * h);
            p.decay = 0.012f + 0.01f * u1;
        } else if (i < 448) {
            /* Metallic FM sideband shimmer bank */
            size_t j = i - 320;
            float fc = 880.0f + 137.0f * cast(float)(j % 16);
            float fm = 211.0f * cast(float)(j / 16 + 1);
            p.freq_hz = fc + fm * (0.5f + u0);
            p.freq_end_hz = p.freq_hz * 0.992f;
            p.amp = 0.018f / (1.0f + 0.04f * cast(float)j);
            p.decay = 0.055f + 0.02f * u0;
        } else {
            /* Sub-harmonic bass & dense upper air partials */
            size_t j = i - 448;
            p.freq_hz = 55.0f * cast(float)(j + 1) * (1.0f + 0.08f * u0);
            p.freq_end_hz = p.freq_hz * (1.0f - 0.01f * u1);
            p.amp = 0.030f / (1.0f + 0.15f * cast(float)j);
            p.decay = 0.025f;
        }

        if (p.freq_hz > 19500.0f) p.freq_hz = 19500.0f - cast(float)(i & 31) * 17.0f;
        if (p.freq_end_hz > 19500.0f) p.freq_end_hz = p.freq_hz;
        p.phase = TWO_PI * u0;
        p.vib_rate = 3.5f + 4.5f * u1;
        p.vib_depth = 0.002f + 0.004f * u0;
        p.pan = 0.15f + 0.70f * u1;
    }
}

/*
 * Synthesize one 512-partial spectral frame by splatting Blackman-Harris lobes into
 * the stereo spectral canvas (L/R generated in two channels or stereo-pan weighted).
 */
void renderPartialsFrame(ref SynthWorkspace ws, size_t frame_idx) {
    for (size_t i = 0; i < FFT_SIZE; i++) {
        ws.spec_re[i] = 0.0f;
        ws.spec_im[i] = 0.0f;
    }

    float t_norm = cast(float)frame_idx / cast(float)(NUM_FRAMES - 1);
    float t_sec = cast(float)(frame_idx * HOP_SIZE) / SAMPLE_RATE;
    float bin_scale = cast(float)FFT_SIZE / SAMPLE_RATE;
    float hop_dt = cast(float)HOP_SIZE / SAMPLE_RATE;

    for (size_t i = 0; i < NUM_PARTIALS; i++) {
        ref Partial p = ws.partials[i];
        float f_base = p.freq_hz * (1.0f - t_norm) + p.freq_end_hz * t_norm;
        float vib = 1.0f + p.vib_depth * rt_sinf(TWO_PI * p.vib_rate * t_sec);
        float f_inst = f_base * vib;

        float env = rt_expf(-p.decay * cast(float)frame_idx);
        float attack = (frame_idx < 3) ? (cast(float)(frame_idx + 1) / 3.0f) : 1.0f;
        float amp_inst = p.amp * env * attack;

        float bin_pos = f_inst * bin_scale;
        splatPartial(ws, bin_pos, amp_inst, p.phase);

        /* Advance phase coherently across hop */
        p.phase += TWO_PI * f_inst * hop_dt;
        if (p.phase > TWO_PI) {
            int wraps = cast(int)(p.phase / TWO_PI);
            p.phase -= cast(float)wraps * TWO_PI;
        }
    }
}
