module main;

import dsp_math;
import vad_net;

extern(C) @nogc nothrow:

enum int NUM_CHUNKS = 80;
private __gshared VadWeights g_weights;
private __gshared VadState g_state;
private __gshared float[CHUNK_SAMPLES] g_chunk;

private ulong fnv1a64(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211UL;
    }
    return h;
}

private void synth_chunk(int chunk_idx, ref ulong rng) {
    // Segment profile:
    //  0..11:  silence / faint mic floor
    // 12..31:  voiced speech phrase 1 (formants 480Hz, 1350Hz, 2600Hz)
    // 32..43:  inter-phrase pause
    // 44..67:  voiced speech phrase 2 + fricative burst
    // 68..79:  trailing silence
    bool is_speech = (chunk_idx >= 12 && chunk_idx <= 31) || (chunk_idx >= 44 && chunk_idx <= 67);
    double f0 = (chunk_idx < 40) ? 132.0 : 168.0;

    for (int i = 0; i < CHUNK_SAMPLES; i++) {
        int global_n = chunk_idx * CHUNK_SAMPLES + i;
        double t = cast(double)global_n / cast(double)SAMPLE_RATE;

        rng = rng * 6364136223846793005UL + 1442695040888963407UL;
        float noise = (cast(float)(cast(int)(rng >> 33)) / 2147483648.0f) * 0.008f;

        float sig = noise;
        if (is_speech) {
            // Syllable envelope modulation (~4.5 Hz)
            double env = 0.55 + 0.40 * dsp_sin(TWO_PI * 4.5 * t);
            double pitch = f0 * (1.0 + 0.08 * dsp_sin(TWO_PI * 2.2 * t));
            double glottal = 0.0;
            for (int h = 1; h <= 6; h++) {
                double f = pitch * cast(double)h;
                // Formant boost near 500 Hz, 1400 Hz, 2600 Hz
                double w1 = 1.0 / (1.0 + ((f - 520.0) / 180.0) * ((f - 520.0) / 180.0));
                double w2 = 1.0 / (1.0 + ((f - 1420.0) / 240.0) * ((f - 1420.0) / 240.0));
                glottal += (0.55 + 1.2 * w1 + 0.9 * w2) * dsp_sin(TWO_PI * f * t) / cast(double)h;
            }
            // Add formant vowel carrier + consonant breathiness
            double f2_carrier = 0.35 * dsp_sin(TWO_PI * 1450.0 * t) + 0.25 * dsp_sin(TWO_PI * 2450.0 * t);
            sig += cast(float)(0.42 * env * (glottal + f2_carrier));
        }
        g_chunk[i] = sig;
    }
}

ulong benchmark() {
    vad_init_weights(&g_weights);
    vad_reset_state(&g_state);

    ulong rng = 0xDEADBEEFCAFEBABEUL;
    ulong checksum = 0xcbf29ce484222325UL;

    float silence_sum = 0.0f;
    int silence_cnt = 0;
    float speech_sum = 0.0f;
    int speech_cnt = 0;

    for (int c = 0; c < NUM_CHUNKS; c++) {
        synth_chunk(c, rng);
        float p = vad_process_chunk(&g_weights, &g_state, g_chunk.ptr);

        bool expect_speech = (c >= 12 && c <= 31) || (c >= 44 && c <= 67);
        if (expect_speech) {
            speech_sum += p;
            speech_cnt++;
        } else {
            silence_sum += p;
            silence_cnt++;
        }

        uint qp = cast(uint)(dsp_clampf(p, 0.0f, 1.0f) * 1000000.0f);
        uint qs = cast(uint)(dsp_clampf(g_state.smoothed_prob, 0.0f, 1.0f) * 1000000.0f);
        checksum = fnv1a64(checksum, qp);
        checksum = fnv1a64(checksum, qs);
        checksum = fnv1a64(checksum, g_state.in_speech ? 1u : 0u);
    }

    float silence_avg = silence_sum / cast(float)silence_cnt;
    float speech_avg = speech_sum / cast(float)speech_cnt;
    if (speech_avg <= silence_avg + 0.25f) {
        return 0xDEAD000200000001UL;
    }
    if (g_state.speech_segments < 2) {
        return 0xDEAD000200000002UL;
    }

    for (int i = 0; i < HIDDEN_DIM; i++) {
        uint qh = cast(uint)cast(int)(dsp_clampf(g_state.h[i], -4.0f, 4.0f) * 100000.0f);
        checksum = fnv1a64(checksum, qh);
    }
    checksum = fnv1a64(checksum, cast(uint)g_state.speech_segments);
    return checksum;
}
