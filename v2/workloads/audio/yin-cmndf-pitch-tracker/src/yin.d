module yin;

import core.simd;
import ldc.simd;

@nogc nothrow:

enum int YIN_WIN = 1024;
enum int YIN_TAU_MIN = 20;
enum int YIN_TAU_MAX = 1152; // down to ~38.3 Hz at 44100 Hz (below low-E1 41.2 Hz bass)
enum int YIN_FRAME_LEN = YIN_WIN + YIN_TAU_MAX; // 2176 samples per analysis window

struct YinResult {
    float f0Hz;
    float confidence;
    float cmndfMin;
    float lagSamples;
}

struct YinWorkspace {
    float[YIN_TAU_MAX + 2] diff;
    float[YIN_TAU_MAX + 2] cmndf;
}

/// Estimate F0 using de Cheveigne & Kawahara (2002) YIN algorithm with SIMD128 difference
/// accumulation, Cumulative Mean Normalized Difference (CMNDF), and parabolic interpolation.
YinResult estimatePitch(
    ref YinWorkspace ws,
    const(float)* frame,
    float sampleRate,
    float threshold
) {
    ws.diff[0] = 0.0f;
    ws.cmndf[0] = 1.0f;

    float runningSum = 0.0f;

    // Step 1 & 2: Squared difference d(tau) via SIMD128 + Step 3: CMNDF d'(tau)
    for (int tau = 1; tau <= YIN_TAU_MAX; tau++) {
        float4 acc0 = 0.0f;
        float4 acc1 = 0.0f;
        const(float)* pA = frame;
        const(float)* pB = frame + tau;

        // 1024 samples = 128 x (2 x 4-lane float4) unrolled SIMD128 loop
        for (int j = 0; j < YIN_WIN; j += 8) {
            float4 a0 = loadUnaligned!float4(pA + j);
            float4 b0 = loadUnaligned!float4(pB + j);
            float4 d0 = a0 - b0;
            acc0 += d0 * d0;

            float4 a1 = loadUnaligned!float4(pA + j + 4);
            float4 b1 = loadUnaligned!float4(pB + j + 4);
            float4 d1 = a1 - b1;
            acc1 += d1 * d1;
        }

        float4 sum4 = acc0 + acc1;
        float dVal = sum4.array[0] + sum4.array[1] + sum4.array[2] + sum4.array[3];

        ws.diff[tau] = dVal;
        runningSum += dVal;
        ws.cmndf[tau] = (runningSum > 1e-12f) ? (dVal * cast(float)tau / runningSum) : 1.0f;
    }

    // Step 4: Absolute threshold search in [YIN_TAU_MIN .. YIN_TAU_MAX]
    int tauEst = -1;
    for (int tau = YIN_TAU_MIN; tau < YIN_TAU_MAX; tau++) {
        if (ws.cmndf[tau] < threshold) {
            while (tau + 1 <= YIN_TAU_MAX && ws.cmndf[tau + 1] < ws.cmndf[tau]) {
                tau++;
            }
            tauEst = tau;
            break;
        }
    }

    // Fallback to global CMNDF minimum if no dip crossed threshold
    if (tauEst < 0) {
        float bestVal = 1e30f;
        int bestTau = YIN_TAU_MIN;
        for (int tau = YIN_TAU_MIN; tau <= YIN_TAU_MAX; tau++) {
            if (ws.cmndf[tau] < bestVal) {
                bestVal = ws.cmndf[tau];
                bestTau = tau;
            }
        }
        tauEst = bestTau;
    }

    // Step 5: Parabolic interpolation around tauEst on CMNDF buffer
    float betterTau = cast(float)tauEst;
    if (tauEst > 1 && tauEst < YIN_TAU_MAX) {
        float s0 = ws.cmndf[tauEst - 1];
        float s1 = ws.cmndf[tauEst];
        float s2 = ws.cmndf[tauEst + 1];
        float denom = 2.0f * (s0 - 2.0f * s1 + s2);
        if (denom > 1e-12f) {
            float delta = (s0 - s2) / denom;
            if (delta > -0.5f && delta < 0.5f) {
                betterTau += delta;
            }
        }
    }

    YinResult res;
    res.cmndfMin = ws.cmndf[tauEst];
    res.confidence = 1.0f - (res.cmndfMin > 1.0f ? 1.0f : res.cmndfMin);
    res.lagSamples = betterTau;
    res.f0Hz = (betterTau > 0.0f) ? (sampleRate / betterTau) : 0.0f;
    return res;
}
