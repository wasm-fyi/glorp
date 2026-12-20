#include "dqs.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdbool.h>

#define NUM_JOINTS 24
#define NUM_RINGS  64
#define RING_SEGS  24
#define NUM_VERTS  (NUM_RINGS * RING_SEGS)

static bool verify_dqs_invariants(void) {
    // 1. Antipodal hemisphere check: blending q and -q with equal weights must preserve unit length (not cancel to 0)
    Quat q_pos = quat_from_axis_angle((Vec3){0.0f, 1.0f, 0.0f}, 1.2f);
    Quat q_neg = {-q_pos.w, -q_pos.x, -q_pos.y, -q_pos.z};
    DualQuat pair[4] = {
        dq_from_rt(q_pos, (Vec3){1.0f, 2.0f, -0.5f}),
        dq_from_rt(q_neg, (Vec3){1.0f, 2.0f, -0.5f}),
        dq_identity(),
        dq_identity()
    };
    uint8_t j[4] = {0, 1, 0, 0};
    float w[4] = {0.5f, 0.5f, 0.0f, 0.0f};
    DualQuat blended = dq_blend4(pair, j, w);
    float n2 = quat_dot(blended.real, blended.real);
    if (fabsf(n2 - 1.0f) > 1e-4f) return false;

    // 2. Candy-wrapper preservation test at 176-degree twist: DQS retains radius ~1.0 while LBS collapses near 0
    DualQuat twist_pal[2] = {
        dq_identity(),
        dq_from_rt(quat_from_axis_angle((Vec3){0.0f, 1.0f, 0.0f}, 3.07f), (Vec3){0.0f, 0.0f, 0.0f})
    };
    uint8_t tj[4] = {0, 1, 0, 0};
    float tw[4] = {0.5f, 0.5f, 0.0f, 0.0f};
    Vec3 rim_pt = {1.0f, 0.0f, 0.0f};
    Vec3 dqs_pt = dq_transform_point(dq_blend4(twist_pal, tj, tw), rim_pt);
    Vec3 lbs_pt = lbs_blend_point(twist_pal, tj, tw, rim_pt);
    float r_dqs = sqrtf(dqs_pt.x * dqs_pt.x + dqs_pt.z * dqs_pt.z);
    float r_lbs = sqrtf(lbs_pt.x * lbs_pt.x + lbs_pt.z * lbs_pt.z);
    if (r_dqs < 0.98f || r_lbs > 0.15f) return false;

    return true;
}

static void init_skeleton_and_mesh(JointDef *joints, SkinVertex *verts) {
    // 24-bone skeletal tree: 8 spine/torso bones + 2 arms (4 bones each) + 2 legs (4 bones each)
    for (int i = 0; i < NUM_JOINTS; i++) {
        if (i == 0) {
            joints[i].parent = -1;
            joints[i].rest_local_pos = (Vec3){0.0f, 0.0f, 0.0f};
        } else if (i < 8) {
            joints[i].parent = i - 1;
            joints[i].rest_local_pos = (Vec3){0.0f, 0.45f, 0.0f};
        } else if (i < 12) {
            joints[i].parent = (i == 8) ? 5 : (i - 1);
            joints[i].rest_local_pos = (i == 8) ? (Vec3){0.55f, 0.1f, 0.0f} : (Vec3){0.42f, 0.0f, 0.0f};
        } else if (i < 16) {
            joints[i].parent = (i == 12) ? 5 : (i - 1);
            joints[i].rest_local_pos = (i == 12) ? (Vec3){-0.55f, 0.1f, 0.0f} : (Vec3){-0.42f, 0.0f, 0.0f};
        } else if (i < 20) {
            joints[i].parent = (i == 16) ? 1 : (i - 1);
            joints[i].rest_local_pos = (i == 16) ? (Vec3){0.25f, -0.35f, 0.0f} : (Vec3){0.0f, -0.45f, 0.0f};
        } else {
            joints[i].parent = (i == 20) ? 1 : (i - 1);
            joints[i].rest_local_pos = (i == 20) ? (Vec3){-0.25f, -0.35f, 0.0f} : (Vec3){0.0f, -0.45f, 0.0f};
        }
    }

    // Compute bind-pose world transforms and inverse bind dual quaternions
    DualQuat bind_world[NUM_JOINTS];
    Vec3 joint_world_pos[NUM_JOINTS];
    for (int i = 0; i < NUM_JOINTS; i++) {
        DualQuat local_dq = dq_from_rt((Quat){1.0f, 0.0f, 0.0f, 0.0f}, joints[i].rest_local_pos);
        if (joints[i].parent < 0) {
            bind_world[i] = local_dq;
            joint_world_pos[i] = joints[i].rest_local_pos;
        } else {
            int p = joints[i].parent;
            bind_world[i] = dq_mul(bind_world[p], local_dq);
            joint_world_pos[i] = dq_transform_point(bind_world[p], joints[i].rest_local_pos);
        }
        joints[i].inv_bind_dq = dq_conjugate(bind_world[i]);
    }

    // Procedural 1,536-vertex cylindrical character mesh with smooth 4-bone geodesic-like skin weights
    for (int r = 0; r < NUM_RINGS; r++) {
        float t_ring = (float)r / (float)(NUM_RINGS - 1);
        float y = -1.6f + t_ring * 4.8f;
        float rad = 0.34f + 0.14f * sinf(t_ring * 9.424778f);
        for (int s = 0; s < RING_SEGS; s++) {
            float ang = 6.2831853f * (float)s / (float)RING_SEGS;
            float nx = cosf(ang);
            float nz = sinf(ang);
            Vec3 pos = {nx * rad, y, nz * rad};
            Vec3 nrm = {nx, 0.0f, nz};

            // Pick 4 closest joints by squared distance and assign inverse-distance weights
            uint8_t best_j[4] = {0, 1, 2, 3};
            float best_d2[4] = {1e9f, 1e9f, 1e9f, 1e9f};
            for (int ji = 0; ji < NUM_JOINTS; ji++) {
                Vec3 d = {
                    pos.x - joint_world_pos[ji].x,
                    pos.y - joint_world_pos[ji].y,
                    pos.z - joint_world_pos[ji].z
                };
                float d2 = d.x * d.x + d.y * d.y + d.z * d.z + 0.02f;
                for (int slot = 0; slot < 4; slot++) {
                    if (d2 < best_d2[slot]) {
                        for (int sh = 3; sh > slot; sh--) {
                            best_d2[sh] = best_d2[sh - 1];
                            best_j[sh] = best_j[sh - 1];
                        }
                        best_d2[slot] = d2;
                        best_j[slot] = (uint8_t)ji;
                        break;
                    }
                }
            }

            float wsum = 0.0f;
            float w[4];
            for (int k = 0; k < 4; k++) {
                w[k] = 1.0f / (best_d2[k] * best_d2[k]);
                wsum += w[k];
            }
            for (int k = 0; k < 4; k++) {
                w[k] /= wsum;
            }

            SkinVertex *sv = &verts[r * RING_SEGS + s];
            sv->rest_pos = pos;
            sv->rest_norm = nrm;
            for (int k = 0; k < 4; k++) {
                sv->joints[k] = best_j[k];
                sv->weights[k] = w[k];
            }
        }
    }
}

