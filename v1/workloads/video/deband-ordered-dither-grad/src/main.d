module main;

import blue_noise;
import deband;

extern(C) @nogc nothrow:

private __gshared ubyte[FRAME_PIXELS] g_src_plane;
private __gshared ubyte[FRAME_PIXELS] g_dst_plane;

private ulong fnv1a64_bytes(ulong h, const(ubyte)* data, uint len) {
    for (uint i = 0; i < len; i++) {
        h ^= cast(ulong)data[i];
        h *= 1099511628211UL;
    }
    return h;
}

private bool verifyBlueNoiseLut() {
    uint sum = 0;
    for (uint i = 0; i < 4096; i++) {
        if (BLUE_NOISE_64X64[i] >= 4096) return false;
        sum += BLUE_NOISE_64X64[i];
    }
    // Exact sum of 0..4095 is 4095 * 4096 / 2 = 8386560
    return sum == 8386560u;
}

private void synthBandedScene(uint planeIdx, uint frameIdx) {
    // Smooth quantized 8-bit twilight sky & shadow ramp (classic banding)
    // plus a crisp foreground silhouette rectangle that debanding must preserve!
    float baseLo = (planeIdx == 0) ? 18.0f : (planeIdx == 1 ? 114.0f : 132.0f);
    float span = (planeIdx == 0) ? 62.0f : (planeIdx == 1 ? 26.0f : -22.0f);

    uint boxX0 = 156u + (frameIdx * 3u);
    uint boxX1 = boxX0 + 36u;
    uint boxY0 = 76u;
    uint boxY1 = 114u;

    for (uint y = 0; y < FRAME_H; y++) {
        float ny = cast(float)y / cast(float)(FRAME_H - 1);
        for (uint x = 0; x < FRAME_W; x++) {
            float nx = cast(float)x / cast(float)(FRAME_W - 1);
            float val;
            if (x >= boxX0 && x < boxX1 && y >= boxY0 && y < boxY1) {
                val = (planeIdx == 0) ? 215.0f : 128.0f;
            } else {
                float grad = baseLo + span * (0.65f * ny + 0.35f * nx + 0.03f * cast(float)frameIdx);
                // 8-bit quantization creates visible contour steps (~4 px wide bands)
                val = grad;
            }
            int q = cast(int)(val + 0.5f);
            if (q < 0) q = 0;
            if (q > 255) q = 255;
            g_src_plane[y * FRAME_W + x] = cast(ubyte)q;
        }
    }
}

ulong benchmark() {
    if (!verifyBlueNoiseLut()) return 0xDEAD0001UL;

    ulong digest = 0xcbf29ce484222325UL;
    DebandParams params;
    params.iterations = 3;
    params.threshold = 4.5f;
    params.range = 18.0f;
    params.grain = 1.25f;

    for (uint frame = 0; frame < 4u; frame++) {
        for (uint plane = 0; plane < 3u; plane++) {
            synthBandedScene(plane, frame);
            debandAndDitherPlane(g_src_plane.ptr, g_dst_plane.ptr, plane, frame, params);

            // Verify crisp foreground box edge was NOT smeared out
            if (plane == 0u) {
                uint cx = 156u + frame * 3u + 18u;
                uint cy = 95u;
                if (g_dst_plane[cy * FRAME_W + cx] < 200u) {
                    return 0xDEAD0002UL | frame;
                }
            }

            digest = fnv1a64_bytes(digest, g_dst_plane.ptr, FRAME_PIXELS);
        }
    }

    return digest;
}
