module math3d;

import core.simd;
import ldc.simd;
import ldc.intrinsics;

extern(C) @nogc nothrow {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* glorp_calloc(size_t nmemb, size_t size);
    void glorp_free(void* ptr);
    double sin(double x);
    double cos(double x);
    double tan(double x);
    float sinf(float x);
    float cosf(float x);
    float powf(float x, float y);
}

@nogc nothrow:

pragma(LDC_intrinsic, "llvm.wasm.bitmask.v4i32")
uint llvmWasmBitmask4(int4 v);

pragma(inline, true)
float4 splat4(float v) {
    float4 r = v;
    return r;
}

pragma(inline, true)
float4 selectF4(int4 mask, float4 a, float4 b) {
    return cast(float4)((mask & cast(int4)a) | (~mask & cast(int4)b));
}

pragma(inline, true)
float4 minF4(float4 a, float4 b) {
    return selectF4(greaterMask!float4(b, a), a, b);
}

pragma(inline, true)
float4 maxF4(float4 a, float4 b) {
    return selectF4(greaterMask!float4(a, b), a, b);
}

pragma(inline, true)
float4 clampF4(float4 x, float lo, float hi) {
    return minF4(splat4(hi), maxF4(splat4(lo), x));
}

pragma(inline, true)
float4 absF4(float4 a) {
    uint4 u = cast(uint4)a;
    u &= 0x7FFFFFFFu;
    return cast(float4)u;
}

// Fast Jimenez polynomial acos approximation for SIMD128 [-1, 1] -> [0, PI]
pragma(inline, true)
float4 fastAcos4(float4 x) {
    float4 ax = absF4(clampF4(x, -1.0f, 1.0f));
    float4 res = splat4(-0.156583f) * ax + splat4(1.570796f);
    float4 oneMinusAx = maxF4(splat4(0.0f), splat4(1.0f) - ax);
    float4 sq = float4.init;
    for (int i = 0; i < 4; i++) {
        sq[i] = llvm_sqrt(oneMinusAx[i]);
    }
    res = res * sq;
    int4 neg = greaterMask!float4(splat4(0.0f), x);
    return selectF4(neg, splat4(3.14159265f) - res, res);
}

struct Vec3 {
    @nogc nothrow:
    float x, y, z;

    Vec3 opBinary(string op)(Vec3 b) const if (op == "+") {
        return Vec3(x + b.x, y + b.y, z + b.z);
    }
    Vec3 opBinary(string op)(Vec3 b) const if (op == "-") {
        return Vec3(x - b.x, y - b.y, z - b.z);
    }
    Vec3 opBinary(string op)(float s) const if (op == "*") {
        return Vec3(x * s, y * s, z * s);
    }
    Vec3 opBinary(string op)(Vec3 b) const if (op == "*") {
        return Vec3(x * b.x, y * b.y, z * b.z);
    }
}

float dot3(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

Vec3 cross3(Vec3 a, Vec3 b) {
    return Vec3(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

Vec3 norm3(Vec3 v) {
    float l2 = dot3(v, v);
    if (l2 < 1e-12f) return Vec3(0.0f, 1.0f, 0.0f);
    float inv = 1.0f / llvm_sqrt(l2);
    return Vec3(v.x * inv, v.y * inv, v.z * inv);
}

float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

float fminf_s(float a, float b) { return a < b ? a : b; }
float fmaxf_s(float a, float b) { return a > b ? a : b; }
float sqrtf_s(float x) { return llvm_sqrt(x); }
