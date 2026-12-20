module math3d;

alias Vec4 = float[<4>];

struct Aabb
{
    Vec4 min;
    Vec4 max;
}

union F32Bits
{
    float f;
    uint u;
}

fn uint f32_to_bits(float f) @inline
{
    F32Bits b;
    b.f = f;
    return b.u;
}

fn float bits_to_f32(uint u) @inline
{
    F32Bits b;
    b.u = u;
    return b.f;
}

fn float f32_abs(float x) @inline
{
    return bits_to_f32(f32_to_bits(x) & 0x7FFFFFFF);
}

fn float f32_min(float a, float b) @inline
{
    return a < b ? a : b;
}

fn float f32_max(float a, float b) @inline
{
    return a > b ? a : b;
}

fn float f32_clamp(float x, float lo, float hi) @inline
{
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

fn Vec4 vec3(float x, float y, float z) @inline
{
    return { x, y, z, 0.0f };
}

fn Vec4 vec4_min(Vec4 a, Vec4 b) @inline
{
    return { f32_min(a[0], b[0]), f32_min(a[1], b[1]), f32_min(a[2], b[2]), 0.0f };
}

fn Vec4 vec4_max(Vec4 a, Vec4 b) @inline
{
    return { f32_max(a[0], b[0]), f32_max(a[1], b[1]), f32_max(a[2], b[2]), 0.0f };
}

fn float vec3_dot(Vec4 a, Vec4 b) @inline
{
    Vec4 p = a * b;
    return p[0] + p[1] + p[2];
}

fn Vec4 vec3_cross(Vec4 a, Vec4 b) @inline
{
    return {
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
        0.0f
    };
}

fn float f32_sqrt(float x)
{
    if (x <= 0.0f) return 0.0f;
    uint i = f32_to_bits(x);
    float y = bits_to_f32((i >> 1) + 0x1FC00000);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    return y;
}

fn float f32_sin(float x)
{
    const float TWO_PI = 6.283185307179586f;
    const float PI = 3.141592653589793f;
    const float HALF_PI = 1.5707963267948966f;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    if (x > HALF_PI) { x = PI - x; }
    else if (x < -HALF_PI) { x = -PI - x; }
    float x2 = x * x;
    return x * (1.0f + x2 * (-0.16666667f + x2 * (0.008333334f + x2 * (-0.0001984127f + x2 * 2.7557319e-6f))));
}

fn float f32_cos(float x)
{
    return f32_sin(x + 1.5707963267948966f);
}

fn Aabb aabb_empty() @inline
{
    Aabb b;
    b.min = { 1e30f, 1e30f, 1e30f, 0.0f };
    b.max = { -1e30f, -1e30f, -1e30f, 0.0f };
    return b;
}

fn Aabb aabb_union(Aabb a, Aabb b) @inline
{
    Aabb out;
    out.min = vec4_min(a.min, b.min);
    out.max = vec4_max(a.max, b.max);
    return out;
}

fn void aabb_grow_point(Aabb* a, Vec4 p) @inline
{
    a.min = vec4_min(a.min, p);
    a.max = vec4_max(a.max, p);
}

fn float aabb_half_area(Aabb a) @inline
{
    Vec4 e = a.max - a.min;
    if (e[0] < 0.0f || e[1] < 0.0f || e[2] < 0.0f) return 0.0f;
    return e[0] * e[1] + e[1] * e[2] + e[2] * e[0];
}

fn uint clz32(uint x) @inline
{
    if (x == 0) return 32;
    uint n = 0;
    if ((x & 0xFFFF0000) == 0) { n += 16; x <<= 16; }
    if ((x & 0xFF000000) == 0) { n += 8;  x <<= 8; }
    if ((x & 0xF0000000) == 0) { n += 4;  x <<= 4; }
    if ((x & 0xC0000000) == 0) { n += 2;  x <<= 2; }
    if ((x & 0x80000000) == 0) { n += 1; }
    return n;
}
