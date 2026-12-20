module math3d;

import ldc.intrinsics : llvm_sqrt, llvm_fabs;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    auto d = cast(ubyte*)dst;
    auto s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) {
        asm @nogc nothrow { ""; }
        d[i] = s[i];
    }
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    auto d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) {
        asm @nogc nothrow { ""; }
        d[i] = v;
    }
    return dst;
}

enum float PI = 3.14159265358979323846f;
enum float INV_PI = 0.31830988618379067154f;

struct Vec3 {
    float x;
    float y;
    float z;
}

pragma(inline, true)
Vec3 v3(float x, float y, float z) {
    return Vec3(x, y, z);
}

pragma(inline, true)
Vec3 v3_add(Vec3 a, Vec3 b) {
    return Vec3(a.x + b.x, a.y + b.y, a.z + b.z);
}

pragma(inline, true)
Vec3 v3_sub(Vec3 a, Vec3 b) {
    return Vec3(a.x - b.x, a.y - b.y, a.z - b.z);
}

pragma(inline, true)
Vec3 v3_mul(Vec3 a, Vec3 b) {
    return Vec3(a.x * b.x, a.y * b.y, a.z * b.z);
}

pragma(inline, true)
Vec3 v3_scale(Vec3 a, float s) {
    return Vec3(a.x * s, a.y * s, a.z * s);
}

pragma(inline, true)
float v3_dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

pragma(inline, true)
Vec3 v3_cross(Vec3 a, Vec3 b) {
    return Vec3(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

pragma(inline, true)
float sqrt_f(float x) {
    return x > 0.0f ? llvm_sqrt(x) : 0.0f;
}

pragma(inline, true)
double sqrt_d(double x) {
    return x > 0.0 ? llvm_sqrt(x) : 0.0;
}

pragma(inline, true)
float fabs_f(float x) {
    return llvm_fabs(x);
}

pragma(inline, true)
float clamp_f(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

pragma(inline, true)
float lerpf(float a, float b, float t) {
    return a + (b - a) * t;
}

pragma(inline, true)
Vec3 v3_lerp(Vec3 a, Vec3 b, float t) {
    return Vec3(lerpf(a.x, b.x, t), lerpf(a.y, b.y, t), lerpf(a.z, b.z, t));
}

pragma(inline, true)
Vec3 v3_norm(Vec3 a) {
    float len2 = v3_dot(a, a);
    if (len2 <= 1e-20f) return Vec3(0.0f, 1.0f, 0.0f);
    float inv = 1.0f / sqrt_f(len2);
    return Vec3(a.x * inv, a.y * inv, a.z * inv);
}

pragma(inline, true)
int floor_to_int(float x) {
    int i = cast(int)x;
    return (cast(float)i > x) ? (i - 1) : i;
}

float sin_f(float x) {
    // Range reduction to [-pi, pi]
    const float two_pi = 6.28318530717958647692f;
    float k = cast(float)floor_to_int((x + PI) / two_pi);
    x -= k * two_pi;
    if (x > 1.57079632679f) x = PI - x;
    else if (x < -1.57079632679f) x = -PI - x;
    float x2 = x * x;
    return x * (1.0f + x2 * (-0.16666667f + x2 * (0.008333331f + x2 * (-0.000198409f + x2 * 2.752556e-6f))));
}

float cos_f(float x) {
    return sin_f(x + 1.57079632679f);
}

float exp_f(float x) {
    x = clamp_f(x, -20.0f, 20.0f);
    const float ln2 = 0.6931471805599453f;
    int k = floor_to_int(x / ln2 + 0.5f);
    float r = x - cast(float)k * ln2;
    float r2 = r * r;
    float er = 1.0f + r + 0.5f * r2 + (r2 * r) * (0.16666667f + r * (0.041666668f + r * 0.008333334f));
    // Multiply by 2^k via integer exponent adjustment
    float pow2 = 1.0f;
    if (k > 0) {
        for (int i = 0; i < k; i++) pow2 *= 2.0f;
    } else if (k < 0) {
        for (int i = 0; i < -k; i++) pow2 *= 0.5f;
    }
    return er * pow2;
}

float pow_f(float base, float exp_val) {
    if (base <= 0.0f) return 0.0f;
    // Fast natural log via range reduction + atanh series
    int e2 = 0;
    float m = base;
    while (m >= 2.0f) { m *= 0.5f; e2++; }
    while (m < 1.0f)  { m *= 2.0f; e2--; }
    float y = (m - 1.0f) / (m + 1.0f);
    float y2 = y * y;
    float ln_m = 2.0f * y * (1.0f + y2 * (0.33333333f + y2 * (0.2f + y2 * (0.14285714f + y2 * 0.11111111f))));
    float lnx = ln_m + cast(float)e2 * 0.6931471805599453f;
    return exp_f(exp_val * lnx);
}

float atan2_f(float y, float x) {
    float ax = fabs_f(x);
    float ay = fabs_f(y);
    if (ax == 0.0f && ay == 0.0f) return 0.0f;
    float a = (ax < ay) ? (ax / ay) : (ay / ax);
    float s = a * a;
    float r = ((-0.0464964749f * s + 0.15931422f) * s - 0.327622764f) * s * a + a;
    if (ay > ax) r = 1.57079632679f - r;
    if (x < 0.0f) r = PI - r;
    if (y < 0.0f) r = -r;
    return r;
}
