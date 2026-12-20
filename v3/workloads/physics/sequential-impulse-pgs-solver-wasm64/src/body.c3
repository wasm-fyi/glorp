module body;
import math3d;

const int MAX_BODIES = 96;
const int MAX_JOINTS = 64;

const int JOINT_BALL_SOCKET = 0;
const int JOINT_HINGE       = 1;
const int JOINT_DISTANCE    = 2;

struct Joint
{
    int type;
    int body_a;
    int body_b;
    Vec4 local_anchor_a;
    Vec4 local_anchor_b;
    Vec4 local_axis_a;   // Hinge axis in A's frame
    Vec4 local_axis_b;   // Hinge axis in B's frame
    float target_dist;   // For distance joint
    float compliance;    // Softness / CFM
    float warm_lambda0;
    float warm_lambda1;
    float warm_lambda2;
    float warm_lambda3;
    float warm_lambda4;
}

// SoA Rigid-Body Storage in linear memory
struct BodyWorld
{
    int count;
    int joint_count;

    Vec4[MAX_BODIES] pos;
    Vec4[MAX_BODIES] quat;
    Vec4[MAX_BODIES] lin_vel;
    Vec4[MAX_BODIES] ang_vel;
    Vec4[MAX_BODIES] half_extents;
    Vec4[MAX_BODIES] local_inv_inertia;

    Mat3[MAX_BODIES] rot;
    Mat3[MAX_BODIES] world_inv_inertia;
    Aabb[MAX_BODIES] aabb;

    float[MAX_BODIES] inv_mass;
    float[MAX_BODIES] friction;
    float[MAX_BODIES] restitution;
    uint[MAX_BODIES] flags; // bit 0 = static

    Joint[MAX_JOINTS] joints;

    Vec4 gravity;
    float lin_damping;
    float ang_damping;
}

fn void world_reset(BodyWorld* w)
{
    w.count = 0;
    w.joint_count = 0;
    w.gravity = math3d::vec3(0.0f, -9.81f, 0.0f);
    w.lin_damping = 0.015f;
    w.ang_damping = 0.03f;

    for (int i = 0; i < MAX_BODIES; i++)
    {
        w.pos[i] = math3d::vec4_zero();
        w.quat[i] = math3d::quat_identity();
        w.lin_vel[i] = math3d::vec4_zero();
        w.ang_vel[i] = math3d::vec4_zero();
        w.half_extents[i] = math3d::vec3(0.5f, 0.5f, 0.5f);
        w.local_inv_inertia[i] = math3d::vec4_zero();
        w.inv_mass[i] = 0.0f;
        w.friction[i] = 0.5f;
        w.restitution[i] = 0.1f;
        w.flags[i] = 0;
    }
}

fn void body_update_derived(BodyWorld* w, int idx)
{
    Mat3 r = math3d::quat_to_mat3(w.quat[idx]);
    w.rot[idx] = r;

    if (w.inv_mass[idx] > 0.0f)
    {
        w.world_inv_inertia[idx] = math3d::mat3_world_inertia(&r, w.local_inv_inertia[idx]);
    }
    else
    {
        Mat3 z;
        z.c0 = math3d::vec4_zero();
        z.c1 = math3d::vec4_zero();
        z.c2 = math3d::vec4_zero();
        w.world_inv_inertia[idx] = z;
    }

    // Tight world-space AABB from rotated box half-extents: |R| * h
    Vec4 h = w.half_extents[idx];
    Vec4 extent = math3d::vec4_scale(math3d::vec4_abs(r.c0), h[0])
                + math3d::vec4_scale(math3d::vec4_abs(r.c1), h[1])
                + math3d::vec4_scale(math3d::vec4_abs(r.c2), h[2]);
    Vec4 margin = math3d::vec3(0.02f, 0.02f, 0.02f);
    w.aabb[idx].min = w.pos[idx] - extent - margin;
    w.aabb[idx].max = w.pos[idx] + extent + margin;
}

fn int world_add_box(
    BodyWorld* w,
    Vec4 pos,
    Vec4 quat,
    Vec4 half_ext,
    float mass,
    float friction,
    float restitution
)
{
    if (w.count >= MAX_BODIES) return -1;
    int idx = w.count++;
    w.pos[idx] = pos;
    w.quat[idx] = math3d::quat_norm(quat);
    w.lin_vel[idx] = math3d::vec4_zero();
    w.ang_vel[idx] = math3d::vec4_zero();
    w.half_extents[idx] = half_ext;
    w.friction[idx] = friction;
    w.restitution[idx] = restitution;

    if (mass > 0.0f)
    {
        w.inv_mass[idx] = 1.0f / mass;
        float ex = 2.0f * half_ext[0];
        float ey = 2.0f * half_ext[1];
        float ez = 2.0f * half_ext[2];
        float ix = (mass / 12.0f) * (ey * ey + ez * ez);
        float iy = (mass / 12.0f) * (ex * ex + ez * ez);
        float iz = (mass / 12.0f) * (ex * ex + ey * ey);
        w.local_inv_inertia[idx] = math3d::vec3(1.0f / ix, 1.0f / iy, 1.0f / iz);
        w.flags[idx] = 0;
    }
    else
    {
        w.inv_mass[idx] = 0.0f;
        w.local_inv_inertia[idx] = math3d::vec4_zero();
        w.flags[idx] = 1;
    }

    body_update_derived(w, idx);
    return idx;
}

