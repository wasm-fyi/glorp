module math3d;

const float PI = 3.141592653589793;
const float TWO_PI = 6.283185307179586;
const float HALF_PI = 1.5707963267948966;

struct Vec3 {
    float x;
    float y;
    float z;
}

struct Quat {
    float x;
    float y;
    float z;
    float w;
}

struct Mat4 {
    float[16] m;
}

fn float abs_f(float x) @inline {
    return x < 0.0f ? -x : x;
}

fn float sqrt_f(float x) {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 10; i++) {
        g = 0.5f * (g + x / g);
    }
    return g;
}

fn float sin_f(float x) {
    // Range-reduce to [-PI, PI]
    float k = (float)((int)(x / TWO_PI));
    float y = x - k * TWO_PI;
    if (y > PI) y -= TWO_PI;
    if (y < -PI) y += TWO_PI;
    // Fold to [-HALF_PI, HALF_PI]
    if (y > HALF_PI) y = PI - y;
    if (y < -HALF_PI) y = -PI - y;
    float y2 = y * y;
    return y * (1.0f - y2 * (0.16666667f - y2 * (0.008333333f - y2 * (0.0001984127f - y2 * 2.755732e-6f))));
}

fn float cos_f(float x) {
    return sin_f(x + HALF_PI);
}

fn float acos_f(float x) {
    float cx = x;
    if (cx < -1.0f) cx = -1.0f;
    if (cx > 1.0f) cx = 1.0f;
    float ax = abs_f(cx);
    // Abramowitz & Stegun fast acos approximation (max error ~6e-5, monotonic)
    float ret = -0.0187293f;
    ret = ret * ax + 0.0742610f;
    ret = ret * ax - 0.2121144f;
    ret = ret * ax + 1.5707288f;
    ret = ret * sqrt_f(1.0f - ax);
    return cx < 0.0f ? (PI - ret) : ret;
}

fn Vec3 vec3_add(Vec3 a, Vec3 b) @inline {
    return { a.x + b.x, a.y + b.y, a.z + b.z };
}

fn Vec3 vec3_lerp(Vec3 a, Vec3 b, float t) @inline {
    return {
        a.x + (b.x - a.x) * t,
        a.y + (b.y - a.y) * t,
        a.z + (b.z - a.z) * t
    };
}

fn float vec3_len(Vec3 v) @inline {
    return sqrt_f(v.x * v.x + v.y * v.y + v.z * v.z);
}

fn Quat quat_identity() @inline {
    return { 0.0f, 0.0f, 0.0f, 1.0f };
}

fn float quat_dot(Quat a, Quat b) @inline {
    return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
}

fn Quat quat_normalize(Quat q) {
    float n2 = quat_dot(q, q);
    if (n2 < 1e-12f) return quat_identity();
    float inv = 1.0f / sqrt_f(n2);
    return { q.x * inv, q.y * inv, q.z * inv, q.w * inv };
}

fn Quat quat_from_axis_angle(Vec3 axis, float angle_rad) {
    float len = vec3_len(axis);
    if (len < 1e-7f) return quat_identity();
    float half = angle_rad * 0.5f;
    float s = sin_f(half) / len;
    return { axis.x * s, axis.y * s, axis.z * s, cos_f(half) };
}

fn Quat quat_slerp(Quat qa, Quat qb, float t) {
    Quat a = quat_normalize(qa);
    Quat b = quat_normalize(qb);
    float d = quat_dot(a, b);
    if (d < 0.0f) {
        b = { -b.x, -b.y, -b.z, -b.w };
        d = -d;
    }
    if (d > 0.9995f) {
        Quat r = {
            a.x + (b.x - a.x) * t,
            a.y + (b.y - a.y) * t,
            a.z + (b.z - a.z) * t,
            a.w + (b.w - a.w) * t
        };
        return quat_normalize(r);
    }
    float theta0 = acos_f(d);
    float theta = theta0 * t;
    float sin_theta0 = sin_f(theta0);
    if (abs_f(sin_theta0) < 1e-6f) return a;
    float s1 = sin_f(theta) / sin_theta0;
    float s0 = cos_f(theta) - d * s1;
    Quat out = {
        s0 * a.x + s1 * b.x,
        s0 * a.y + s1 * b.y,
        s0 * a.z + s1 * b.z,
        s0 * a.w + s1 * b.w
    };
    return quat_normalize(out);
}

fn Mat4 mat4_from_trs(Vec3 t, Quat r, Vec3 s) {
    float x = r.x;
    float y = r.y;
    float z = r.z;
    float w = r.w;
    float x2 = x + x;
    float y2 = y + y;
    float z2 = z + z;
    float xx = x * x2;
    float xy = x * y2;
    float xz = x * z2;
    float yy = y * y2;
    float yz = y * z2;
    float zz = z * z2;
    float wx = w * x2;
    float wy = w * y2;
    float wz = w * z2;

    Mat4 out;
    // Column-major 4x4 matrix (glTF convention)
    out.m[0]  = (1.0f - (yy + zz)) * s.x;
    out.m[1]  = (xy + wz) * s.x;
    out.m[2]  = (xz - wy) * s.x;
    out.m[3]  = 0.0f;

    out.m[4]  = (xy - wz) * s.y;
    out.m[5]  = (1.0f - (xx + zz)) * s.y;
    out.m[6]  = (yz + wx) * s.y;
    out.m[7]  = 0.0f;

    out.m[8]  = (xz + wy) * s.z;
    out.m[9]  = (yz - wx) * s.z;
    out.m[10] = (1.0f - (xx + yy)) * s.z;
    out.m[11] = 0.0f;

    out.m[12] = t.x;
    out.m[13] = t.y;
    out.m[14] = t.z;
    out.m[15] = 1.0f;
    return out;
}

fn Mat4 mat4_mul(Mat4* a, Mat4* b) {
    Mat4 r;
    for (int col = 0; col < 4; col++) {
        for (int row = 0; row < 4; row++) {
            r.m[col * 4 + row] =
                a.m[0 * 4 + row] * b.m[col * 4 + 0] +
                a.m[1 * 4 + row] * b.m[col * 4 + 1] +
                a.m[2 * 4 + row] * b.m[col * 4 + 2] +
                a.m[3 * 4 + row] * b.m[col * 4 + 3];
        }
    }
    return r;
}

fn Vec3 mat4_transform_point(Mat4* m, Vec3 p) {
    return {
        m.m[0] * p.x + m.m[4] * p.y + m.m[8]  * p.z + m.m[12],
        m.m[1] * p.x + m.m[5] * p.y + m.m[9]  * p.z + m.m[13],
        m.m[2] * p.x + m.m[6] * p.y + m.m[10] * p.z + m.m[14]
    };
}
