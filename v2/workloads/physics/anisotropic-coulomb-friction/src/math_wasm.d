module math_wasm;

import core.simd;

@nogc nothrow:

pragma(inline, true)
float4 vec4(float x, float y, float z, float w) {
    float4 r = void;
    r[0] = x;
    r[1] = y;
    r[2] = z;
    r[3] = w;
    return r;
}

pragma(inline, true)
float4 splat4(float v) {
    float4 r = v;
    return r;
}

pragma(inline, true)
float dot3Simd(float4 a, float4 b) {
    float4 p = a * b;
    return p[0] + p[1] + p[2];
}

pragma(inline, true)
float4 cross3Simd(float4 a, float4 b) {
    return vec4(
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
        0.0f
    );
}

pragma(inline, true)
double fabsD(double x) {
    return x < 0.0 ? -x : x;
}

pragma(inline, true)
float fabsF(float x) {
    return x < 0.0f ? -x : x;
}

double sqrtD(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    foreach (_; 0 .. 14) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

double cosD(double x) {
    enum double PI = 3.14159265358979323846;
    enum double TWO_PI = 6.28318530717958647692;
    enum double INV_TWO_PI = 0.15915494309189533577;
    long turns = cast(long)(x * INV_TWO_PI);
    x -= cast(double)turns * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    double sign = 1.0;
    if (x > PI * 0.5) { x = PI - x; sign = -1.0; }
    else if (x < -PI * 0.5) { x = -PI - x; sign = -1.0; }
    double x2 = x * x;
    return sign * (1.0 + x2 * (-0.5 + x2 * (0.0416666666666667 + x2 * (-0.0013888888888889 + x2 * 0.0000248015873016))));
}

double sinD(double x) {
    return cosD(x - 1.5707963267948966);
}

double expD(double x) {
    if (x < -40.0) return 0.0;
    if (x > 40.0) x = 40.0;
    // Scale by 2^k so |x/2^k| <= 0.25, then Taylor + squaring
    double r = x * 0.0625;
    double t = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 + r * (1.0 / 120.0 + r / 720.0)))));
    t = t * t;
    t = t * t;
    t = t * t;
    t = t * t;
    return t;
}

pragma(inline, true)
long roundI64(double x) {
    return x >= 0.0 ? cast(long)(x + 0.5) : cast(long)(x - 0.5);
}

pragma(inline, true)
ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}
