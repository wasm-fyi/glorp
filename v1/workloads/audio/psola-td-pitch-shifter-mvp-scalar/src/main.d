module main;

import pitch_epoch;
import psola;

extern(C) @nogc nothrow:

double exp(double x);

__gshared PsolaWorkspace g_ws;
__gshared float[MAX_PCM] g_inPcm;
__gshared float[MAX_PCM] g_outPcm;

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

struct FormantBiquad {
    float b0, a1, a2;
    float y1, y2;

    @nogc nothrow void init(float sr, float freq, float bw) {
        double r = exp(-PI_D * cast(double)bw / cast(double)sr);
        double w = 2.0 * PI_D * cast(double)freq / cast(double)sr;
        a1 = cast(float)(-2.0 * r * cos(w));
        a2 = cast(float)(r * r);
        b0 = cast(float)(1.0 - r);
        y1 = 0.0f;
        y2 = 0.0f;
    }

    @nogc nothrow float step(float x) {
        float y = b0 * x - a1 * y1 - a2 * y2;
        y2 = y1;
        y1 = y;
        return y;
    }
}

private void synthVocalCorpus(uint len, float f0Start, float f0Span) {
    FormantBiquad f1, f2, f3;
    f1.init(cast(float)SAMPLE_RATE, 680.0f, 65.0f);
    f2.init(cast(float)SAMPLE_RATE, 1220.0f, 90.0f);
    f3.init(cast(float)SAMPLE_RATE, 2550.0f, 125.0f);

    double phase = 0.0;
    for (uint i = 0; i < len; i++) {
        double t = cast(double)i / cast(double)len;
        double f0 = cast(double)f0Start + cast(double)f0Span * sin(PI_D * t);
        phase += f0 / cast(double)SAMPLE_RATE;
        if (phase >= 1.0) phase -= 1.0;

        // Liljencrants-Fant-style glottal excitation pulse
        float exc = (phase < 0.12)
            ? cast(float)(sin(PI_D * phase / 0.12))
            : -0.04f;
        g_inPcm[i] = 0.55f * f1.step(exc) + 0.30f * f2.step(exc) + 0.15f * f3.step(exc);
    }
}

private ulong verifyKat() {
    // 1. Verify YIN accurately estimates 150 Hz (period = 106.67 samples @ 16 kHz)
    synthVocalCorpus(2048, 150.0f, 0.0f);
    float est = estimatePitchPeriodYIN(g_inPcm.ptr, 2048, 512, &g_ws.cmnd);
    if (est < 103.0f || est > 110.0f) {
        return 0xDEAD0001UL;
    }

    // 2. Identity TD-PSOLA (pitchRatio = 1.0) must reconstruct voiced speech cleanly
    uint marks = runTdPsola(&g_ws, g_inPcm.ptr, 2048, 1.0f, g_outPcm.ptr);
    if (marks < 12) return 0xDEAD0002UL;

    float sigPow = 0.0f;
    float errPow = 0.0f;
    for (uint i = 256; i < 1792; i++) {
        float d = g_outPcm[i] - g_inPcm[i];
        sigPow += g_inPcm[i] * g_inPcm[i];
        errPow += d * d;
    }
    if (!(sigPow > errPow * 50.0f)) {
        return 0xDEAD0003UL;
    }

    return 0;
}

ulong benchmark() {
    ulong err = verifyKat();
    if (err != 0) return err;

    ulong h = 14695981039346656037UL;
    float[3] ratios = [0.78f, 1.26f, 1.50f];
    float[3] f0Starts = [132.0f, 148.0f, 118.0f];

    for (uint pass = 0; pass < 3; pass++) {
        synthVocalCorpus(MAX_PCM, f0Starts[pass], 36.0f);
        uint synMarks = runTdPsola(&g_ws, g_inPcm.ptr, MAX_PCM, ratios[pass], g_outPcm.ptr);
        if (synMarks == 0) return 0xDEAD0010UL + pass;

        // Verify shifted output pitch period via YIN in the middle of the utterance
        float outPeriod = estimatePitchPeriodYIN(g_outPcm.ptr, MAX_PCM, 2048, &g_ws.cmnd);
        h = fnv1a64(h, cast(ulong)synMarks);
        h = fnv1a64(h, cast(ulong)g_ws.epochs.count);
        h = fnv1a64(h, cast(ulong)cast(int)(outPeriod * 100.0f + 0.5f));

        for (uint i = 0; i + 3 < MAX_PCM; i += 4) {
            short[4] q;
            for (uint lane = 0; lane < 4; lane++) {
                float s = g_outPcm[i + lane] * 32767.0f;
                if (s > 32767.0f) s = 32767.0f;
                if (s < -32767.0f) s = -32767.0f;
                q[lane] = cast(short)s;
            }
            ulong packed = (cast(ulong)cast(ushort)q[0] << 48) |
                           (cast(ulong)cast(ushort)q[1] << 32) |
                           (cast(ulong)cast(ushort)q[2] << 16) |
                            cast(ulong)cast(ushort)q[3];
            h = fnv1a64(h, packed);
        }
    }

    return h;
}
