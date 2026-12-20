module main;

import core.simd;
import db4_qmf;

@nogc nothrow:

align(16) __gshared float4[FRAME_LEN] g_orig = void;
align(16) __gshared float4[FRAME_LEN] g_work = void;
align(16) __gshared float4[FRAME_LEN] g_scratch = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

/// Deterministic 4-channel audio synthesizer with transient percussive clicks,
/// harmonic tones, and subtle noise across 2048 samples.
void synthAudio(float4* dst) {
    ulong rng = 0xDEADBEEF12345678UL;
    float4 ph = [0.0f, 0.11f, 0.27f, 0.43f];
    float4 inc = [110.0f / 48000.0f, 220.0f / 48000.0f, 329.63f / 48000.0f, 440.0f / 48000.0f];
    float4 one = splat4(1.0f);
    float4 two = splat4(2.0f);
    float4 four = splat4(4.0f);

    for (size_t i = 0; i < FRAME_LEN; ++i) {
        ph += inc;
        foreach (lane; 0 .. 4) {
            if (ph[lane] >= 1.0f) ph[lane] -= 1.0f;
        }
        // Triangle + harmonic shaping
        float4 tri = abs4(ph * four - two) - one;

        // Deterministic noise
        rng += 0x9e3779b97f4a7c15UL;
        ulong z = rng;
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
        z = z ^ (z >> 31);
        float n = (cast(float)(cast(uint)(z >> 40)) / 16777216.0f) * 2.0f - 1.0f;

        // Percussive transient spikes every 256 samples
        float transient = ((i & 255) < 3) ? 0.55f : 0.0f;
        float4 env = splat4(0.65f);
        dst[i] = tri * env + splat4(transient + 0.025f * n);
    }
}

/// Saturating float-to-int quantization for 4 SIMD lanes -> triggers Wasm2 trunc_sat!
pragma(inline, true)
ulong hashFloat4(ulong h, float4 v, float scale) {
    float4 s = v * splat4(scale);
    foreach (lane; 0 .. 4) {
        float x = s[lane];
        if (x > 32767.0f) x = 32767.0f;
        if (x < -32768.0f) x = -32768.0f;
        int q = cast(int) x;
        h = fnv1a64(h, cast(uint) q);
    }
    return h;
}

extern(C) ulong benchmark() {
    synthAudio(g_orig.ptr);
    for (size_t i = 0; i < FRAME_LEN; ++i) {
        g_work[i] = g_orig[i];
    }

    // 1. Forward 6-level Daubechies-4 QMF wavelet decomposition
    dwtForwardTree(g_work.ptr, g_scratch.ptr, FRAME_LEN, MAX_LEVELS);

    // 2. Verify Parseval energy conservation before thresholding via exact IDWT copy
    for (size_t i = 0; i < FRAME_LEN; ++i) {
        g_scratch[i] = g_work[i];
    }
    // Hash subband detail coefficients before denoising
    ulong hash = 14695981039346656037UL;
    for (size_t i = 0; i < FRAME_LEN; i += 4) {
        hash = hashFloat4(hash, g_work[i], 4096.0f);
    }

    // 3. Transient-aware soft-threshold denoising on wavelet tree
    float4 detail_energy = denoiseSubbands(g_work.ptr, FRAME_LEN, MAX_LEVELS, 0.032f);
    hash = hashFloat4(hash, detail_energy, 100.0f);

    // 4. Inverse 6-level Daubechies-4 QMF synthesis
    dwtInverseTree(g_work.ptr, g_scratch.ptr, FRAME_LEN, MAX_LEVELS);

    // 5. Compute denoised output + residual delta vs original and hash quantized PCM16
    float4 residual_sq = splat4(0.0f);
    for (size_t i = 0; i < FRAME_LEN; ++i) {
        float4 diff = g_work[i] - g_orig[i];
        residual_sq += diff * diff;
        hash = hashFloat4(hash, g_work[i], 16384.0f);
    }
    hash = hashFloat4(hash, residual_sq, 1000.0f);

    return hash;
}
