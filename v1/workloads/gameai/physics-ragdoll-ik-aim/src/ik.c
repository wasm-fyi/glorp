#include "ik.h"
#include "glorp_shim.h"
#include <math.h>

static inline float fmax_local(float a, float b) { return a > b ? a : b; }
static inline float fmin_local(float a, float b) { return a < b ? a : b; }

void ik_chain_init(IKChain* ch, Vec3 root, int num_bones, const float* lengths,
                   const float* cone_deg, Vec3 init_dir) {
    ch->num_bones = num_bones;
    ch->root_dir = v3_norm(init_dir);
    ch->joints[0] = root;
    ch->total_len = 0.0f;
    for (int i = 0; i < num_bones; ++i) {
        ch->lengths[i] = lengths[i];
        ch->total_len += lengths[i];
        float rad = cone_deg[i] * (float)(M_PI / 180.0);
        ch->cone_cos[i] = cosf(rad);
        ch->joints[i + 1] = v3_add(ch->joints[i], v3_scale(ch->root_dir, lengths[i]));
    }
}

float ik_max_length_error(const IKChain* ch) {
    float max_err = 0.0f;
    for (int i = 0; i < ch->num_bones; ++i) {
        float d = v3_len(v3_sub(ch->joints[i + 1], ch->joints[i]));
        float err = fabsf(d - ch->lengths[i]);
        if (err > max_err) max_err = err;
    }
    return max_err;
}

int solve_fabrik(IKChain* ch, Vec3 target, int max_iters, float tol, bool use_cone) {
    const int n = ch->num_bones;
    const Vec3 root = ch->joints[0];
    Vec3 to_target = v3_sub(target, root);
    float dist_to_target = v3_len(to_target);

    // Unreachable case: stretch toward target while honoring angular cone constraints.
    if (!use_cone && dist_to_target >= ch->total_len - 1e-5f) {
        Vec3 dir = v3_norm(to_target);
        for (int i = 0; i < n; ++i) {
            ch->joints[i + 1] = v3_add(ch->joints[i], v3_scale(dir, ch->lengths[i]));
        }
        return 1;
    }

    int iter = 0;
    for (; iter < max_iters; ++iter) {
        float err = v3_len(v3_sub(ch->joints[n], target));
        if (err <= tol) break;

        // Backward pass: pin effector to target and pull joints backward
        ch->joints[n] = target;
        for (int i = n - 1; i >= 0; --i) {
            Vec3 dir = v3_norm(v3_sub(ch->joints[i], ch->joints[i + 1]));
            ch->joints[i] = v3_add(ch->joints[i + 1], v3_scale(dir, ch->lengths[i]));
        }

        // Forward pass: re-anchor root and enforce cone limits along chain
        ch->joints[0] = root;
        Vec3 prev_dir = ch->root_dir;
        for (int i = 0; i < n; ++i) {
            Vec3 dir = v3_norm(v3_sub(ch->joints[i + 1], ch->joints[i]));
            if (use_cone) {
                dir = v3_clamp_cone(dir, prev_dir, ch->cone_cos[i]);
            }
            ch->joints[i + 1] = v3_add(ch->joints[i], v3_scale(dir, ch->lengths[i]));
            prev_dir = dir;
        }
    }
    return iter;
}

