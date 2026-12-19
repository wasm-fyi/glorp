module traverse;
import math3d;
import scene;
import binned_sah;

struct RayHit
{
    float t;
    int tri_id;
}

fn bool intersect_aabb(Aabb box, Vec4 orig, Vec4 inv_dir, float tmax) @inline
{
    Vec4 t0 = (box.min - orig) * inv_dir;
    Vec4 t1 = (box.max - orig) * inv_dir;
    Vec4 tsmall = math3d::vec4_min(t0, t1);
    Vec4 tbig = math3d::vec4_max(t0, t1);

    float tmin = math3d::f32_max(0.0f, math3d::f32_max(tsmall[0], math3d::f32_max(tsmall[1], tsmall[2])));
    float texit = math3d::f32_min(tmax, math3d::f32_min(tbig[0], math3d::f32_min(tbig[1], tbig[2])));
    return texit >= tmin;
}

fn float intersect_tri(Triangle* tri, Vec4 orig, Vec4 dir, float tmax) @inline
{
    Vec4 e1 = tri.v1 - tri.v0;
    Vec4 e2 = tri.v2 - tri.v0;
    Vec4 h = math3d::vec3_cross(dir, e2);
    float a = math3d::vec3_dot(e1, h);
    if (a > -1e-7f && a < 1e-7f) return -1.0f;

    float f = 1.0f / a;
    Vec4 s = orig - tri.v0;
    float u = f * math3d::vec3_dot(s, h);
    if (u < 0.0f || u > 1.0f) return -1.0f;

    Vec4 q = math3d::vec3_cross(s, e1);
    float v = f * math3d::vec3_dot(dir, q);
    if (v < 0.0f || u + v > 1.0f) return -1.0f;

    float t = f * math3d::vec3_dot(e2, q);
    if (t > 1e-5f && t < tmax) return t;
    return -1.0f;
}

fn RayHit trace_bvh(BvhTree* bvh, SceneData* sc, Vec4 orig, Vec4 dir)
{
    RayHit best;
    best.t = 1e30f;
    best.tri_id = -1;

    Vec4 inv_dir = {
        math3d::f32_abs(dir[0]) > 1e-8f ? 1.0f / dir[0] : 1e30f,
        math3d::f32_abs(dir[1]) > 1e-8f ? 1.0f / dir[1] : 1e30f,
        math3d::f32_abs(dir[2]) > 1e-8f ? 1.0f / dir[2] : 1e30f,
        0.0f
    };

    int[64] stack;
    int sp = 0;
    if (!intersect_aabb(bvh.nodes[0].bounds, orig, inv_dir, best.t)) return best;
    stack[sp++] = 0;

    while (sp > 0)
    {
        int idx = stack[--sp];
        BvhNode* node = &bvh.nodes[idx];
        if (node.tri_count > 0)
        {
            for (int i = 0; i < node.tri_count; i++)
            {
                int p = bvh.prim_idx[node.left_first + i];
                float t = intersect_tri(&sc.tris[p], orig, dir, best.t);
                if (t > 0.0f && t < best.t)
                {
                    best.t = t;
                    best.tri_id = p;
                }
            }
        }
        else
        {
            int lc = node.left_first;
            int rc = node.right_child;
            if (intersect_aabb(bvh.nodes[lc].bounds, orig, inv_dir, best.t))
            {
                if (sp < 64) stack[sp++] = lc;
            }
            if (intersect_aabb(bvh.nodes[rc].bounds, orig, inv_dir, best.t))
            {
                if (sp < 64) stack[sp++] = rc;
            }
        }
    }
    return best;
}
