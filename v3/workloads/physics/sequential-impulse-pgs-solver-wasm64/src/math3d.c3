module math3d;

// 4-lane SIMD float vector: lanes [0,1,2] = (x,y,z), lane [3] = 0.0 (or w for Quat)
alias Vec4 = float[<4>];

struct Mat3
{
    Vec4 c0; // column 0 (x,y,z,0)
    Vec4 c1; // column 1 (x,y,z,0)
    Vec4 c2; // column 2 (x,y,z,0)
}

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

// Deterministic IEEE-754 f32 sqrt (zero host/libm imports, bit-exact across V8 & Wasmtime)
fn float f32_sqrt(float x)
{
    if (x <= 0.0f) return 0.0f;
    uint i = f32_to_bits(x);
    // Initial approximation via bit-level exponent halving
    uint approx_bits = (i >> 1) + 0x1FC00000;
    float y = bits_to_f32(approx_bits);
    // 4 Newton-Raphson iterations converge to full 24-bit significand precision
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

fn Vec4 vec4_zero() @inline
{
    return { 0.0f, 0.0f, 0.0f, 0.0f };
}

fn Vec4 vec4_splat3(float s) @inline
{
    return { s, s, s, 0.0f };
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
    // SIMD-friendly cross product using 4-lane vector arithmetic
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

fn Vec4 vec3_norm(Vec4 v) @inline
{
    float l2 = vec3_len_sq(v);
    if (l2 <= 1e-12f) return { 0.0f, 1.0f, 0.0f, 0.0f };
    float inv = 1.0f / f32_sqrt(l2);
    return vec4_scale(v, inv);
}

fn Vec4 vec4_abs(Vec4 v) @inline
{
    return { f32_abs(v[0]), f32_abs(v[1]), f32_abs(v[2]), f32_abs(v[3]) };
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

// Orthonormal tangent basis (t1, t2) from unit normal n (Frisvad/Duff style)
fn void build_tangent_basis(Vec4 n, Vec4* t1_out, Vec4* t2_out)
{
    Vec4 up = f32_abs(n[1]) < 0.9f ? vec3(0.0f, 1.0f, 0.0f) : vec3(1.0f, 0.0f, 0.0f);
    Vec4 t1 = vec3_norm(vec3_cross(up, n));
    Vec4 t2 = vec3_cross(n, t1);
    *t1_out = t1;
    *t2_out = t2;
}

// Quaternion stored as Vec4: (x, y, z, w)
fn Vec4 quat_identity() @inline
{
    return { 0.0f, 0.0f, 0.0f, 1.0f };
}

fn Vec4 quat_norm(Vec4 q) @inline
{
    Vec4 p = q * q;
    float l2 = p[0] + p[1] + p[2] + p[3];
    if (l2 <= 1e-12f) return quat_identity();
    float inv = 1.0f / f32_sqrt(l2);
    return vec4_scale(q, inv);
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

fn Vec4 quat_integrate(Vec4 q, Vec4 omega, float dt) @inline
{
    Vec4 wq = { omega[0], omega[1], omega[2], 0.0f };
    Vec4 dq = quat_mul(wq, q);
    Vec4 next = q + vec4_scale(dq, 0.5f * dt);
    return quat_norm(next);
}

fn Mat3 quat_to_mat3(Vec4 q)
{
    float x = q[0];
    float y = q[1];
    float z = q[2];
    float w = q[3];
    float xx = x * x;
    float yy = y * y;
    float zz = z * z;
    float xy = x * y;
    float xz = x * z;
    float yz = y * z;
    float wx = w * x;
    float wy = w * y;
    float wz = w * z;

    Mat3 m;
    m.c0 = { 1.0f - 2.0f * (yy + zz), 2.0f * (xy + wz),        2.0f * (xz - wy),        0.0f };
    m.c1 = { 2.0f * (xy - wz),        1.0f - 2.0f * (xx + zz), 2.0f * (yz + wx),        0.0f };
    m.c2 = { 2.0f * (xz + wy),        2.0f * (yz - wx),        1.0f - 2.0f * (xx + yy), 0.0f };
    return m;
}

fn Vec4 mat3_mul_vec(Mat3* m, Vec4 v) @inline
{
    return vec4_scale(m.c0, v[0]) + vec4_scale(m.c1, v[1]) + vec4_scale(m.c2, v[2]);
}

fn Vec4 mat3_mul_transpose_vec(Mat3* m, Vec4 v) @inline
{
    return { vec3_dot(m.c0, v), vec3_dot(m.c1, v), vec3_dot(m.c2, v), 0.0f };
}

fn Mat3 mat3_world_inertia(Mat3* rot, Vec4 local_inv_diag)
{
    // R * diag(local_inv_diag) * R^T
    Vec4 sc0 = vec4_scale(rot.c0, local_inv_diag[0]);
    Vec4 sc1 = vec4_scale(rot.c1, local_inv_diag[1]);
    Vec4 sc2 = vec4_scale(rot.c2, local_inv_diag[2]);

    Mat3 out;
    out.c0 = vec4_scale(sc0, rot.c0[0]) + vec4_scale(sc1, rot.c1[0]) + vec4_scale(sc2, rot.c2[0]);
    out.c1 = vec4_scale(sc0, rot.c0[1]) + vec4_scale(sc1, rot.c1[1]) + vec4_scale(sc2, rot.c2[1]);
    out.c2 = vec4_scale(sc0, rot.c0[2]) + vec4_scale(sc1, rot.c1[2]) + vec4_scale(sc2, rot.c2[2]);
    return out;
}

fn Vec4 mat3_col(Mat3* m, int idx) @inline
{
    if (idx == 0) return m.c0;
    if (idx == 1) return m.c1;
    return m.c2;
}

fn float vec_lane(Vec4 v, int idx) @inline
{
    if (idx == 0) return v[0];
    if (idx == 1) return v[1];
    return v[2];
}

// Pure deterministic sin/cos via range reduction & degree-7 minimax polynomial
const float PI      = 3.14159265358979323846f;
const float TWO_PI  = 6.28318530717958647692f;
const float HALF_PI = 1.57079632679489661923f;

fn float f32_sin(float x)
{
    // Reduce to [-PI, PI]
    int k = (int)(x / TWO_PI);
    float r = x - (float)k * TWO_PI;
    if (r > PI) r -= TWO_PI;
    if (r < -PI) r += TWO_PI;
    if (r > HALF_PI) r = PI - r;
    if (r < -HALF_PI) r = -PI - r;
    float r2 = r * r;
    return r * (1.0f + r2 * (-0.16666667f + r2 * (0.008333331f + r2 * (-0.000198409f))));
}

fn float f32_cos(float x)
{
    return f32_sin(x + HALF_PI);
}

fn Vec4 quat_from_axis_angle(Vec4 axis, float angle)
{
    Vec4 a = vec3_norm(axis);
    float half = 0.5f * angle;
    float s = f32_sin(half);
    float c = f32_cos(half);
    return { a[0] * s, a[1] * s, a[2] * s, c };
}

fn ulong mix64(ulong x) @inline
{
    x += 0x9E3779B97F4A7C15;
    x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9;
    x = (x ^ (x >> 27)) * 0x94D049BB133111EB;
    return x ^ (x >> 31);
}

// Canonicalize -0.0 to +0.0 before hashing float bits
fn uint canonical_f32_bits(float f) @inline
{
    float c = f + 0.0f;
    return f32_to_bits(c);
}
