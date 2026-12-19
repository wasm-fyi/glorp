module main;
import math3d;
import scene;
import binned_sah;
import morton_hlbvh;
import traverse;

SceneData g_scene;
BvhTree g_wald_bvh;
BvhTree g_hlbvh;
MortonWork g_morton;

fn ulong fnv_u32(ulong h, uint v) @inline
{
    return (h ^ (ulong)v) * 1099511628211;
}

fn ulong benchmark() @export("benchmark")
{
    ulong h = 14695981039346656037;

    for (int frame = 0; frame < 3; frame++)
    {
        float phase = (float)frame * 0.75f;
        scene::build_dynamic_scene(&g_scene, phase);

        // Pass 1: Wald 12-bin SAH BVH builder
        binned_sah::build_wald_bvh(&g_wald_bvh, &g_scene);
        float sah_wald = binned_sah::compute_sah_cost(&g_wald_bvh);

        // Pass 2: Morton 30-bit HLBVH + treelet SAH restructuring
        morton_hlbvh::build_hlbvh_morton(&g_hlbvh, &g_scene, &g_morton);
        float sah_hlbvh = binned_sah::compute_sah_cost(&g_hlbvh);

        if (sah_wald <= 0.0f || sah_hlbvh <= 0.0f) return 0xDEAD0001;

        h = fnv_u32(h, (uint)g_wald_bvh.node_count);
        h = fnv_u32(h, (uint)g_hlbvh.node_count);
        h = fnv_u32(h, math3d::f32_to_bits(sah_wald));
        h = fnv_u32(h, math3d::f32_to_bits(sah_hlbvh));

        // Trace 256 deterministic camera + probe rays against BOTH trees and verify exact hit equivalence
        Vec4 cam = math3d::vec3(0.0f, 3.2f, -6.5f);
        for (int ry = 0; ry < 16; ry++)
        {
            float vy = -0.35f + ((float)ry / 15.0f) * 0.75f;
            for (int rx = 0; rx < 16; rx++)
            {
                float vx = -0.65f + ((float)rx / 15.0f) * 1.30f;
                Vec4 raw_d = math3d::vec3(vx, vy - 0.35f, 1.0f);
                float inv_l = 1.0f / math3d::f32_sqrt(math3d::vec3_dot(raw_d, raw_d));
                Vec4 dir = raw_d * inv_l;

                RayHit h1 = traverse::trace_bvh(&g_wald_bvh, &g_scene, cam, dir);
                RayHit h2 = traverse::trace_bvh(&g_hlbvh, &g_scene, cam, dir);

                if ((h1.tri_id < 0) != (h2.tri_id < 0))
                {
                    return 0xDEAD0002;
                }
                if (h1.tri_id >= 0)
                {
                    if (math3d::f32_abs(h1.t - h2.t) > 1e-4f)
                    {
                        return 0xDEAD0003;
                    }
                    h = fnv_u32(h, math3d::f32_to_bits(h1.t));
                    h = fnv_u32(h, (uint)h1.tri_id);
                }
                else
                {
                    h = fnv_u32(h, 0xFFFFFFFFu);
                }
            }
        }
    }

    return h;
}
