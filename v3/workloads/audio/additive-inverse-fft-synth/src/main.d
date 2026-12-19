module main;

import types;
import bh_lobe;
import ifft;
import partials;

extern (C) {
    void* memset(void* dst, int c, size_t n);
    void rt_ola_accum(float* ola, const(float)* time_buf, const(float)* synth_win, size_t n);
}

private __gshared SynthWorkspace g_ws;

private ulong fnvMix64(ulong h, ulong v) {
    h ^= v;
    return h * 1099511628211UL;
}

extern (C) export ulong benchmark() {
    /* Full state reset guarantees 100% idempotent double-invocation */
    memset(&g_ws, 0, SynthWorkspace.sizeof);

    initBlackmanHarrisLUT(g_ws);
    initIFFT(g_ws);
    init512Partials(g_ws);

    ulong digest = 14695981039346656037UL;

    for (size_t f = 0; f < NUM_FRAMES; f++) {
        renderPartialsFrame(g_ws, f);
        runIFFT(g_ws);

        /* Overlap-add windowed IFFT output into OLA ring buffer via relaxed-simd */
        rt_ola_accum(g_ws.ola_left.ptr, g_ws.spec_re.ptr, g_ws.synth_win.ptr, FFT_SIZE);

        /* Extract completed hop & shift OLA buffer */
        for (size_t i = 0; i < HOP_SIZE; i++) {
            float sample = g_ws.ola_left[i];
            int q = cast(int)(sample * 32768.0f);
            digest = fnvMix64(digest, cast(ulong)cast(long)q);
        }
        for (size_t i = 0; i < FFT_SIZE - HOP_SIZE; i++) {
            g_ws.ola_left[i] = g_ws.ola_left[i + HOP_SIZE];
        }
        for (size_t i = FFT_SIZE - HOP_SIZE; i < FFT_SIZE; i++) {
            g_ws.ola_left[i] = 0.0f;
        }
    }

    return digest;
}
