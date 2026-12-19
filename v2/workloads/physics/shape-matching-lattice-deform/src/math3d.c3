module math3d;

alias Vec4 = float[<4>];

struct Mat3
{
    Vec4 c0;
    Vec4 c1;
    Vec4 c2;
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

fn float f32_cbrt(float x)
{
    if (x == 0.0f) return 0.0f;
    float sign = x < 0.0f ? -1.0f : 1.0f;
    float ax = f32_abs(x);
    uint i = f32_to_bits(ax);
    uint approx = i / 3 + 0x2A517D3C;
    float y = bits_to_f32(approx);
    y = (2.0f * y + ax / (y * y)) * (1.0f / 3.0f);
    y = (2.0f * y + ax / (y * y)) * (1.0f / 3.0f);
    y = (2.0f * y + ax / (y * y)) * (1.0f / 3.0f);
    y = (2.0f * y + ax / (y * y)) * (1.0f / 3.0f);
    return sign * y;
}

fn Vec4 vec3(float x, float y, float z) @inline
{
    return { x, y, z, 0.0f };
}

fn Vec4 vec4_zero() @inline
{
    return { 0.0f, 0.0f, 0.0f, 0.0f };
}

fn Vec4 vec4_scale(Vec4 v, float s) @inline
{
    Vec4 sv = { s, s, s, s };
    return v * sv;
}

fn float vec3_dot(Vec4 a, Vec4 b) @inline
{
    Vec4 p = a * b;
    return p[0] + p[1] + p[2];
}

fn Vec4 vec3_cross(Vec4 a, Vec4 b) @inline
{
    Vec4 a_yzx = { a[1], a[2], a[0], 0.0f };
    Vec4 b_zxy = { b[2], b[0], b[1], 0.0f };
    Vec4 a_zxy = { a[2], a[0], a[1], 0.0f };
    Vec4 b_yzx = { b[1], b[2], b[0], 0.0f };
    return a_yzx * b_zxy - a_zxy * b_yzx;
}

fn float vec3_len_sq(Vec4 v) @inline
{
    return vec3_dot(v, v);
}

fn float vec3_len(Vec4 v) @inline
{
    return f32_sqrt(vec3_len_sq(v));
}

fn Vec4 quat_identity() @inline
{
    return { 0.0f, 0.0f, 0.0f, 1.0f };
}

fn Vec4 quat_norm(Vec4 q)
{
    Vec4 sq = q * q;
    float n2 = sq[0] + sq[1] + sq[2] + sq[3];
    if (n2 < 1e-12f) return quat_identity();
    return vec4_scale(q, 1.0f / f32_sqrt(n2));
}

fn Vec4 quat_mul(Vec4 a, Vec4 b) @inline
{
    return {
        a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
        a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
        a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
        a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2]
    };
}

fn Vec4 quat_from_axis_angle(Vec4 axis, float angle)
{
    float l = vec3_len(axis);
    if (l < 1e-8f) return quat_identity();
    float half = 0.5f * angle;
    // Taylor-Padé sin/cos or iterative; compute via simple range-reduced series
    float h2 = half * half;
    float s = half * (1.0f - h2 * (1.0f / 6.0f) + h2 * h2 * (1.0f / 120.0f));
    float c = 1.0f - h2 * 0.5f + h2 * h2 * (1.0f / 24.0f);
    float inv = s / l;
    return quat_norm({ axis[0] * inv, axis[1] * inv, axis[2] * inv, c });
}

fn Mat3 mat3_identity() @inline
{
    Mat3 m;
    m.c0 = { 1.0f, 0.0f, 0.0f, 0.0f };
    m.c1 = { 0.0f, 1.0f, 0.0f, 0.0f };
    m.c2 = { 0.0f, 0.0f, 1.0f, 0.0f };
    return m;
}

