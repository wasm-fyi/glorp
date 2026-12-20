module main;

import noisegate;

@nogc nothrow:

extern(C) void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = c;
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

private enum SAMPLE_RATE = 48000.0f;
private enum STREAM_LEN = 8192;

private float[STREAM_LEN] gBufL = 0.0f;
private float[STREAM_LEN] gBufR = 0.0f;

private ulong fnv1a64Mix(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3UL;
    return h;
}

// Fast deterministic triangle/cubic-approximated wave so we stay zero-import in pure D
private float fastSinApprox(float phase01) {
    float p = phase01 - cast(float)cast(int)phase01;
    if (p < 0.0f) p += 1.0f;
    // Map to [-0.5, 0.5]
    float x = (p < 0.5f) ? (4.0f * p - 1.0f) : (3.0f - 4.0f * p);
    // Cubic shaping toward sine
    return x * (1.2732395f - 0.2732395f * (x < 0.0f ? -x : x));
}

private bool verifyHysteresisBehavior() {
    StereoNoiseGate g;
    NoiseGateParams p;
    p.openThreshLin = dbToLinear(-24.0f);   // ~0.0631
    p.closeThreshLin = dbToLinear(-38.0f);  // ~0.0126 (14 dB hysteresis!)
    p.rangeFloorLin = dbToLinear(-60.0f);   // 0.001
    p.expanderRatio = 4.0f;
    p.attackMs = 1.0f;
    p.releaseMs = 25.0f;
    p.holdMs = 20.0f;
    p.sidechainHpfHz = 60.0f;
    gateInit(&g, &p, SAMPLE_RATE);

    float outL, outR;

    // Phase 1: Background hiss at -52 dBFS (~0.0025) -> gate must stay CLOSED
    for (int i = 0; i < 1000; ++i) {
        float s = 0.0025f * fastSinApprox(cast(float)i * 0.08f);
        gateProcessSample(&g, s, s, &outL, &outR);
    }
    if (g.state != GateState.CLOSED || g.openCount != 0) return false;

    // Phase 2: Loud burst at -10 dBFS (~0.316) -> gate opens once
    for (int i = 0; i < 1500; ++i) {
        float s = 0.316f * fastSinApprox(cast(float)i * 0.02f);
        gateProcessSample(&g, s, s, &outL, &outR);
    }
    if (g.state != GateState.OPEN || g.openCount != 1 || g.currentGain < 0.90f) return false;

    // Phase 3: Signal dips into hysteresis zone (-31 dBFS ~ 0.028, below open=-24dB, above close=-38dB)
    // Must stay OPEN with ZERO chatter!
    for (int i = 0; i < 2000; ++i) {
        float s = 0.028f * fastSinApprox(cast(float)i * 0.02f);
        gateProcessSample(&g, s, s, &outL, &outR);
    }
    if (g.state != GateState.OPEN || g.openCount != 1 || g.closeCount != 0) return false;

    // Phase 4: Silence / hiss at -55 dBFS -> hold expires (960 samples), then release closes cleanly
    for (int i = 0; i < 12000; ++i) {
        float s = 0.0018f * fastSinApprox(cast(float)i * 0.08f);
        gateProcessSample(&g, s, s, &outL, &outR);
    }
    if (g.state != GateState.CLOSED || g.closeCount != 1 || g.currentGain > 0.01f) return false;

    return true;
}

extern(C) ulong benchmark() {
    if (!verifyHysteresisBehavior()) return 0xDEAD000700000001UL;

    NoiseGateParams[4] presets;
    // 0: Tight drum room gate
    presets[0] = NoiseGateParams(dbToLinear(-26.0f), dbToLinear(-38.0f), dbToLinear(-60.0f), 6.0f, 0.5f, 45.0f, 35.0f, 80.0f);
    // 1: Vocal breath & floor expander
    presets[1] = NoiseGateParams(dbToLinear(-30.0f), dbToLinear(-42.0f), dbToLinear(-36.0f), 3.0f, 2.0f, 85.0f, 60.0f, 100.0f);
    // 2: High-gain amp hiss gate
    presets[2] = NoiseGateParams(dbToLinear(-22.0f), dbToLinear(-34.0f), dbToLinear(-70.0f), 8.0f, 0.8f, 35.0f, 25.0f, 90.0f);
    // 3: Broadcast podcast dialogue gate
    presets[3] = NoiseGateParams(dbToLinear(-32.0f), dbToLinear(-44.0f), dbToLinear(-48.0f), 4.0f, 1.5f, 110.0f, 80.0f, 120.0f);

    ulong checksum = 0xcbf29ce484222325UL;
    uint rng = 0x4E4F4953;

    for (size_t pIdx = 0; pIdx < 4; ++pIdx) {
        // Synthesize phrase-structured stereo audio with hiss gaps & borderline tails
        for (size_t i = 0; i < STREAM_LEN; ++i) {
            rng = rng * 1664525u + 1013904223u;
            float hissL = (cast(float)(cast(int)(rng >> 16) - 32768) / 32768.0f) * 0.0045f;
            rng = rng * 1664525u + 1013904223u;
            float hissR = (cast(float)(cast(int)(rng >> 16) - 32768) / 32768.0f) * 0.0045f;

            size_t phrasePos = i & 2047;
            float amp = 0.0f;
            if (phrasePos >= 256 && phrasePos < 900) {
                amp = 0.42f; // loud phrase
            } else if (phrasePos >= 900 && phrasePos < 1300) {
                // Decaying tail inside the hysteresis band (-30 .. -40 dB)
                float frac = 1.0f - cast(float)(phrasePos - 900) / 400.0f;
                amp = 0.015f + 0.045f * frac;
            }

            float f = 220.0f + cast(float)(pIdx * 55);
            float sigL = amp * fastSinApprox(cast(float)i * f / SAMPLE_RATE);
            float sigR = amp * fastSinApprox(cast(float)i * (f * 1.003f) / SAMPLE_RATE + 0.17f);
            gBufL[i] = sigL + hissL;
            gBufR[i] = sigR + hissR;
        }

        StereoNoiseGate gate;
        gateInit(&gate, &presets[pIdx], SAMPLE_RATE);

        float outL, outR;
        for (size_t i = 0; i < STREAM_LEN; ++i) {
            gateProcessSample(&gate, gBufL[i], gBufR[i], &outL, &outR);

            int qL = cast(int)(outL * 8388607.0f);
            int qR = cast(int)(outR * 8388607.0f);
            int qG = cast(int)(gate.currentGain * 65535.0f);
            checksum = fnv1a64Mix(checksum, cast(ulong)cast(uint)qL ^ (cast(ulong)cast(uint)qR << 32));
            checksum = fnv1a64Mix(checksum, cast(ulong)cast(uint)qG);
        }

        checksum = fnv1a64Mix(checksum, (cast(ulong)gate.openCount << 32) | cast(ulong)gate.closeCount);
    }

    return checksum;
}
