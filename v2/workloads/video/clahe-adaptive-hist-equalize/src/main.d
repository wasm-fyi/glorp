module main;

import clahe;

@nogc nothrow:

private __gshared ClaheWorkspace g_ws;

private ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private ulong hashPlane(ulong h, const ubyte* p, int len) {
    for (int i = 0; i + 3 < len; i += 4) {
        uint word = cast(uint)p[i]
                  | (cast(uint)p[i + 1] << 8)
                  | (cast(uint)p[i + 2] << 16)
                  | (cast(uint)p[i + 3] << 24);
        h = fnv1a64(h, cast(ulong)word);
    }
    return h;
}

private uint measureRegionContrast(const ubyte* p, int x0, int y0, int w, int h) {
    uint gradSum = 0;
    for (int y = y0; y < y0 + h - 1; y++) {
        for (int x = x0; x < x0 + w - 1; x++) {
            int c = cast(int)p[y * WIDTH + x];
            int r = cast(int)p[y * WIDTH + x + 1];
            int d = cast(int)p[(y + 1) * WIDTH + x];
            gradSum += cast(uint)(absI32(c - r) + absI32(c - d));
        }
    }
    return gradSum;
}

private bool verifyInvariants(ClaheWorkspace* ws) {
    // 1. Constant uniform image invariance
    for (int i = 0; i < PIXELS; i++) {
        ws.src[i] = 96;
    }
    runClahe(ws, 2.5f);
    ubyte c0 = ws.dst[0];
    for (int i = 1; i < PIXELS; i++) {
        if (ws.dst[i] != c0) return false;
    }

    // 2. Monotonic CDF + contrast enhancement on dark surveillance ROI
    synthesizeSurveillanceFrame(ws, 0);
    uint beforeContrast = measureRegionContrast(&ws.src[0], 16, 56, 48, 40);
    runClahe(ws, 3.0f);
    uint afterContrast = measureRegionContrast(&ws.dst[0], 16, 56, 48, 40);

    for (int t = 0; t < NUM_TILES; t++) {
        for (int b = 1; b < BINS; b++) {
            if (ws.cdf[t][b] < ws.cdf[t][b - 1]) return false;
        }
    }

    return afterContrast > beforeContrast;
}

export extern (C) ulong benchmark() {
    if (!verifyInvariants(&g_ws)) {
        return 0xDEAD0001UL;
    }

    ulong digest = 14695981039346656037UL;

    const float[2] clips = [2.0f, 4.0f];
    for (int v = 0; v < 2; v++) {
        for (int c = 0; c < 2; c++) {
            synthesizeSurveillanceFrame(&g_ws, v);
            runClahe(&g_ws, clips[c]);
            digest = fnv1a64(digest, cast(ulong)g_ws.totalClipped);
            digest = hashPlane(digest, &g_ws.dst[0], PIXELS);

            synthesizeMedicalFrame(&g_ws, v);
            runClahe(&g_ws, clips[c]);
            digest = fnv1a64(digest, cast(ulong)g_ws.totalClipped);
            digest = hashPlane(digest, &g_ws.dst[0], PIXELS);
        }
    }

    return digest;
}
