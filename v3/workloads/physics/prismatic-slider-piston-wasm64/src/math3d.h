#ifndef MATH3D_H
#define MATH3D_H

#include <math.h>
#include <stdint.h>

typedef struct {
    double x, y, z;
} Vec3;

typedef struct {
    double w, x, y, z;
} Quat;

typedef struct {
    double m[9]; /* row-major 3x3 */
} Mat3;

static inline Vec3 v3(double x, double y, double z) {
    Vec3 r = {x, y, z};
    return r;
}

static inline Vec3 v3_add(Vec3 a, Vec3 b) {
    return v3(a.x + b.x, a.y + b.y, a.z + b.z);
}

static inline Vec3 v3_sub(Vec3 a, Vec3 b) {
    return v3(a.x - b.x, a.y - b.y, a.z - b.z);
}

static inline Vec3 v3_scale(Vec3 a, double s) {
    return v3(a.x * s, a.y * s, a.z * s);
}

static inline Vec3 v3_neg(Vec3 a) {
    return v3(-a.x, -a.y, -a.z);
}

static inline double v3_dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

static inline Vec3 v3_cross(Vec3 a, Vec3 b) {
    return v3(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

static inline double v3_norm(Vec3 a) {
    return sqrt(v3_dot(a, a));
}

static inline Vec3 v3_normed(Vec3 a) {
    double n = v3_norm(a);
    return (n > 1e-15) ? v3_scale(a, 1.0 / n) : v3(1.0, 0.0, 0.0);
}

static inline Quat quat_id(void) {
    Quat q = {1.0, 0.0, 0.0, 0.0};
    return q;
}

static inline Quat quat_norm(Quat q) {
    double n = sqrt(q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z);
    if (n < 1e-15) return quat_id();
    double inv = 1.0 / n;
    Quat r = {q.w * inv, q.x * inv, q.y * inv, q.z * inv};
    return r;
}

static inline Quat quat_conj(Quat q) {
    Quat r = {q.w, -q.x, -q.y, -q.z};
    return r;
}

static inline Quat quat_mul(Quat a, Quat b) {
    Quat r = {
        a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
        a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w
    };
    return r;
}

static inline Quat quat_from_axis_angle(Vec3 axis, double angle) {
    Vec3 u = v3_normed(axis);
    double h = 0.5 * angle;
    double s = sin(h);
    Quat q = {cos(h), u.x * s, u.y * s, u.z * s};
    return q;
}

static inline Vec3 quat_rotate(Quat q, Vec3 v) {
    Vec3 qv = v3(q.x, q.y, q.z);
    Vec3 t = v3_scale(v3_cross(qv, v), 2.0);
    return v3_add(v, v3_add(v3_scale(t, q.w), v3_cross(qv, t)));
}

static inline Mat3 quat_to_mat3(Quat q) {
    double xx = q.x * q.x, yy = q.y * q.y, zz = q.z * q.z;
    double xy = q.x * q.y, xz = q.x * q.z, yz = q.y * q.z;
    double wx = q.w * q.x, wy = q.w * q.y, wz = q.w * q.z;
    Mat3 R = {{
        1.0 - 2.0 * (yy + zz), 2.0 * (xy - wz),       2.0 * (xz + wy),
        2.0 * (xy + wz),       1.0 - 2.0 * (xx + zz), 2.0 * (yz - wx),
        2.0 * (xz - wy),       2.0 * (yz + wx),       1.0 - 2.0 * (xx + yy)
    }};
    return R;
}

static inline Vec3 mat3_mul_vec(Mat3 A, Vec3 v) {
    return v3(
        A.m[0] * v.x + A.m[1] * v.y + A.m[2] * v.z,
        A.m[3] * v.x + A.m[4] * v.y + A.m[5] * v.z,
        A.m[6] * v.x + A.m[7] * v.y + A.m[8] * v.z
    );
}

static inline void orthonormal_basis(Vec3 u, Vec3 *t1, Vec3 *t2) {
    Vec3 ref = (fabs(u.x) < 0.8) ? v3(1.0, 0.0, 0.0) : v3(0.0, 1.0, 0.0);
    *t1 = v3_normed(v3_cross(u, ref));
    *t2 = v3_normed(v3_cross(u, *t1));
}

#endif
