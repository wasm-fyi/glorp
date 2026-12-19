module main;

import math_det;
import yin;

extern(C) @nogc nothrow:

enum float SAMPLE_RATE = 44100.0f;
enum int NUM_FRAMES = 12;
enum int HOP_SIZE = 1024;
enum int TOTAL_SAMPLES = (NUM_FRAMES - 1) * HOP_SIZE + YIN_FRAME_LEN;

private __gshared float[TOTAL_SAMPLES] gAudio;
private __gshared YinWorkspace gYin;

private ulong fnv1aU64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private void synthPitchContour() {
    // 4 musical segments (3 frames each) spanning low bass A1 (55 Hz) to A4 (440 Hz),
    // with strong 2nd & 3rd harmonics to stress octave-error immunity.
    static immutable double[4] freqs = [ 55.0, 82.40689, 146.83238, 440.0 ];
    double phase = 0.0;

    int samplesPerSeg = TOTAL_SAMPLES / 4;
    for (int i = 0; i < TOTAL_SAMPLES; i++) {
        int seg = i / samplesPerSeg;
        if (seg > 3) seg = 3;
        double f0 = freqs[seg];
        // Add subtle vibrato (+/- 1.2 Hz) in segment 2 (vocal D3)
        if (seg == 2) {
            double t = cast(double)i / cast(double)SAMPLE_RATE;
            f0 += 1.2 * sinD(TWO_PI_D * 5.2 * t);
        }
        phase += TWO_PI_D * f0 / cast(double)SAMPLE_RATE;
        // Rich harmonic waveform where 2nd harmonic exceeds fundamental on bass notes!
        double s = 0.42 * sinD(phase)
                 + 0.58 * sinD(2.0 * phase + 0.3)
                 + 0.32 * sinD(3.0 * phase + 0.7)
                 + 0.14 * sinD(4.0 * phase + 1.1);
        gAudio[i] = cast(float)s;
    }
}

ulong benchmark() {
    synthPitchContour();

    static immutable double[4] targetFreqs = [ 55.0, 82.40689, 146.83238, 440.0 ];
    ulong h = 14695981039346656037UL;

    for (int f = 0; f < NUM_FRAMES; f++) {
        int offset = f * HOP_SIZE;
        YinResult res = estimatePitch(gYin, gAudio.ptr + offset, SAMPLE_RATE, 0.12f);

        // Verify interior frames of each 3-frame segment match target F0 (zero octave errors!)
        int midSample = offset + YIN_WIN / 2;
        int seg = midSample / (TOTAL_SAMPLES / 4);
        if (seg > 3) seg = 3;

        // Check steady frames (not straddling a note boundary)
        int startSeg = offset / (TOTAL_SAMPLES / 4);
        int endSeg = (offset + YIN_FRAME_LEN - 1) / (TOTAL_SAMPLES / 4);
        if (startSeg == endSeg && startSeg <= 3) {
            double expectedF0 = targetFreqs[startSeg];
            double tol = startSeg == 2 ? 2.5 : 1.0; // allow vibrato swing in seg 2
            if (fabsD(cast(double)res.f0Hz - expectedF0) > tol) {
                return 0xDEAD0000UL ^ cast(ulong)f ^ (cast(ulong)cast(long)(res.f0Hz * 100.0f) << 16);
            }
            if (res.confidence < 0.85f) {
                return 0xDEAD1000UL ^ cast(ulong)f;
            }
        }

        long qF0 = cast(long)(res.f0Hz * 1024.0f);
        long qLag = cast(long)(res.lagSamples * 1024.0f);
        long qConf = cast(long)(res.confidence * 65536.0f);
        h = fnv1aU64(h, cast(ulong)qF0 ^ (cast(ulong)qLag << 20) ^ (cast(ulong)qConf << 40));
    }

    return h;
}
