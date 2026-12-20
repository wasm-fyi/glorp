module deband;

import blue_noise;

extern(C) @nogc nothrow:

enum uint FRAME_W = 240;
enum uint FRAME_H = 136;
enum uint FRAME_PIXELS = FRAME_W * FRAME_H;

struct DebandParams {
    uint iterations;
    float threshold;  // normalized to [0, 255] units
    float range;      // base max tap radius in pixels
    float grain;      // blue-noise TPDF dither amplitude in 8-bit LSBs
}

private float cosApprox(float x) {
    // Reduce to [-pi, pi]
    enum float PI = 3.14159265359f;
    enum float TWO_PI = 6.28318530718f;
    int k = cast(int)(x / TWO_PI);
    float r = x - cast(float)k * TWO_PI;
    if (r > PI) r -= TWO_PI;
    if (r < -PI) r += TWO_PI;
    float r2 = r * r;
    return 1.0f - r2 * (0.5f - r2 * (1.0f / 24.0f - r2 / 720.0f));
}

private float sinApprox(float x) {
    return cosApprox(x - 1.57079632679f);
}

private float sqrtApprox(float x) {
    if (x <= 0.0f) return 0.0f;
    float m = x;
    float s = 1.0f;
    while (m >= 4.0f) { m *= 0.25f; s *= 2.0f; }
    while (m < 0.25f) { m *= 4.0f; s *= 0.5f; }
    float g = 0.5f * (1.0f + m);
    for (int i = 0; i < 5; i++) g = 0.5f * (g + m / g);
    return g * s;
}

pragma(inline, true)
private uint clampCoord(int v, int limit) {
    if (v < 0) return 0;
    if (v >= limit) return cast(uint)(limit - 1);
    return cast(uint)v;
}

pragma(inline, true)
private float fabsF(float x) {
    return x < 0.0f ? -x : x;
}

pragma(inline, true)
private float maxF(float a, float b) {
    return a > b ? a : b;
}

pragma(inline, true)
private uint hashCoord(uint x, uint y, uint iter, uint seed) {
    uint h = x * 374761393u + y * 668265263u + iter * 2246822519u + seed * 3266489917u;
    h = (h ^ (h >> 13)) * 1274126177u;
    return h ^ (h >> 16);
}

void debandAndDitherPlane(
    const(ubyte)* src,
    ubyte* dst,
    uint planeIdx,
    uint frameSeed,
    DebandParams params
) {
    immutable float[3] radMult = [0.65f, 1.0f, 1.55f];

    for (uint y = 0; y < FRAME_H; y++) {
        for (uint x = 0; x < FRAME_W; x++) {
            float orig = cast(float)src[y * FRAME_W + x];
            float col = orig;

            uint iters = params.iterations > 3u ? 3u : params.iterations;
            for (uint it = 0; it < iters; it++) {
                uint h = hashCoord(x, y, it, frameSeed);
                float u0 = cast(float)(h & 0xFFFFu) / 65536.0f;
                float u1 = cast(float)((h >> 16) & 0xFFFFu) / 65536.0f;

                float r = params.range * radMult[it] * sqrtApprox(0.15f + 0.85f * u0);
                float angle = u1 * 1.57079632679f; // [0, pi/2], 4-tap rotation covers all quadrants
                int dx = cast(int)(r * cosApprox(angle) + 0.5f);
                int dy = cast(int)(r * sinApprox(angle) + 0.5f);

                int ix = cast(int)x;
                int iy = cast(int)y;
                float t0 = cast(float)src[clampCoord(iy + dy, FRAME_H) * FRAME_W + clampCoord(ix + dx, FRAME_W)];
                float t1 = cast(float)src[clampCoord(iy - dy, FRAME_H) * FRAME_W + clampCoord(ix - dx, FRAME_W)];
                float t2 = cast(float)src[clampCoord(iy + dx, FRAME_H) * FRAME_W + clampCoord(ix - dy, FRAME_W)];
                float t3 = cast(float)src[clampCoord(iy - dx, FRAME_H) * FRAME_W + clampCoord(ix + dy, FRAME_W)];

                float avg = 0.25f * (t0 + t1 + t2 + t3);
                float diffAvg = fabsF(col - avg);
                float diffMax = maxF(
                    maxF(fabsF(col - t0), fabsF(col - t1)),
                    maxF(fabsF(col - t2), fabsF(col - t3))
                );

                // Smooth threshold ramp: full blend inside flat bands, preserves sharp edges
                float thr = params.threshold * (1.0f + 0.25f * cast(float)it);
                float thrMid = thr * 0.5f;
                if (diffAvg < thr && diffMax < thr * 1.65f) {
                    float w = 1.0f;
                    if (diffAvg > thrMid) {
                        w = (thr - diffAvg) / (thr - thrMid);
                    }
                    col = col + w * (avg - col);
                }
            }

            // Triangular PDF 64x64 blue-noise dither prior to 8-bit quantization
            float bn = sampleBlueNoiseTpdf(x, y, planeIdx + frameSeed);
            float outF = col + bn * params.grain;
            int outI = cast(int)(outF + 0.5f);
            if (outI < 0) outI = 0;
            if (outI > 255) outI = 255;
            dst[y * FRAME_W + x] = cast(ubyte)outI;
        }
    }
}
