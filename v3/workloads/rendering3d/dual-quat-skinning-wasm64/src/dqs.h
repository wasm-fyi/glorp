#ifndef DQS_H
#define DQS_H

#include <stdint.h>

typedef struct {
    float x, y, z;
} Vec3;

typedef struct {
    float w, x, y, z;
} Quat;

typedef struct {
    Quat real;
    Quat dual;
} DualQuat;

typedef struct {
    Vec3 rest_pos;
    Vec3 rest_norm;
    uint8_t joints[4];
    float weights[4];
} SkinVertex;

typedef struct {
    int32_t parent;
    Vec3 rest_local_pos;
    DualQuat inv_bind_dq;
} JointDef;

Quat quat_from_axis_angle(Vec3 axis, float angle_rad);
Quat quat_mul(Quat a, Quat b);
float quat_dot(Quat a, Quat b);
Vec3 quat_rotate(Quat q, Vec3 v);

DualQuat dq_identity(void);
DualQuat dq_from_rt(Quat r, Vec3 t);
DualQuat dq_mul(DualQuat a, DualQuat b);
DualQuat dq_conjugate(DualQuat dq);
DualQuat dq_normalize(DualQuat dq);
DualQuat dq_blend4(const DualQuat *palette, const uint8_t joints[4], const float weights[4]);
Vec3 dq_transform_point(DualQuat dq, Vec3 p);
Vec3 dq_transform_normal(DualQuat dq, Vec3 n);
Vec3 lbs_blend_point(const DualQuat *palette, const uint8_t joints[4], const float weights[4], Vec3 p);

#endif
