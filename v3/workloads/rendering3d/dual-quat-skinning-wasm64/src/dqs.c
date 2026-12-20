#include "dqs.h"
#include <math.h>

static inline Vec3 v3_add(Vec3 a, Vec3 b) {
    return (Vec3){a.x + b.x, a.y + b.y, a.z + b.z};
}

static inline Vec3 v3_scale(Vec3 v, float s) {
    return (Vec3){v.x * s, v.y * s, v.z * s};
}

static inline Vec3 v3_cross(Vec3 a, Vec3 b) {
    return (Vec3){
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}

static inline float v3_dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

Quat quat_from_axis_angle(Vec3 axis, float angle_rad) {
    float l2 = v3_dot(axis, axis);
    float inv = (l2 > 1e-12f) ? (1.0f / sqrtf(l2)) : 0.0f;
    float half = angle_rad * 0.5f;
    float s = sinf(half) * inv;
    return (Quat){cosf(half), axis.x * s, axis.y * s, axis.z * s};
}

Quat quat_mul(Quat a, Quat b) {
    return (Quat){
        a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
        a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w
    };
}

float quat_dot(Quat a, Quat b) {
    return a.w * b.w + a.x * b.x + a.y * b.y + a.z * b.z;
}

Vec3 quat_rotate(Quat q, Vec3 v) {
    Vec3 qv = {q.x, q.y, q.z};
    Vec3 t = v3_scale(v3_cross(qv, v), 2.0f);
    return v3_add(v, v3_add(v3_scale(t, q.w), v3_cross(qv, t)));
}

DualQuat dq_identity(void) {
    return (DualQuat){{1.0f, 0.0f, 0.0f, 0.0f}, {0.0f, 0.0f, 0.0f, 0.0f}};
}

DualQuat dq_from_rt(Quat r, Vec3 t) {
    Quat tq = {0.0f, t.x * 0.5f, t.y * 0.5f, t.z * 0.5f};
    return (DualQuat){r, quat_mul(tq, r)};
}

DualQuat dq_mul(DualQuat a, DualQuat b) {
    Quat r = quat_mul(a.real, b.real);
    Quat d0 = quat_mul(a.real, b.dual);
    Quat d1 = quat_mul(a.dual, b.real);
    Quat d = {d0.w + d1.w, d0.x + d1.x, d0.y + d1.y, d0.z + d1.z};
    return (DualQuat){r, d};
}

DualQuat dq_conjugate(DualQuat dq) {
    return (DualQuat){
        {dq.real.w, -dq.real.x, -dq.real.y, -dq.real.z},
        {dq.dual.w, -dq.dual.x, -dq.dual.y, -dq.dual.z}
    };
}

DualQuat dq_normalize(DualQuat dq) {
    float n2 = quat_dot(dq.real, dq.real);
    if (n2 < 1e-12f) {
        return dq_identity();
    }
    float inv = 1.0f / sqrtf(n2);
    Quat r = {dq.real.w * inv, dq.real.x * inv, dq.real.y * inv, dq.real.z * inv};
    Quat d = {dq.dual.w * inv, dq.dual.x * inv, dq.dual.y * inv, dq.dual.z * inv};
    float rd = quat_dot(r, d);
    d.w -= rd * r.w;
    d.x -= rd * r.x;
    d.y -= rd * r.y;
    d.z -= rd * r.z;
    return (DualQuat){r, d};
}

DualQuat dq_blend4(const DualQuat *palette, const uint8_t joints[4], const float weights[4]) {
    DualQuat q0 = palette[joints[0]];
    Quat pivot = q0.real;
    float w0 = weights[0];

    Quat sum_r = {q0.real.w * w0, q0.real.x * w0, q0.real.y * w0, q0.real.z * w0};
    Quat sum_d = {q0.dual.w * w0, q0.dual.x * w0, q0.dual.y * w0, q0.dual.z * w0};

    for (int k = 1; k < 4; k++) {
        float w = weights[k];
        if (w <= 0.0f) continue;
        DualQuat qk = palette[joints[k]];
        // Shortest-path antipodal hemisphere check
        if (quat_dot(pivot, qk.real) < 0.0f) {
            w = -w;
        }
        sum_r.w += qk.real.w * w;
        sum_r.x += qk.real.x * w;
        sum_r.y += qk.real.y * w;
        sum_r.z += qk.real.z * w;

        sum_d.w += qk.dual.w * w;
        sum_d.x += qk.dual.x * w;
        sum_d.y += qk.dual.y * w;
        sum_d.z += qk.dual.z * w;
    }

    return dq_normalize((DualQuat){sum_r, sum_d});
}

Vec3 dq_transform_point(DualQuat dq, Vec3 p) {
    Vec3 r_xyz = {dq.real.x, dq.real.y, dq.real.z};
    Vec3 d_xyz = {dq.dual.x, dq.dual.y, dq.dual.z};
    Vec3 rotated = quat_rotate(dq.real, p);
    // Translation t = 2 * (q_d * conj(q_r)).xyz
    Vec3 c1 = v3_scale(d_xyz, dq.real.w);
    Vec3 c2 = v3_scale(r_xyz, dq.dual.w);
    Vec3 c3 = v3_cross(r_xyz, d_xyz);
    Vec3 trans = {
        2.0f * (c1.x - c2.x + c3.x),
        2.0f * (c1.y - c2.y + c3.y),
        2.0f * (c1.z - c2.z + c3.z)
    };
    return v3_add(rotated, trans);
}

Vec3 dq_transform_normal(DualQuat dq, Vec3 n) {
    return quat_rotate(dq.real, n);
}

Vec3 lbs_blend_point(const DualQuat *palette, const uint8_t joints[4], const float weights[4], Vec3 p) {
    Vec3 out = {0.0f, 0.0f, 0.0f};
    for (int k = 0; k < 4; k++) {
        if (weights[k] <= 0.0f) continue;
        Vec3 tp = dq_transform_point(palette[joints[k]], p);
        out.x += tp.x * weights[k];
        out.y += tp.y * weights[k];
        out.z += tp.z * weights[k];
    }
    return out;
}
