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
int4 splatI4(int v) {
    int4 r = v;
    return r;
}

pragma(inline, true)
float4 selectF4(int4 mask, float4 a, float4 b) {
    int4 ia = cast(int4)a;
    int4 ib = cast(int4)b;
    return cast(float4)((mask & ia) | (~mask & ib));
}

pragma(inline, true)
int4 selectI4(int4 mask, int4 a, int4 b) {
    return (mask & a) | (~mask & b);
}

pragma(inline, true)
float4 minF4(float4 a, float4 b) {
    int4 m = greaterMask!float4(b, a); // a < b
    return selectF4(m, a, b);
}

pragma(inline, true)
float4 maxF4(float4 a, float4 b) {
    int4 m = greaterMask!float4(a, b); // a > b
    return selectF4(m, a, b);
}

pragma(inline, true)
float4 absF4(float4 a) {
    uint4 u = cast(uint4)a;
    u &= 0x7FFFFFFFu;
    return cast(float4)u;
}

pragma(inline, true)
void cross4(
    float4 ax, float4 ay, float4 az,
    float4 bx, float4 by, float4 bz,
    out float4 rx, out float4 ry, out float4 rz
) {
    rx = ay * bz - az * by;
    ry = az * bx - ax * bz;
    rz = ax * by - ay * bx;
}

pragma(inline, true)
float4 dot4(
    float4 ax, float4 ay, float4 az,
    float4 bx, float4 by, float4 bz
) {
    return ax * bx + ay * by + az * bz;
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

struct AABB {
    @nogc nothrow:
    Vec3 bmin;
    Vec3 bmax;

    static AABB empty() {
        return AABB(Vec3(1e30f, 1e30f, 1e30f), Vec3(-1e30f, -1e30f, -1e30f));
    }

    void expand(Vec3 p) {
        bmin.x = fminf_s(bmin.x, p.x);
        bmin.y = fminf_s(bmin.y, p.y);
        bmin.z = fminf_s(bmin.z, p.z);
        bmax.x = fmaxf_s(bmax.x, p.x);
        bmax.y = fmaxf_s(bmax.y, p.y);
        bmax.z = fmaxf_s(bmax.z, p.z);
    }

    void expandBox(AABB o) {
        bmin.x = fminf_s(bmin.x, o.bmin.x);
        bmin.y = fminf_s(bmin.y, o.bmin.y);
        bmin.z = fminf_s(bmin.z, o.bmin.z);
        bmax.x = fmaxf_s(bmax.x, o.bmax.x);
        bmax.y = fmaxf_s(bmax.y, o.bmax.y);
        bmax.z = fmaxf_s(bmax.z, o.bmax.z);
    }

    float surfaceArea() const {
        float dx = fmaxf_s(0.0f, bmax.x - bmin.x);
        float dy = fmaxf_s(0.0f, bmax.y - bmin.y);
        float dz = fmaxf_s(0.0f, bmax.z - bmin.z);
        return 2.0f * (dx * dy + dy * dz + dz * dx);
    }
}
