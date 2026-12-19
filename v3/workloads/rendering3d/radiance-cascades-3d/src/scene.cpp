#include "rc3d.hpp"
#include "glorp_shim.h"
#include "meshoptimizer.h"
#include <string.h>

namespace rc3d {

void build_scene(Scene* s) {
    memset(s, 0, sizeof(*s));

    // Emissive + reflective spheres
    s->num_spheres = 4;
    // Warm floating emissive orb
    s->spheres[0] = {{ -0.75f, 2.25f, -0.45f }, 0.36f, {0,0,0}, {18.0f, 12.0f, 5.5f}};
    // Cool cyan emissive orb on right
    s->spheres[1] = {{  1.35f, 1.85f,  0.55f }, 0.28f, {0,0,0}, {4.5f, 13.5f, 18.0f}};
    // Matte cream sphere
    s->spheres[2] = {{ -1.10f, 0.55f,  0.45f }, 0.55f, {0.82f, 0.78f, 0.68f}, {0,0,0}};
    // Reddish-gold sphere
    s->spheres[3] = {{  1.05f, 0.45f, -0.85f }, 0.45f, {0.86f, 0.42f, 0.28f}, {0,0,0}};

    // Cornell room + pillars + ceiling light panel
    s->num_boxes = 8;
    // Floor
    s->boxes[0] = {{-2.4f, -0.2f, -2.4f}, { 2.4f,  0.0f,  2.4f}, {0.74f, 0.73f, 0.70f}, {0,0,0}};
    // Ceiling
    s->boxes[1] = {{-2.4f,  3.0f, -2.4f}, { 2.4f,  3.2f,  2.4f}, {0.76f, 0.75f, 0.73f}, {0,0,0}};
    // Back wall
    s->boxes[2] = {{-2.4f,  0.0f, -2.5f}, { 2.4f,  3.0f, -2.3f}, {0.72f, 0.72f, 0.70f}, {0,0,0}};
    // Left warm red wall
    s->boxes[3] = {{-2.5f,  0.0f, -2.4f}, {-2.3f,  3.0f,  2.4f}, {0.84f, 0.22f, 0.20f}, {0,0,0}};
    // Right green-teal wall
    s->boxes[4] = {{ 2.3f,  0.0f, -2.4f}, { 2.5f,  3.0f,  2.4f}, {0.20f, 0.78f, 0.46f}, {0,0,0}};
    // Ceiling area light
    s->boxes[5] = {{-0.55f, 2.94f, -0.55f}, {0.55f, 3.01f, 0.55f}, {0,0,0}, {13.5f, 12.2f, 10.5f}};
    // Shadow-casting pillar 1
    s->boxes[6] = {{-1.45f, 0.0f, -1.55f}, {-0.85f, 1.55f, -0.95f}, {0.78f, 0.74f, 0.68f}, {0,0,0}};
    // Shadow-casting step block
    s->boxes[7] = {{ 0.45f, 0.0f,  0.55f}, { 1.35f, 0.65f,  1.25f}, {0.65f, 0.70f, 0.80f}, {0,0,0}};

    // Build a procedural sculpted crystal octahedron/torus-knot mesh optimized with meshoptimizer
    const int rings = 10;
    const int segs = 8;
    const uint32_t raw_tris = (uint32_t)(rings * segs * 2);
    const uint32_t raw_vcount = raw_tris * 3;
    Vec3* raw_verts = (Vec3*)glorp_malloc(raw_vcount * sizeof(Vec3));

    Vec3 center = v3(0.05f, 0.92f, -0.25f);
    float R = 0.48f, r = 0.17f;
    auto eval_torus = [&](int i, int j) -> Vec3 {
        float u = (float)(i % rings) / (float)rings * 6.2831853f;
        float v = (float)(j % segs) / (float)segs * 6.2831853f;
        float cu = cosf(u), su = sinf(u);
        float cv = cosf(v), sv = sinf(v);
        float rr = R + r * cv;
        return vadd(center, v3(rr * cu, r * sv + 0.08f * sinf(3.0f * u), rr * su));
    };

    uint32_t k = 0;
    for (int i = 0; i < rings; ++i) {
        for (int j = 0; j < segs; ++j) {
            Vec3 p00 = eval_torus(i, j);
            Vec3 p10 = eval_torus(i + 1, j);
            Vec3 p01 = eval_torus(i, j + 1);
            Vec3 p11 = eval_torus(i + 1, j + 1);
            raw_verts[k++] = p00; raw_verts[k++] = p10; raw_verts[k++] = p01;
            raw_verts[k++] = p10; raw_verts[k++] = p11; raw_verts[k++] = p01;
        }
    }

    uint32_t* remap = (uint32_t*)glorp_malloc(raw_vcount * sizeof(uint32_t));
    size_t unique_verts = meshopt_generateVertexRemap(remap, nullptr, raw_vcount, raw_verts, raw_vcount, sizeof(Vec3));

    s->hero_mesh.vert_count = (uint32_t)unique_verts;
    s->hero_mesh.tri_count = raw_tris;
    s->hero_mesh.verts = (Vec3*)glorp_malloc(unique_verts * sizeof(Vec3));
    s->hero_mesh.indices = (uint32_t*)glorp_malloc(raw_vcount * sizeof(uint32_t));
    s->hero_mesh.albedo = v3(0.85f, 0.72f, 0.35f);

    meshopt_remapVertexBuffer(s->hero_mesh.verts, raw_verts, raw_vcount, sizeof(Vec3), remap);
    meshopt_remapIndexBuffer(s->hero_mesh.indices, nullptr, raw_vcount, remap);
    meshopt_optimizeVertexCache(s->hero_mesh.indices, s->hero_mesh.indices, raw_vcount, unique_verts);

    // Compute meshlet cluster count via meshoptimizer for geometry telemetry
    size_t max_meshlets = meshopt_buildMeshletsBound(raw_vcount, 64, 64);
    meshopt_Meshlet* meshlets = (meshopt_Meshlet*)glorp_malloc(max_meshlets * sizeof(meshopt_Meshlet));
    unsigned int* m_verts = (unsigned int*)glorp_malloc(max_meshlets * 64 * sizeof(unsigned int));
    unsigned char* m_tris = (unsigned char*)glorp_malloc(max_meshlets * 64 * 3);
    s->mesh_clusters = (uint32_t)meshopt_buildMeshlets(
        meshlets, m_verts, m_tris, s->hero_mesh.indices, raw_vcount,
        &s->hero_mesh.verts[0].x, unique_verts, sizeof(Vec3), 64, 64, 0.5f);

    Vec3 bmin = v3(1e9f, 1e9f, 1e9f);
    Vec3 bmax = v3(-1e9f, -1e9f, -1e9f);
    for (uint32_t i = 0; i < s->hero_mesh.vert_count; ++i) {
        Vec3 p = s->hero_mesh.verts[i];
        if (p.x < bmin.x) bmin.x = p.x; if (p.y < bmin.y) bmin.y = p.y; if (p.z < bmin.z) bmin.z = p.z;
        if (p.x > bmax.x) bmax.x = p.x; if (p.y > bmax.y) bmax.y = p.y; if (p.z > bmax.z) bmax.z = p.z;
    }
    s->hero_mesh.bmin = bmin;
    s->hero_mesh.bmax = bmax;

    glorp_free(m_tris);
    glorp_free(m_verts);
    glorp_free(meshlets);
    glorp_free(remap);
    glorp_free(raw_verts);
}

static inline bool slab_aabb_relaxed(const Ray& ray, Vec3 bmin, Vec3 bmax, float t_min, float t_max, float* t_hit, int* hit_axis, float* hit_sign) {
    v128_t vo = wasm_f32x4_make(ray.orig.x, ray.orig.y, ray.orig.z, 0.0f);
    v128_t vinv = wasm_f32x4_make(ray.inv_dir.x, ray.inv_dir.y, ray.inv_dir.z, 0.0f);
    v128_t vmin = wasm_f32x4_make(bmin.x, bmin.y, bmin.z, 0.0f);
    v128_t vmax = wasm_f32x4_make(bmax.x, bmax.y, bmax.z, 0.0f);

    v128_t vt1 = wasm_f32x4_mul(wasm_f32x4_sub(vmin, vo), vinv);
    v128_t vt2 = wasm_f32x4_mul(wasm_f32x4_sub(vmax, vo), vinv);

    v128_t t_lo = wasm_f32x4_relaxed_min(vt1, vt2);
    v128_t t_hi = wasm_f32x4_relaxed_max(vt1, vt2);

    float lo[4], hi[4];
    wasm_v128_store(lo, t_lo);
    wasm_v128_store(hi, t_hi);

    float t0 = t_min;
    float t1 = t_max;
    int ax = 0;
    float sgn = 1.0f;

    for (int i = 0; i < 3; ++i) {
        if (lo[i] > t0) {
            t0 = lo[i];
            ax = i;
            float d = (i == 0) ? ray.dir.x : ((i == 1) ? ray.dir.y : ray.dir.z);
            sgn = (d >= 0.0f) ? -1.0f : 1.0f;
        }
        if (hi[i] < t1) t1 = hi[i];
    }
    if (t0 <= t1) {
        *t_hit = t0;
        *hit_axis = ax;
        *hit_sign = sgn;
        return true;
    }
    return false;
}

HitInfo trace_scene(const Scene* scene, const Ray& ray, float t_min, float t_max, uint64_t* mesh_hits) {
    HitInfo best{};
    best.hit = false;
    best.t = t_max;
    best.normal = v3(0, 1, 0);

    // Spheres
    for (uint32_t i = 0; i < scene->num_spheres; ++i) {
        const Sphere& sp = scene->spheres[i];
        Vec3 oc = vsub(ray.orig, sp.center);
        float b = vdot(oc, ray.dir);
        float c = vdot(oc, oc) - sp.radius * sp.radius;
        float disc = b * b - c;
        if (disc > 0.0f) {
            float sq = sqrtf(disc);
            float t = -b - sq;
            if (t <= t_min) t = -b + sq;
            if (t > t_min && t < best.t) {
                best.hit = true;
                best.t = t;
                best.pos = vadd(ray.orig, vscale(ray.dir, t));
                best.normal = vnorm(vsub(best.pos, sp.center));
                best.albedo = sp.albedo;
                best.emission = sp.emission;
            }
        }
    }

    // Boxes
    for (uint32_t i = 0; i < scene->num_boxes; ++i) {
        const Box& bx = scene->boxes[i];
        float th = 0.0f, sgn = 1.0f;
        int ax = 0;
        if (slab_aabb_relaxed(ray, bx.bmin, bx.bmax, t_min, best.t, &th, &ax, &sgn)) {
            if (th > t_min && th < best.t) {
                best.hit = true;
                best.t = th;
                best.pos = vadd(ray.orig, vscale(ray.dir, th));
                best.normal = (ax == 0) ? v3(sgn, 0, 0) : ((ax == 1) ? v3(0, sgn, 0) : v3(0, 0, sgn));
                if (i == 0) {
                    int cx = ((int)floorf(best.pos.x * 2.0f) + (int)floorf(best.pos.z * 2.0f)) & 1;
                    best.albedo = cx ? v3(0.32f, 0.34f, 0.38f) : v3(0.80f, 0.78f, 0.74f);
                } else {
                    best.albedo = bx.albedo;
                }
                best.emission = bx.emission;
            }
        }
    }

    // Hero mesh (AABB guard + Moller-Trumbore triangles)
    float box_t = 0.0f, box_s = 1.0f;
    int box_ax = 0;
    if (slab_aabb_relaxed(ray, scene->hero_mesh.bmin, scene->hero_mesh.bmax, t_min, best.t, &box_t, &box_ax, &box_s)) {
        const TriMesh& m = scene->hero_mesh;
        for (uint32_t ti = 0; ti < m.tri_count; ++ti) {
            Vec3 v0 = m.verts[m.indices[ti * 3 + 0]];
            Vec3 v1 = m.verts[m.indices[ti * 3 + 1]];
            Vec3 v2 = m.verts[m.indices[ti * 3 + 2]];
            Vec3 e1 = vsub(v1, v0);
            Vec3 e2 = vsub(v2, v0);
            Vec3 pvec = vcross(ray.dir, e2);
            float det = vdot(e1, pvec);
            if (fabsf(det) < 1e-6f) continue;
            float inv_det = 1.0f / det;
            Vec3 tvec = vsub(ray.orig, v0);
            float u = vdot(tvec, pvec) * inv_det;
            if (u < 0.0f || u > 1.0f) continue;
            Vec3 qvec = vcross(tvec, e1);
            float v = vdot(ray.dir, qvec) * inv_det;
            if (v < 0.0f || u + v > 1.0f) continue;
            float t = vdot(e2, qvec) * inv_det;
            if (t > t_min && t < best.t) {
                best.hit = true;
                best.t = t;
                best.pos = vadd(ray.orig, vscale(ray.dir, t));
                Vec3 n = vnorm(vcross(e1, e2));
                if (vdot(n, ray.dir) > 0.0f) n = vscale(n, -1.0f);
                best.normal = n;
                best.albedo = m.albedo;
                best.emission = v3(0, 0, 0);
                if (mesh_hits) (*mesh_hits)++;
            }
        }
    }

    return best;
}

} // namespace rc3d
