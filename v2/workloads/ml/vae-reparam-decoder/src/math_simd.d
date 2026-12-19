module math_simd;

import core.simd;

@nogc nothrow:

pragma(inline, true)
float4 splat4(float v) {
    float4 r = v;
    return r;
}

pragma(inline, true)
float splitmixUnit(ulong* state) {
    *state += 0x9E3779B97F4A7C15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    z = z ^ (z >> 31);
    return cast(float)(cast(uint)(z >> 40)) / 16777216.0f;
}

float sqrtfPure(float x) {
    if (x <= 0.0f) return 0.0f;
    int i = *cast(int*)&x;
    i = 0x1fbd1df5 + (i >> 1);
    float y = *cast(float*)&i;
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    return y;
}

float expfPure(float x) {
    if (x > 20.0f) return 485165195.0f;
    if (x < -20.0f) return 0.0f;
    enum float INV_LN2 = 1.4426950408889634f;
    enum float LN2_HI  = 0.693145751953125f;
    enum float LN2_LO  = 1.4286068203094172e-6f;
    float kf = cast(float)(cast(int)(x * INV_LN2 + (x >= 0.0f ? 0.5f : -0.5f)));
    int k = cast(int)kf;
    float r = (x - kf * LN2_HI) - kf * LN2_LO;
    float p = 1.0f + r * (1.0f + r * (0.5f + r * (0.16666667f + r * (0.041666668f + r * 0.008333334f))));
    int bits = (k + 127) << 23;
    return p * (*cast(float*)&bits);
}

float logfPure(float x) {
    if (x <= 1e-12f) return -27.631021f;
    int exp2 = 0;
    while (x >= 2.0f) { x *= 0.5f; exp2++; }
    while (x < 1.0f)  { x *= 2.0f; exp2--; }
    float y = (x - 1.0f) / (x + 1.0f);
    float y2 = y * y;
    float lnx = 2.0f * y * (1.0f + y2 * (1.0f / 3.0f + y2 * (1.0f / 5.0f + y2 * (1.0f / 7.0f + y2 / 9.0f))));
    return lnx + cast(float)exp2 * 0.69314718056f;
}

float cosfPure(float x) {
    enum float PI = 3.14159265358979323846f;
    enum float TWO_PI = 6.28318530717958647692f;
    enum float INV_TWO_PI = 0.15915494309189533577f;
    int turns = cast(int)(x * INV_TWO_PI);
    x -= cast(float)turns * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    float sign = 1.0f;
    if (x > PI * 0.5f) { x = PI - x; sign = -1.0f; }
    else if (x < -PI * 0.5f) { x = -PI - x; sign = -1.0f; }
    float x2 = x * x;
    return sign * (1.0f + x2 * (-0.5f + x2 * (0.041666667f + x2 * (-0.0013888889f + x2 * 0.000024801587f))));
}

float sinfPure(float x) {
    return cosfPure(x - 1.5707963267948966f);
}

pragma(inline, true)
float silufPure(float x) {
    return x / (1.0f + expfPure(-x));
}

pragma(inline, true)
float tanhfPure(float x) {
    if (x > 9.0f) return 1.0f;
    if (x < -9.0f) return -1.0f;
    float e2 = expfPure(2.0f * x);
    return (e2 - 1.0f) / (e2 + 1.0f);
}

void boxMullerPair(ulong* rng, float* z0, float* z1) {
    float u1 = splitmixUnit(rng);
    if (u1 < 1e-6f) u1 = 1e-6f;
    float u2 = splitmixUnit(rng);
    float r = sqrtfPure(-2.0f * logfPure(u1));
    float theta = 6.28318530717958647692f * u2;
    *z0 = r * cosfPure(theta);
    *z1 = r * sinfPure(theta);
}
