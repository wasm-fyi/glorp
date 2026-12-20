module main;

import mobilenet_ops;
import mobilenet_net;

extern(C) @nogc nothrow:

__gshared MobileNetWorkspace g_ws = void;

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private float fabsF(float x) {
    return x < 0.0f ? -x : x;
}

private ulong verifyKat() {
    // 1. ReLU6 bounds check on pointwise 1x1 conv
    align(16) float[8 * 8] inBuf;
    align(16) float[8 * 8] wBuf;
    align(16) float[8] bBuf;
    align(16) float[8 * 8] outBuf;
    for (uint i = 0; i < 64; i++) {
        inBuf[i] = (cast(float)i - 20.0f) * 0.5f;
        wBuf[i] = (i % 9 == 0) ? 1.0f : 0.15f;
    }
    for (uint i = 0; i < 8; i++) bBuf[i] = 0.25f;

    pointwise1x1NhwcSimd(inBuf.ptr, 8, 8, 8, wBuf.ptr, bBuf.ptr, true, outBuf.ptr);
    for (uint i = 0; i < 64; i++) {
        if (outBuf[i] < 0.0f || outBuf[i] > 6.0f) {
            return 0xDEAD0001UL;
        }
    }

    // 2. Depthwise 3x3 single-tap identity kernel check (center tap [1,1] = 1.0, others = 0)
    align(16) float[4 * 4 * 4] dwIn;
    align(16) float[9 * 4] dwW;
    align(16) float[4] dwB;
    align(16) float[4 * 4 * 4] dwOut;
    for (uint i = 0; i < 64; i++) dwIn[i] = 0.5f + cast(float)i * 0.05f;
    for (uint i = 0; i < 36; i++) dwW[i] = 0.0f;
    for (uint c = 0; c < 4; c++) {
        dwW[4 * 4 + c] = 1.0f; // center (1, 1)
        dwB[c] = 0.0f;
    }
    depthwise3x3NhwcSimd(dwIn.ptr, 4, 4, 4, 1, dwW.ptr, dwB.ptr, true, dwOut.ptr);
    for (uint i = 0; i < 64; i++) {
        if (fabsF(dwOut[i] - dwIn[i]) > 1e-5f) {
            return 0xDEAD0002UL;
        }
    }

    // 3. GlobalAvgPool of constant tensor
    float[4 * 4 * 8] gapIn;
    float[8] gapOut;
    for (uint p = 0; p < 16; p++) {
        for (uint c = 0; c < 8; c++) {
            gapIn[p * 8 + c] = 1.25f + cast(float)c * 0.5f;
        }
    }
    globalAvgPoolNhwcSimd(gapIn.ptr, 4, 4, 8, gapOut.ptr);
    for (uint c = 0; c < 8; c++) {
        if (fabsF(gapOut[c] - (1.25f + cast(float)c * 0.5f)) > 1e-5f) {
            return 0xDEAD0003UL;
        }
    }

    return 0;
}

ulong benchmark() {
    ulong err = verifyKat();
    if (err != 0) return err;

    ulong h = 14695981039346656037UL;
    const ulong[4] seeds = [
        0x1111222233334444UL,
        0x9E3779B97F4A7C15UL,
        0xBF58476D1CE4E5B9UL,
        0x94D049BB133111EBUL,
    ];

    for (uint img = 0; img < 4; img++) {
        uint featLen = runMobileNetV2(&g_ws, seeds[img]);
        h = fnv1a64(h, cast(ulong)featLen);

        // Hash pooled features
        for (uint c = 0; c < 64; c++) {
            float v = g_ws.pooled[c] * 8192.0f;
            int q = cast(int)(v >= 0.0f ? v + 0.5f : v - 0.5f);
            h = fnv1a64(h, cast(ulong)cast(long)q);
        }

        // Hash class logits, softmax probabilities, and argmax class
        uint bestCls = 0;
        float bestProb = -1.0f;
        for (uint k = 0; k < NUM_CLASSES; k++) {
            if (g_ws.probs[k] > bestProb) {
                bestProb = g_ws.probs[k];
                bestCls = k;
            }
            float lv = g_ws.logits[k] * 10000.0f;
            float pv = g_ws.probs[k] * 1000000.0f;
            int ql = cast(int)(lv >= 0.0f ? lv + 0.5f : lv - 0.5f);
            int qp = cast(int)(pv >= 0.0f ? pv + 0.5f : pv - 0.5f);
            h = fnv1a64(h, cast(ulong)cast(long)ql);
            h = fnv1a64(h, cast(ulong)cast(long)qp);
        }
        h = fnv1a64(h, cast(ulong)bestCls);
    }

    return h;
}
