module aces_pipeline;

import core.simd;
import aces_math;

@nogc nothrow:

enum int WIDTH = 256;
enum int HEIGHT = 128;
enum int NUM_PIXELS = WIDTH * HEIGHT;
enum int NUM_VEC4 = NUM_PIXELS / 4;

// SoA HDR AP0 buffers (4 pixels per SIMD128 lane), = void keeps them in BSS
__gshared float4[NUM_VEC4] gHdrR = void;
__gshared float4[NUM_VEC4] gHdrG = void;
__gshared float4[NUM_VEC4] gHdrB = void;

__gshared float4[NUM_VEC4] gSdrR = void;
__gshared float4[NUM_VEC4] gSdrG = void;
__gshared float4[NUM_VEC4] gSdrB = void;

void generateWideGamutHDR() {
    for (int y = 0; y < HEIGHT; ++y) {
        float fy = cast(float)y / cast(float)(HEIGHT - 1);
        for (int x = 0; x < WIDTH; x += 4) {
            int vIdx = (y * WIDTH + x) >> 2;
            float4 vr, vg, vb;
            foreach (lane; 0 .. 4) {
                float fx = cast(float)(x + lane) / cast(float)(WIDTH - 1);
                // 16-stop HDR ramp + intense specular highlights + chromatic primaries
                float ev = -4.0f + 10.0f * fx; // 2^-4 to 2^6 (0.0625 to 64.0)
                float baseL = expF(ev * 0.69314718f);

                float dx = fx - 0.72f;
                float dy = fy - 0.35f;
                float sun = 42.0f * expF(-(dx * dx + dy * dy) * 32.0f);

                float hue = fx * 6.2831853f + fy * 2.1f;
                float r = baseL * (0.55f + 0.45f * sinF(hue)) + sun * 1.1f;
                float g = baseL * (0.55f + 0.45f * sinF(hue + 2.0943951f)) + sun * 0.92f;
                float b = baseL * (0.55f + 0.45f * sinF(hue + 4.1887902f)) + sun * 0.68f;

                // Neutral gray ramp on bottom 16 rows to test hue preservation
                if (y >= HEIGHT - 16) {
                    r = g = b = baseL;
                }
                vr[lane] = r;
                vg[lane] = g;
                vb[lane] = b;
            }
            gHdrR[vIdx] = vr;
            gHdrG[vIdx] = vg;
            gHdrB[vIdx] = vb;
        }
    }
}

void runACESFilmicTonemap() {
    // Exact ACES AP0 -> AP1 3x3 matrix (Stephen Hill / ACES 1.0)
    const float4 m00 = splat4( 1.4514393161f);
    const float4 m01 = splat4(-0.2365107469f);
    const float4 m02 = splat4(-0.2149285693f);
    const float4 m10 = splat4(-0.0765537734f);
    const float4 m11 = splat4( 1.1762296998f);
    const float4 m12 = splat4(-0.0996759264f);
    const float4 m20 = splat4( 0.0083161484f);
    const float4 m21 = splat4(-0.0060324498f);
    const float4 m22 = splat4( 0.9977163014f);

    // Exact ACES AP1 -> Rec.709/sRGB (D60->D65 adapted) 3x3 matrix
    const float4 o00 = splat4( 1.60475f);
    const float4 o01 = splat4(-0.53108f);
    const float4 o02 = splat4(-0.07367f);
    const float4 o10 = splat4(-0.10208f);
    const float4 o11 = splat4( 1.10813f);
    const float4 o12 = splat4(-0.00605f);
    const float4 o20 = splat4(-0.00327f);
    const float4 o21 = splat4(-0.07276f);
    const float4 o22 = splat4( 1.07602f);

    // RRT+ODT rational spline constants
    const float4 cA1 = splat4(0.0245786f);
    const float4 cA0 = splat4(0.000090537f);
    const float4 cB2 = splat4(0.983729f);
    const float4 cB1 = splat4(0.4329510f);
    const float4 cB0 = splat4(0.238081f);

    // Glow / highlight desaturation constants
    const float4 wR = splat4(0.2722287f);
    const float4 wG = splat4(0.6740818f);
    const float4 wB = splat4(0.0536895f);
    const float4 exposure = splat4(1.0f / 0.6f); // ACES pre-exposure scale

    for (int i = 0; i < NUM_VEC4; ++i) {
        float4 r0 = gHdrR[i] * exposure;
        float4 g0 = gHdrG[i] * exposure;
        float4 b0 = gHdrB[i] * exposure;

        // 1. AP0 -> AP1 gamut transform
        float4 r1 = max4(m00 * r0 + m01 * g0 + m02 * b0, splat4(0.0f));
        float4 g1 = max4(m10 * r0 + m11 * g0 + m12 * b0, splat4(0.0f));
        float4 b1 = max4(m20 * r0 + m21 * g0 + m22 * b0, splat4(0.0f));

        // 2. RRT sweetening: subtle saturation compression at high luminance
        float4 lum = wR * r1 + wG * g1 + wB * b1;
        float4 satScale = splat4(0.96f);
        r1 = lum + (r1 - lum) * satScale;
        g1 = lum + (g1 - lum) * satScale;
        b1 = lum + (b1 - lum) * satScale;

        // 3. RRT + ODT rational curve evaluation: (v*(v + A1) - A0) / (v*(B2*v + B1) + B0)
        float4 tr = (r1 * (r1 + cA1) - cA0) / (r1 * (cB2 * r1 + cB1) + cB0);
        float4 tg = (g1 * (g1 + cA1) - cA0) / (g1 * (cB2 * g1 + cB1) + cB0);
        float4 tb = (b1 * (b1 + cA1) - cA0) / (b1 * (cB2 * b1 + cB1) + cB0);

        // 4. AP1 -> Rec.709/sRGB (D60 -> D65)
        float4 sr = o00 * tr + o01 * tg + o02 * tb;
        float4 sg = o10 * tr + o11 * tg + o12 * tb;
        float4 sb = o20 * tr + o21 * tg + o22 * tb;

        // 5. sRGB OETF transfer curve
        gSdrR[i] = srgbOetf4(sr);
        gSdrG[i] = srgbOetf4(sg);
        gSdrB[i] = srgbOetf4(sb);
    }
}

ulong hashTonemappedBuffer() {
    ulong h = fnv1aInit();
    uint[16] hist;
    foreach (ref bin; hist) bin = 0;

    ulong sumR = 0, sumG = 0, sumB = 0;
    for (int i = 0; i < NUM_VEC4; ++i) {
        float4 vr = gSdrR[i];
        float4 vg = gSdrG[i];
        float4 vb = gSdrB[i];
        foreach (lane; 0 .. 4) {
            uint qr = cast(uint)(vr[lane] * 1023.0f + 0.5f);
            uint qg = cast(uint)(vg[lane] * 1023.0f + 0.5f);
            uint qb = cast(uint)(vb[lane] * 1023.0f + 0.5f);
            sumR += qr;
            sumG += qg;
            sumB += qb;
            uint bin = (qg >> 6) & 15;
            hist[bin]++;
            if ((i & 3) == 0) {
                ulong packed = (cast(ulong)qr << 20) | (cast(ulong)qg << 10) | cast(ulong)qb;
                h = fnv1aU64(h, packed);
            }
        }
    }

    h = fnv1aU64(h, sumR);
    h = fnv1aU64(h, sumG);
    h = fnv1aU64(h, sumB);
    foreach (b; hist) h = fnv1aU64(h, b);
    return h;
}
