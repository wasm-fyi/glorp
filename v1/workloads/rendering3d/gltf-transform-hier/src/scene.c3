module scene;

import math3d;

const int NODE_COUNT = 96;
const int KEYFRAMES = 8;

struct KeyframeTRS {
    float time;
    Vec3 trans;
    Quat rot;
    Vec3 scale;
}

struct SceneNode {
    int parent; // -1 for root; topological order guaranteed (parent < self)
    Vec3 base_trans;
    Quat base_rot;
    Vec3 base_scale;
    int anim_track; // -1 if static, else 0..31
    Mat4 local_mat;
    Mat4 world_mat;
}

struct SceneGraph {
    SceneNode[NODE_COUNT] nodes;
    KeyframeTRS[32][KEYFRAMES] tracks;
}

fn void init_scene(SceneGraph* sg) {
    // 1. Build 96-node glTF hierarchy in topological parent-before-child order
    for (int i = 0; i < NODE_COUNT; i++) {
        SceneNode* nd = &sg.nodes[i];
        if (i == 0) {
            nd.parent = -1;
            nd.base_trans = { 0.0f, 0.0f, 0.0f };
        } else if (i < 16) {
            // Central articulated spine / turret column
            nd.parent = i - 1;
            nd.base_trans = { 0.0f, 0.35f, 0.08f };
        } else {
            // 4 articulated limb branches of 20 nodes each (4 sub-chains) attached to spine
            int branch = (i - 16) / 20;
            int local_idx = (i - 16) % 20;
            if (local_idx == 0) {
                nd.parent = 2 + branch * 3;
                float pos_x = (branch & 1) == 0 ? 0.65f : -0.65f;
                float pos_z = (branch < 2) ? 0.45f : -0.45f;
                nd.base_trans = { pos_x, 0.15f, pos_z };
            } else if ((local_idx % 5) == 0) {
                // Sub-branch attachment (fingers / thrusters / sensors)
                nd.parent = i - 3;
                nd.base_trans = { 0.12f, -0.18f, 0.09f };
            } else {
                nd.parent = i - 1;
                nd.base_trans = { 0.18f, -0.22f, 0.04f };
            }
        }
        Vec3 axis = {
            (float)((i % 3) == 0 ? 1 : 0),
            (float)((i % 3) == 1 ? 1 : 0),
            (float)((i % 3) == 2 ? 1 : 0)
        };
        if (i == 0) axis = { 0.0f, 1.0f, 0.0f };
        nd.base_rot = math3d::quat_from_axis_angle(axis, 0.15f * (float)(i & 7));
        float sc = (i % 7 == 0 && i > 0) ? 0.92f : 1.0f;
        nd.base_scale = { sc, sc, sc };
        nd.anim_track = (i % 3 == 0) ? (i / 3) : -1;
    }

    // 2. Populate 32 keyframed TRS animation tracks across t in [0.0, 2.1]
    for (int tr = 0; tr < 32; tr++) {
        for (int k = 0; k < KEYFRAMES; k++) {
            float t = (float)k * 0.3f;
            float phase = t * 2.99199f + (float)tr * 0.41f;
            KeyframeTRS* kf = &sg.tracks[tr][k];
            kf.time = t;
            kf.trans = {
                0.08f * math3d::sin_f(phase),
                0.06f * math3d::cos_f(phase * 1.3f),
                0.05f * math3d::sin_f(phase * 0.7f)
            };
            Vec3 ax = {
                math3d::cos_f((float)tr * 0.5f),
                math3d::sin_f((float)tr * 0.7f),
                0.45f
            };
            float ang = 1.45f * math3d::sin_f(phase);
            Quat q = math3d::quat_from_axis_angle(ax, ang);
            // Flip sign on alternate keyframes to exercise shortest-path SLERP hemisphere handling
            if ((k & 1) != 0) {
                q = { -q.x, -q.y, -q.z, -q.w };
            }
            kf.rot = q;
            float s = 1.0f + 0.08f * math3d::cos_f(phase + (float)k);
            kf.scale = { s, 1.0f / s, s };
        }
    }
}

fn void sample_track(SceneGraph* sg, int track_id, float time, Vec3* out_t, Quat* out_r, Vec3* out_s) {
    // Locate bracketing keyframes
    int k0 = 0;
    for (int k = 0; k < KEYFRAMES - 1; k++) {
        if (time >= sg.tracks[track_id][k].time) {
            k0 = k;
        }
    }
    int k1 = k0 + 1;
    if (k1 >= KEYFRAMES) k1 = KEYFRAMES - 1;

    KeyframeTRS* a = &sg.tracks[track_id][k0];
    KeyframeTRS* b = &sg.tracks[track_id][k1];
    float dt = b.time - a.time;
    float alpha = dt > 1e-6f ? (time - a.time) / dt : 0.0f;
    if (alpha < 0.0f) alpha = 0.0f;
    if (alpha > 1.0f) alpha = 1.0f;

    *out_t = math3d::vec3_lerp(a.trans, b.trans, alpha);
    *out_r = math3d::quat_slerp(a.rot, b.rot, alpha);
    *out_s = math3d::vec3_lerp(a.scale, b.scale, alpha);
}

fn void evaluate_hierarchy(SceneGraph* sg, float time) {
    for (int i = 0; i < NODE_COUNT; i++) {
        SceneNode* nd = &sg.nodes[i];
        Vec3 t = nd.base_trans;
        Quat r = nd.base_rot;
        Vec3 s = nd.base_scale;

        if (nd.anim_track >= 0 && nd.anim_track < 32) {
            Vec3 dt;
            Quat dr;
            Vec3 ds;
            sample_track(sg, nd.anim_track, time, &dt, &dr, &ds);
            t = math3d::vec3_add(t, dt);
            r = math3d::quat_slerp(r, dr, 0.75f);
            s = { s.x * ds.x, s.y * ds.y, s.z * ds.z };
        }

        nd.local_mat = math3d::mat4_from_trs(t, r, s);
        if (nd.parent < 0) {
            nd.world_mat = nd.local_mat;
        } else {
            nd.world_mat = math3d::mat4_mul(&sg.nodes[nd.parent].world_mat, &nd.local_mat);
        }
    }
}
