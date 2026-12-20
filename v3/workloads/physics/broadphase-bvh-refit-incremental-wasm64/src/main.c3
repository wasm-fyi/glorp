module main;
import math3d;
import mesh_deform;
import bvh_refit;

ClothMesh g_mesh;
BvhTree g_bvh;

fn ulong fnv1a_u32(ulong h, uint v) @inline
{
    h ^= (ulong)v;
    h *= 1099511628211UL;
    return h;
}

fn ulong benchmark() @export("benchmark")
{
    mesh_deform::mesh_init(&g_mesh);
    bvh_refit::bvh_build_initial(&g_bvh, &g_mesh);

    ulong h = 14695981039346656037UL;
    uint total_refitted = 0;
    uint total_overlaps = 0;

    for (int frame = 0; frame < 18; frame++)
    {
        mesh_deform::mesh_deform_step(&g_mesh, frame);
        uint refit_cnt = bvh_refit::bvh_refit_incremental(&g_bvh, &g_mesh);
        total_refitted += refit_cnt;

        if ((frame & 1) == 0)
        {
            uint ov = bvh_refit::bvh_count_self_overlaps(&g_bvh, &g_mesh);
            total_overlaps += ov;
            h = fnv1a_u32(h, ov);
        }

        Vec4 rmin = g_bvh.nodes[g_bvh.root].aabb_min;
        Vec4 rmax = g_bvh.nodes[g_bvh.root].aabb_max;
        h = fnv1a_u32(h, math3d::f32_to_bits(rmin[0]));
        h = fnv1a_u32(h, math3d::f32_to_bits(rmin[1]));
        h = fnv1a_u32(h, math3d::f32_to_bits(rmax[2]));
    }

    // Verify root AABB encloses all deformed vertices
    Vec4 root_min = g_bvh.nodes[g_bvh.root].aabb_min;
    Vec4 root_max = g_bvh.nodes[g_bvh.root].aabb_max;
    for (int i = 0; i < mesh_deform::N_VERTS; i++)
    {
        Vec4 p = g_mesh.pos[i];
        if (p[0] < root_min[0] || p[0] > root_max[0] ||
            p[1] < root_min[1] || p[1] > root_max[1] ||
            p[2] < root_min[2] || p[2] > root_max[2])
        {
            return 0xDEAD0001UL;
        }
        h = fnv1a_u32(h, (uint)(int)(p[0] * 1000.0f));
        h = fnv1a_u32(h, (uint)(int)(p[1] * 1000.0f));
    }

    h = fnv1a_u32(h, total_refitted);
    h = fnv1a_u32(h, total_overlaps);
    return h;
}