static inline int32_t quant_f32(float x, float scale) {
    float v = x * scale;
    if (v > 2147480000.0f) v = 2147480000.0f;
    if (v < -2147480000.0f) v = -2147480000.0f;
    return (int32_t)(v >= 0.0f ? (v + 0.5f) : (v - 0.5f));
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_dqs_invariants()) {
        return 0xDEAD0001ULL;
    }

    JointDef *joints = (JointDef *)glorp_malloc(NUM_JOINTS * sizeof(JointDef));
    SkinVertex *verts = (SkinVertex *)glorp_malloc(NUM_VERTS * sizeof(SkinVertex));
    int32_t *quant_stream = (int32_t *)glorp_malloc(NUM_VERTS * 6 * sizeof(int32_t));
    init_skeleton_and_mesh(joints, verts);

    DualQuat world_dq[NUM_JOINTS];
    DualQuat palette[NUM_JOINTS];
    uint64_t acc = glorp_fnv1a64_init();

    for (int frame = 0; frame < 12; frame++) {
        float t = (float)frame * (6.2831853f / 12.0f);
        for (int j = 0; j < NUM_JOINTS; j++) {
            float twist = (j & 1) ? (2.4f * sinf(t + (float)j * 0.45f)) : (-2.2f * cosf(t + (float)j * 0.35f));
            float bend = 0.65f * sinf(t * 2.0f + (float)j * 0.6f);
            Vec3 axis = (j < 8) ? (Vec3){0.2f, 1.0f, 0.1f}
                      : (j < 16) ? (Vec3){1.0f, 0.3f, 0.2f}
                                 : (Vec3){0.15f, 0.25f, 1.0f};
            Quat q_twist = quat_from_axis_angle(axis, twist);
            Quat q_bend = quat_from_axis_angle((Vec3){0.0f, 0.0f, 1.0f}, bend);
            Quat q_local = quat_mul(q_twist, q_bend);
            // Deliberately flip quaternion sign on odd joints to stress antipodal shortest-path check!
            if ((j & 1) != 0) {
                q_local.w = -q_local.w;
                q_local.x = -q_local.x;
                q_local.y = -q_local.y;
                q_local.z = -q_local.z;
            }
            DualQuat local_dq = dq_from_rt(q_local, joints[j].rest_local_pos);
            if (joints[j].parent < 0) {
                world_dq[j] = local_dq;
            } else {
                world_dq[j] = dq_normalize(dq_mul(world_dq[joints[j].parent], local_dq));
            }
            palette[j] = dq_normalize(dq_mul(world_dq[j], joints[j].inv_bind_dq));
        }

        for (int vi = 0; vi < NUM_VERTS; vi++) {
            const SkinVertex *sv = &verts[vi];
            DualQuat blended = dq_blend4(palette, sv->joints, sv->weights);
            Vec3 dp = dq_transform_point(blended, sv->rest_pos);
            Vec3 dn = dq_transform_normal(blended, sv->rest_norm);
            int base = vi * 6;
            quant_stream[base + 0] = quant_f32(dp.x, 16384.0f);
            quant_stream[base + 1] = quant_f32(dp.y, 16384.0f);
            quant_stream[base + 2] = quant_f32(dp.z, 16384.0f);
            quant_stream[base + 3] = quant_f32(dn.x, 32768.0f);
            quant_stream[base + 4] = quant_f32(dn.y, 32768.0f);
            quant_stream[base + 5] = quant_f32(dn.z, 32768.0f);
        }

        uint64_t fh = XXH64(quant_stream, NUM_VERTS * 6 * sizeof(int32_t), (uint64_t)(frame + 1) * 0x9E3779B97F4A7C15ULL);
        acc = glorp_fnv1a64_u64(acc, fh);
    }

    return acc;
}
