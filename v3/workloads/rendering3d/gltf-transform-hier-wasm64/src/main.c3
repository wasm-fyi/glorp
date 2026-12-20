module main;

import math3d;
import scene;

SceneGraph g_scene;

fn ulong fnv1a64_u32(ulong h, uint v) @inline {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (ulong)((v >> s) & 0xFF);
        h *= 1099511628211;
    }
    return h;
}

fn uint quant_f32(float x, float scale) @inline {
    float v = x * scale;
    if (v > 2147480000.0f) v = 2147480000.0f;
    if (v < -2147480000.0f) v = -2147480000.0f;
    return (uint)(int)(v >= 0.0f ? (v + 0.5f) : (v - 0.5f));
}

fn bool verify_slerp_and_trs() {
    // 1. Antipodal shortest-path SLERP: slerp(q, -q, 0.5) must have unit norm and match q
    Quat q = math3d::quat_from_axis_angle({ 0.3f, 0.8f, -0.5f }, 1.15f);
    Quat q_neg = { -q.x, -q.y, -q.z, -q.w };
    Quat mid = math3d::quat_slerp(q, q_neg, 0.5f);
    float d = math3d::abs_f(math3d::quat_dot(q, mid));
    if (math3d::abs_f(d - 1.0f) > 1e-4f) return false;

    // 2. Endpoint accuracy for SLERP across 90-degree rotation
    Quat qa = math3d::quat_identity();
    Quat qb = math3d::quat_from_axis_angle({ 0.0f, 1.0f, 0.0f }, math3d::HALF_PI);
    Quat qh = math3d::quat_slerp(qa, qb, 0.5f);
    // Expected 45 deg around Y: sin(pi/8) ~ 0.38268, cos(pi/8) ~ 0.92388
    if (math3d::abs_f(qh.y - 0.382683f) > 5e-4f || math3d::abs_f(qh.w - 0.923880f) > 5e-4f) {
        return false;
    }

    // 3. TRS matrix determinant / basis orthogonality on pure rigid transform
    Mat4 m = math3d::mat4_from_trs({ 3.0f, -2.0f, 1.5f }, qh, { 1.0f, 1.0f, 1.0f });
    Vec3 p = math3d::mat4_transform_point(&m, { 1.0f, 0.0f, 0.0f });
    float dist = math3d::vec3_len({ p.x - 3.0f, p.y + 2.0f, p.z - 1.5f });
    if (math3d::abs_f(dist - 1.0f) > 1e-4f) return false;

    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_slerp_and_trs()) {
        return 0xDEAD0001;
    }

    scene::init_scene(&g_scene);

    ulong hash = 14695981039346656037;
    Vec3 probe_a = { 0.25f, -0.15f, 0.1f };
    Vec3 probe_b = { -0.1f, 0.3f, -0.2f };

    for (int step = 0; step < 32; step++) {
        float time = (float)step * (2.1f / 31.0f);
        scene::evaluate_hierarchy(&g_scene, time);

        for (int i = 0; i < scene::NODE_COUNT; i++) {
            Mat4* wm = &g_scene.nodes[i].world_mat;
            Vec3 wa = math3d::mat4_transform_point(wm, probe_a);
            Vec3 wb = math3d::mat4_transform_point(wm, probe_b);

            hash = fnv1a64_u32(hash, quant_f32(wa.x, 16384.0f));
            hash = fnv1a64_u32(hash, quant_f32(wa.y, 16384.0f));
            hash = fnv1a64_u32(hash, quant_f32(wa.z, 16384.0f));
            hash = fnv1a64_u32(hash, quant_f32(wb.x, 16384.0f));
            hash = fnv1a64_u32(hash, quant_f32(wb.y, 16384.0f));
            hash = fnv1a64_u32(hash, quant_f32(wb.z, 16384.0f));
            hash = fnv1a64_u32(hash, quant_f32(wm.m[0], 16384.0f));
            hash = fnv1a64_u32(hash, quant_f32(wm.m[5], 16384.0f));
            hash = fnv1a64_u32(hash, quant_f32(wm.m[10], 16384.0f));
        }
    }

    return hash;
}