fn int world_add_ball_joint(BodyWorld* w, int a, int b, Vec4 world_anchor, float compliance)
{
    if (w.joint_count >= MAX_JOINTS) return -1;
    int j = w.joint_count++;
    w.joints[j].type = JOINT_BALL_SOCKET;
    w.joints[j].body_a = a;
    w.joints[j].body_b = b;
    w.joints[j].local_anchor_a = math3d::mat3_mul_transpose_vec(&w.rot[a], world_anchor - w.pos[a]);
    w.joints[j].local_anchor_b = math3d::mat3_mul_transpose_vec(&w.rot[b], world_anchor - w.pos[b]);
    w.joints[j].local_axis_a = math3d::vec3(0.0f, 0.0f, 1.0f);
    w.joints[j].local_axis_b = math3d::vec3(0.0f, 0.0f, 1.0f);
    w.joints[j].target_dist = 0.0f;
    w.joints[j].compliance = compliance;
    w.joints[j].warm_lambda0 = 0.0f;
    w.joints[j].warm_lambda1 = 0.0f;
    w.joints[j].warm_lambda2 = 0.0f;
    w.joints[j].warm_lambda3 = 0.0f;
    w.joints[j].warm_lambda4 = 0.0f;
    return j;
}

fn int world_add_hinge_joint(BodyWorld* w, int a, int b, Vec4 world_anchor, Vec4 world_axis, float compliance)
{
    if (w.joint_count >= MAX_JOINTS) return -1;
    int j = w.joint_count++;
    Vec4 axis = math3d::vec3_norm(world_axis);
    w.joints[j].type = JOINT_HINGE;
    w.joints[j].body_a = a;
    w.joints[j].body_b = b;
    w.joints[j].local_anchor_a = math3d::mat3_mul_transpose_vec(&w.rot[a], world_anchor - w.pos[a]);
    w.joints[j].local_anchor_b = math3d::mat3_mul_transpose_vec(&w.rot[b], world_anchor - w.pos[b]);
    w.joints[j].local_axis_a = math3d::mat3_mul_transpose_vec(&w.rot[a], axis);
    w.joints[j].local_axis_b = math3d::mat3_mul_transpose_vec(&w.rot[b], axis);
    w.joints[j].target_dist = 0.0f;
    w.joints[j].compliance = compliance;
    w.joints[j].warm_lambda0 = 0.0f;
    w.joints[j].warm_lambda1 = 0.0f;
    w.joints[j].warm_lambda2 = 0.0f;
    w.joints[j].warm_lambda3 = 0.0f;
    w.joints[j].warm_lambda4 = 0.0f;
    return j;
}

fn int world_add_distance_joint(BodyWorld* w, int a, int b, Vec4 world_a, Vec4 world_b, float compliance)
{
    if (w.joint_count >= MAX_JOINTS) return -1;
    int j = w.joint_count++;
    w.joints[j].type = JOINT_DISTANCE;
    w.joints[j].body_a = a;
    w.joints[j].body_b = b;
    w.joints[j].local_anchor_a = math3d::mat3_mul_transpose_vec(&w.rot[a], world_a - w.pos[a]);
    w.joints[j].local_anchor_b = math3d::mat3_mul_transpose_vec(&w.rot[b], world_b - w.pos[b]);
    w.joints[j].target_dist = math3d::vec3_len(world_b - world_a);
    w.joints[j].compliance = compliance;
    w.joints[j].warm_lambda0 = 0.0f;
    w.joints[j].warm_lambda1 = 0.0f;
    w.joints[j].warm_lambda2 = 0.0f;
    w.joints[j].warm_lambda3 = 0.0f;
    w.joints[j].warm_lambda4 = 0.0f;
    return j;
}

fn void world_integrate_forces(BodyWorld* w, float dt)
{
    float ld = 1.0f / (1.0f + dt * w.lin_damping);
    float ad = 1.0f / (1.0f + dt * w.ang_damping);
    Vec4 g_dt = math3d::vec4_scale(w.gravity, dt);

    for (int i = 0; i < w.count; i++)
    {
        if (w.inv_mass[i] <= 0.0f) continue;
        w.lin_vel[i] = math3d::vec4_scale(w.lin_vel[i] + g_dt, ld);
        w.ang_vel[i] = math3d::vec4_scale(w.ang_vel[i], ad);
    }
}

fn void world_integrate_positions(BodyWorld* w, float dt)
{
    for (int i = 0; i < w.count; i++)
    {
        if (w.inv_mass[i] <= 0.0f) continue;
        w.pos[i] = w.pos[i] + math3d::vec4_scale(w.lin_vel[i], dt);
        w.quat[i] = math3d::quat_integrate(w.quat[i], w.ang_vel[i], dt);
        body_update_derived(w, i);
    }
}
