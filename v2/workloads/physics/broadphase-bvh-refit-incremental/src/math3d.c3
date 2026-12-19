module math3d;

alias Vec4 = float[<4>];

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

fn float f32_sqrt(float x)
{
    if (x <= 0.0f) return 0.0f;
    uint i = f32_to_bits(x);
    uint approx = (i >> 1) + 0x1FC00000;
    float y = bits_to_f32(approx);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    return y;
}

fn Vec4 vec3(float x, float y, float z) @inline
{
    return { x, y, z, 0.0f };
}

fn Vec4 vec4_splat(float s) @inline
{
    return { s, s, s, s };
}

fn Vec4 vec4_min(Vec4 a, Vec4 b) @inline
{
    return {
        f32_min(a[0], b[0]),
        f32_min(a[1], b[1]),
        f32_min(a[2], b[2]),
        f32_min(a[3], b[3])
    };
}

fn Vec4 vec4_max(Vec4 a, Vec4 b) @inline
{
    return {
        f32_max(a[0], b[0]),
        f32_max(a[1], b[1]),
        f32_max(a[2], b[2]),
        f32_max(a[3], b[3])
    };
}

fn float vec3_dot(Vec4 a, Vec4 b) @inline
{
    Vec4 p = a * b;
    return p[0] + p[1] + p[2];
}

fn float vec3_len(Vec4 v) @inline
{
    return f32_sqrt(vec3_dot(v, v));
}

fn bool aabb_overlaps(Vec4 a_min, Vec4 a_max, Vec4 b_min, Vec4 b_max) @inline
{
    if (a_max[0] < b_min[0] || a_min[0] > b_max[0]) return false;
    if (a_max[1] < b_min[1] || a_min[1] > b_max[1]) return false;
    if (a_max[2] < b_min[2] || a_min[2] > b_max[2]) return false;
    return true;
}

fn bool aabb_contains(Vec4 outer_min, Vec4 outer_max, Vec4 inner_min, Vec4 inner_max) @inline
{
    if (inner_min[0] < outer_min[0] || inner_max[0] > outer_max[0]) return false;
    if (inner_min[1] < outer_min[1] || inner_max[1] > outer_max[1]) return false;
    if (inner_min[2] < outer_min[2] || inner_max[2] > outer_max[2]) return false;
    return true;
}
