module math_simd;

import core.simd;
import ldc.intrinsics;
import ldc.simd;

@nogc nothrow:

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
float4 load4(const(float)* ptr) {
    return loadUnaligned!float4(ptr);
}

pragma(inline, true)
void store4(float* ptr, float4 v) {
    storeUnaligned!float4(v, ptr);
}

pragma(inline, true)
float4 abs4(float4 v) {
    int4 mask = splatI4(0x7FFFFFFF);
    return cast(float4)(cast(int4)v & mask);
}

pragma(inline, true)
float4 min4(float4 a, float4 b) {
    return select4(cmpLt4(a, b), a, b);
}

pragma(inline, true)
float4 max4(float4 a, float4 b) {
    return select4(cmpGt4(a, b), a, b);
}

pragma(inline, true)
int4 cmpGt4(float4 a, float4 b) {
    return greaterMask!float4(a, b);
}

pragma(inline, true)
int4 cmpLt4(float4 a, float4 b) {
    return greaterMask!float4(b, a);
}

pragma(inline, true)
float4 select4(int4 mask, float4 a, float4 b) {
    int4 ia = cast(int4)a;
    int4 ib = cast(int4)b;
    return cast(float4)((ia & mask) | (ib & ~mask));
}

pragma(inline, true)
float4 sqrt4(float4 v) {
    return llvm_sqrt(v);
}

pragma(inline, true)
float scalarSqrt(float x) {
    if (x <= 0.0f) return 0.0f;
    return llvm_sqrt(x);
}

pragma(inline, true)
uint f32Bits(float x) {
    union U { float f; uint u; }
    U u;
    u.f = x;
    return u.u;
}