fn Mat3 quat_to_mat3(Vec4 q)
{
    float x = q[0]; float y = q[1]; float z = q[2]; float w = q[3];
    float xx = x * x; float yy = y * y; float zz = z * z;
    float xy = x * y; float xz = x * z; float yz = y * z;
    float wx = w * x; float wy = w * y; float wz = w * z;

    Mat3 m;
    m.c0 = { 1.0f - 2.0f * (yy + zz), 2.0f * (xy + wz), 2.0f * (xz - wy), 0.0f };
    m.c1 = { 2.0f * (xy - wz), 1.0f - 2.0f * (xx + zz), 2.0f * (yz + wx), 0.0f };
    m.c2 = { 2.0f * (xz + wy), 2.0f * (yz - wx), 1.0f - 2.0f * (xx + yy), 0.0f };
    return m;
}

fn Vec4 mat3_mul_vec(Mat3* m, Vec4 v) @inline
{
    return vec4_scale(m.c0, v[0]) + vec4_scale(m.c1, v[1]) + vec4_scale(m.c2, v[2]);
}

fn Vec4 mat3_transpose_mul_vec(Mat3* m, Vec4 v) @inline
{
    return {
        vec3_dot(m.c0, v),
        vec3_dot(m.c1, v),
        vec3_dot(m.c2, v),
        0.0f
    };
}

fn Mat3 mat3_mul(Mat3* a, Mat3* b)
{
    Mat3 r;
    r.c0 = mat3_mul_vec(a, b.c0);
    r.c1 = mat3_mul_vec(a, b.c1);
    r.c2 = mat3_mul_vec(a, b.c2);
    return r;
}

fn float mat3_det(Mat3* m)
{
    return vec3_dot(m.c0, vec3_cross(m.c1, m.c2));
}

fn Mat3 mat3_inverse(Mat3* m)
{
    Vec4 r0 = vec3_cross(m.c1, m.c2);
    Vec4 r1 = vec3_cross(m.c2, m.c0);
    Vec4 r2 = vec3_cross(m.c0, m.c1);
    float det = vec3_dot(m.c0, r0);
    if (f32_abs(det) < 1e-10f) return mat3_identity();
    float inv_det = 1.0f / det;

    Mat3 inv;
    inv.c0 = { r0[0] * inv_det, r1[0] * inv_det, r2[0] * inv_det, 0.0f };
    inv.c1 = { r0[1] * inv_det, r1[1] * inv_det, r2[1] * inv_det, 0.0f };
    inv.c2 = { r0[2] * inv_det, r1[2] * inv_det, r2[2] * inv_det, 0.0f };
    return inv;
}

// Muller-Bender (2016) iterative quaternion polar decomposition A = R * S
// Warm-started from previous frame's quaternion q for rapid convergence.
fn void extract_rotation(Mat3* a, Vec4* q_io, int max_iters)
{
    Vec4 q = *q_io;
    for (int iter = 0; iter < max_iters; iter++)
    {
        Mat3 r = quat_to_mat3(q);
        Vec4 num = vec3_cross(r.c0, a.c0) + vec3_cross(r.c1, a.c1) + vec3_cross(r.c2, a.c2);
        float den = f32_abs(vec3_dot(r.c0, a.c0) + vec3_dot(r.c1, a.c1) + vec3_dot(r.c2, a.c2)) + 1.0e-7f;
        Vec4 omega = vec4_scale(num, 1.0f / den);
        float w = vec3_len(omega);
        if (w < 1.0e-6f) break;
        // Exponential map dq = [sin(w/2) * (omega/w), cos(w/2)]
        float half = 0.5f * w;
        if (half > 1.0f) half = 1.0f;
        float h2 = half * half;
        float s = half * (1.0f - h2 * (1.0f / 6.0f) + h2 * h2 * (1.0f / 120.0f));
        float c = 1.0f - h2 * 0.5f + h2 * h2 * (1.0f / 24.0f);
        Vec4 dq = { omega[0] * (s / w), omega[1] * (s / w), omega[2] * (s / w), c };
        q = quat_norm(quat_mul(dq, q));
    }
    *q_io = q;
}
