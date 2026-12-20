module aces_math;

import core.simd;

@nogc nothrow:

pragma(inline, true)
float4 splat4(float v) {
    float4 r;
    r[0] = v; r[1] = v; r[2] = v; r[3] = v;
    return r;
}

pragma(inline, true)
float4 clamp4(float4 v, float lo, float hi) {
    float4 r;
    foreach (k; 0 .. 4) {
        float x = v[k];
        r[k] = x < lo ? lo : (x > hi ? hi : x);
    }
    return r;
}

pragma(inline, true)
float4 max4(float4 a, float4 b) {
    float4 r;
    foreach (k; 0 .. 4) r[k] = a[k] > b[k] ? a[k] : b[k];
    return r;
}

pragma(inline, true)
float4 min4(float4 a, float4 b) {
    float4 r;
    foreach (k; 0 .. 4) r[k] = a[k] < b[k] ? a[k] : b[k];
    return r;
}

float sqrtF(float x) {
    if (x <= 0.0f) return 0.0f;
    union FB { float f; uint u; }
    FB fb;
    fb.f = x;
    fb.u = (fb.u >> 1) + 0x1FBD1DF5U;
    float y = fb.f;
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    return y;
}

float expF(float x) {
    if (x < -80.0f) return 0.0f;
    if (x > 80.0f) x = 80.0f;
    enum float LN2 = 0.69314718056f;
    int k = cast(int)(x / LN2 + (x >= 0.0f ? 0.5f : -0.5f));
    float r = x - cast(float)k * LN2;
    float sum = 1.0f;
    float term = 1.0f;
    for (int n = 1; n <= 8; ++n) {
        term *= r / cast(float)n;
        sum += term;
    }
    union FB { float f; uint u; }
    int eb = k + 127;
    if (eb <= 0) return 0.0f;
    if (eb >= 255) return sum * 1e30f;
    FB sc;
    sc.u = (cast(uint)eb) << 23;
    return sum * sc.f;
}

float sinF(float x) {
    enum float PI = 3.14159265359f;
    enum float TWO_PI = 6.28318530718f;
    enum float HALF_PI = 1.57079632679f;
    int k = cast(int)(x / TWO_PI);
    x -= cast(float)k * TWO_PI;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    if (x > HALF_PI) x = PI - x;
    else if (x < -HALF_PI) x = -PI - x;
    float x2 = x * x;
    return x * (1.0f - x2 * (1.0f / 6.0f - x2 * (1.0f / 120.0f - x2 / 5040.0f)));
}

float cosF(float x) {
    return sinF(x + 1.57079632679f);
}

/// Fast accurate sRGB OETF (linear [0,1] -> sRGB [0,1]) via piecewise + rational 1/2.4 curve
pragma(inline, true)
float4 srgbOetf4(float4 c) {
    float4 clamped = clamp4(c, 0.0f, 1.0f);
    float4 out4;
    foreach (k; 0 .. 4) {
        float x = clamped[k];
        if (x <= 0.0031308f) {
            out4[k] = 12.92f * x;
        } else {
            // Accurate approximation of x^(1/2.4) = x^(5/12):
            // Use sqrt(x) and cbrt-like refinement or fast log/exp
            float sx = sqrtF(x);
            float qx = sqrtF(sx); // x^0.25
            // x^(5/12) = x^0.4166667; refine via Newton on y^12 = x^5 -> y = (7y + 5*x^5/y^11)/12
            // Actually exp2/log2 or exp/log is super clean:
            // Or 2-step Newton on f(y) = y^2.4 - x? Wait: y^(12/5) = x -> y^12 = x^5
            float x2 = x * x;
            float x5 = x2 * x2 * x;
            float y = sx * 0.55f + qx * 0.45f; // close initial guess on [0.003, 1]
            foreach (_; 0 .. 4) {
                float y2 = y * y;
                float y4 = y2 * y2;
                float y8 = y4 * y4;
                float y11 = y8 * y2 * y;
                if (y11 > 1e-18f) {
                    y = (11.0f * y + x5 / y11) * (1.0f / 12.0f);
                }
            }
            out4[k] = 1.055f * y - 0.055f;
        }
    }
    return clamp4(out4, 0.0f, 1.0f);
}

pragma(inline, true)
ulong fnv1aInit() {
    return 14695981039346656037UL;
}

pragma(inline, true)
ulong fnv1aU64(ulong h, ulong v) {
    foreach (s; 0 .. 8) {
        h ^= (v >> (s * 8)) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}