int solve_ccd(IKChain* ch, Vec3 target, int max_iters, float tol, float max_step_rad) {
    const int n = ch->num_bones;
    int iter = 0;
    for (; iter < max_iters; ++iter) {
        if (v3_len(v3_sub(ch->joints[n], target)) <= tol) {
            break;
        }

        for (int i = n - 1; i >= 0; --i) {
            Vec3 pivot = ch->joints[i];
            Vec3 to_eff = v3_sub(ch->joints[n], pivot);
            Vec3 to_tgt = v3_sub(target, pivot);
            float le = v3_len(to_eff);
            float lt = v3_len(to_tgt);
            if (le < 1e-6f || lt < 1e-6f) continue;

            Vec3 ue = v3_scale(to_eff, 1.0f / le);
            Vec3 ut = v3_scale(to_tgt, 1.0f / lt);
            float cos_a = fmax_local(-1.0f, fmin_local(1.0f, v3_dot(ue, ut)));
            if (cos_a > 0.99999f) continue;

            Vec3 axis = v3_cross(ue, ut);
            float axis_len = v3_len(axis);
            if (axis_len < 1e-6f) {
                // 180-degree flip: pick perpendicular axis
                Vec3 ortho = (fabsf(ue.x) < 0.8f) ? v3(1.0f, 0.0f, 0.0f) : v3(0.0f, 1.0f, 0.0f);
                axis = v3_norm(v3_cross(ue, ortho));
            } else {
                axis = v3_scale(axis, 1.0f / axis_len);
            }

            // Clamp step angle for smooth damped IK motion
            float cos_step = cosf(max_step_rad);
            float sin_a;
            if (cos_a < cos_step) {
                cos_a = cos_step;
                sin_a = sinf(max_step_rad);
            } else {
                sin_a = sqrtf(fmax_local(0.0f, 1.0f - cos_a * cos_a));
            }

            // Rotate distal joints [i+1 .. n] around pivot
            for (int j = i + 1; j <= n; ++j) {
                Vec3 rel = v3_sub(ch->joints[j], pivot);
                ch->joints[j] = v3_add(pivot, v3_rotate_axis(rel, axis, cos_a, sin_a));
            }

            // Enforce angular cone constraint at joint i relative to parent bone
            Vec3 parent_dir = (i == 0)
                ? ch->root_dir
                : v3_norm(v3_sub(ch->joints[i], ch->joints[i - 1]));
            Vec3 bone_dir = v3_norm(v3_sub(ch->joints[i + 1], ch->joints[i]));
            Vec3 clamped = v3_clamp_cone(bone_dir, parent_dir, ch->cone_cos[i]);
            if (v3_dot(clamped, bone_dir) < 0.99999f) {
                Vec3 c_axis = v3_cross(bone_dir, clamped);
                float cl = v3_len(c_axis);
                if (cl > 1e-6f) {
                    c_axis = v3_scale(c_axis, 1.0f / cl);
                    float c_cos = fmax_local(-1.0f, fmin_local(1.0f, v3_dot(bone_dir, clamped)));
                    float c_sin = sqrtf(fmax_local(0.0f, 1.0f - c_cos * c_cos));
                    for (int j = i + 1; j <= n; ++j) {
                        Vec3 rel = v3_sub(ch->joints[j], pivot);
                        ch->joints[j] = v3_add(pivot, v3_rotate_axis(rel, c_axis, c_cos, c_sin));
                    }
                }
            }
        }
    }
    return iter;
}

float eval_terrain_height(float x, float z) {
    return 0.22f * sinf(x * 0.65f) * cosf(z * 0.55f) + 0.12f * sinf(x * 1.4f + z * 0.9f);
}

void creature_init(CreatureRig* rig) {
    rig->body_pos = v3(0.0f, 1.15f, 0.0f);
    rig->gait_phase = 0.0f;

    const float leg_lens[4] = {0.42f, 0.55f, 0.55f, 0.35f};
    const float leg_cones[4] = {70.0f, 75.0f, 75.0f, 65.0f};
    const float sx[4] = {-0.75f, 0.75f, -0.75f, 0.75f};
    const float sz[4] = {0.95f, 0.95f, -0.95f, -0.95f};

    for (int l = 0; l < 4; ++l) {
        rig->hip_offsets[l] = v3(sx[l], -0.15f, sz[l]);
        rig->rest_foot[l] = v3(sx[l] * 1.35f, -1.15f, sz[l] * 1.15f);
        Vec3 root = v3_add(rig->body_pos, rig->hip_offsets[l]);
        Vec3 init_d = v3_norm(v3(sx[l] * 0.3f, -1.0f, 0.0f));
        ik_chain_init(&rig->legs[l], root, 4, leg_lens, leg_cones, init_d);
    }

    const float spine_lens[5] = {0.45f, 0.42f, 0.38f, 0.32f, 0.28f};
    const float spine_cones[5] = {35.0f, 35.0f, 40.0f, 45.0f, 50.0f};
    ik_chain_init(&rig->spine, v3_add(rig->body_pos, v3(0.0f, 0.2f, 0.5f)),
                  5, spine_lens, spine_cones, v3(0.0f, 0.25f, 1.0f));
}

