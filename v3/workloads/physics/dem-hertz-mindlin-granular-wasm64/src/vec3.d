module vec3;

import core.simd;

@nogc nothrow:

pragma(LDC_intrinsic, "llvm.sqrt.f32")
float sqrtf32(float x);

pragma(LDC_intrinsic, "llvm.fabs.f32")
float fabsf32(float x);

pragma(inline, true)
float4 splat4(float v) {
    float4 r = v;
    return r;
}

pragma(inline, true)
float4 make4(float x, float y, float z, float w = 0.0f) {
    float4 r = void;
    r[0] = x;
    r[1] = y;
    r[2] = z;
    r[3] = w;
    return r;
}

pragma(inline, true)
float dot3(float4 a, float4 b) {
    float4 p = a * b;
    return p[0] + p[1] + p[2];
}

pragma(inline, true)
float lenSq3(float4 v) {
    return dot3(v, v);
}

pragma(inline, true)
float len3(float4 v) {
    return sqrtf32(dot3(v, v));
}

pragma(inline, true)
float4 cross3(float4 a, float4 b) {
    return make4(
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
        0.0f
    );
}

pragma(inline, true)
int floorToInt(float x) {
    int i = cast(int) x;
    return (cast(float) i > x) ? (i - 1) : i;
}
