module vec_math;

import ldc.intrinsics : llvm_sqrt, llvm_floor;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

struct Vec3 {
    float x;
    float y;
    float z;
}

pragma(inline, true)
float fast_sqrtf(float x) {
    return llvm_sqrt(x);
}

pragma(inline, true)
int fast_floori(float x) {
    return cast(int)llvm_floor(x);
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
Vec3 v3_scale(Vec3 a, float s) {
    return Vec3(a.x * s, a.y * s, a.z * s);
}

pragma(inline, true)
float v3_dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

pragma(inline, true)
float v3_len_sq(Vec3 a) {
    return a.x * a.x + a.y * a.y + a.z * a.z;
}

pragma(inline, true)
Vec3 v3_limit(Vec3 v, float max_len) {
    float lsq = v.x * v.x + v.y * v.y + v.z * v.z;
    if (lsq > max_len * max_len && lsq > 1e-12f) {
        float inv = max_len / fast_sqrtf(lsq);
        return Vec3(v.x * inv, v.y * inv, v.z * inv);
    }
    return v;
}

pragma(inline, true)
Vec3 v3_set_mag(Vec3 v, float mag) {
    float lsq = v.x * v.x + v.y * v.y + v.z * v.z;
    if (lsq > 1e-12f) {
        float inv = mag / fast_sqrtf(lsq);
        return Vec3(v.x * inv, v.y * inv, v.z * inv);
    }
    return Vec3(0.0f, 0.0f, 0.0f);
}

float approx_sin(float x) {
    enum float TWO_PI = 6.28318530718f;
    enum float PI = 3.14159265359f;
    int k = cast(int)(x / TWO_PI);
    x -= cast(float)k * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    float x2 = x * x;
    return x * (1.0f - x2 * (1.0f / 6.0f - x2 * (1.0f / 120.0f - x2 / 5040.0f)));
}

float approx_cos(float x) {
    return approx_sin(x + 1.57079632679f);
}