void creature_step_gait(CreatureRig* rig, float dt, Vec3 forward_vel, Vec3 aim_target,
                        float* out_foot_err_sum, float* out_aim_err) {
    rig->body_pos = v3_add(rig->body_pos, v3_scale(forward_vel, dt));
    float ground_center = eval_terrain_height(rig->body_pos.x, rig->body_pos.z);
    // Subtle vertical body bob synced to 2x stride frequency
    rig->gait_phase = fmodf(rig->gait_phase + dt * 1.8f, 1.0f);
    float bob = 0.06f * sinf(rig->gait_phase * (float)(4.0 * M_PI));
    rig->body_pos.y = ground_center + 1.15f + bob;

    // Trotting phase offsets: diagonal pairs (FL+RR at 0.0, FR+RL at 0.5)
    const float phase_offsets[4] = {0.0f, 0.5f, 0.5f, 0.0f};
    const float stride_len = 0.95f;
    const float step_height = 0.38f;

    float foot_err = 0.0f;
    for (int l = 0; l < 4; ++l) {
        // Re-anchor hip to moving body
        Vec3 new_hip = v3_add(rig->body_pos, rig->hip_offsets[l]);
        Vec3 delta = v3_sub(new_hip, rig->legs[l].joints[0]);
        for (int j = 0; j <= rig->legs[l].num_bones; ++j) {
            rig->legs[l].joints[j] = v3_add(rig->legs[l].joints[j], delta);
        }

        float p = fmodf(rig->gait_phase + phase_offsets[l], 1.0f);
        Vec3 base_foot = v3_add(rig->body_pos, rig->rest_foot[l]);
        float z_off;
        float y_lift;
        if (p < 0.5f) {
            // Stance phase: foot sweeps smoothly backward relative to body
            float u = p / 0.5f;
            z_off = (0.5f - u) * stride_len;
            y_lift = 0.0f;
        } else {
            // Swing phase: foot lifts along smooth sin^2 arc forward
            float u = (p - 0.5f) / 0.5f;
            z_off = (-0.5f + u) * stride_len;
            float s = sinf(u * (float)M_PI);
            y_lift = step_height * s * s;
        }

        float fx = base_foot.x;
        float fz = base_foot.z + z_off;
        float fy = eval_terrain_height(fx, fz) + y_lift;
        Vec3 foot_target = v3(fx, fy, fz);

        solve_fabrik(&rig->legs[l], foot_target, 16, 1e-4f, true);
        foot_err += v3_len(v3_sub(rig->legs[l].joints[rig->legs[l].num_bones], foot_target));
    }

    // Re-anchor spine base and track look-at aim target via CCD
    Vec3 new_spine_root = v3_add(rig->body_pos, v3(0.0f, 0.2f, 0.5f));
    Vec3 s_delta = v3_sub(new_spine_root, rig->spine.joints[0]);
    for (int j = 0; j <= rig->spine.num_bones; ++j) {
        rig->spine.joints[j] = v3_add(rig->spine.joints[j], s_delta);
    }
    solve_ccd(&rig->spine, aim_target, 20, 1e-4f, 0.35f);

    if (out_foot_err_sum) *out_foot_err_sum = foot_err;
    if (out_aim_err) {
        *out_aim_err = v3_len(v3_sub(rig->spine.joints[rig->spine.num_bones], aim_target));
    }
}
