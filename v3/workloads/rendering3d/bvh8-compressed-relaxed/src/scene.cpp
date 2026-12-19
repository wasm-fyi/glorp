#include "scene.hpp"
#include "glorp_shim.h"
#include "meshoptimizer.h"
#include <string.h>

namespace bvh8 {

struct MeshBuilder {
    Vertex* verts;
    uint32_t vert_count;
    uint32_t vert_cap;
    uint32_t* indices;
    uint32_t idx_count;
    uint32_t idx_cap;

    void init(uint32_t vc, uint32_t ic) {
        verts = (Vertex*)glorp_malloc(vc * sizeof(Vertex));
        indices = (uint32_t*)glorp_malloc(ic * sizeof(uint32_t));
        vert_count = 0;
        vert_cap = vc;
        idx_count = 0;
        idx_cap = ic;
    }

    uint32_t push_vert(const Vec3& p, const Vec3& n, float u, float v) {
        if (vert_count >= vert_cap) {
            vert_cap *= 2;
            verts = (Vertex*)glorp_realloc(verts, vert_cap * sizeof(Vertex));
        }
        uint32_t id = vert_count++;
        verts[id] = {p.x, p.y, p.z, n.x, n.y, n.z, u, v};
        return id;
    }

    void push_tri(uint32_t a, uint32_t b, uint32_t c) {
        if (idx_count + 3 > idx_cap) {
            idx_cap *= 2;
            indices = (uint32_t*)glorp_realloc(indices, idx_cap * sizeof(uint32_t));
        }
        indices[idx_count++] = a;
        indices[idx_count++] = b;
        indices[idx_count++] = c;
    }
};

static void add_quad(MeshBuilder& mb, const Vec3& p0, const Vec3& p1, const Vec3& p2, const Vec3& p3, const Vec3& n) {
    uint32_t i0 = mb.push_vert(p0, n, 0.0f, 0.0f);
    uint32_t i1 = mb.push_vert(p1, n, 1.0f, 0.0f);
    uint32_t i2 = mb.push_vert(p2, n, 1.0f, 1.0f);
    uint32_t i3 = mb.push_vert(p3, n, 0.0f, 1.0f);
    mb.push_tri(i0, i1, i2);
    mb.push_tri(i0, i2, i3);
}

static void add_displaced_sphere(MeshBuilder& mb, const Vec3& center, float radius,
                                 int stacks, int slices, float amp, float freq) {
    uint32_t base = mb.vert_count;
    const float pi = 3.14159265359f;
    for (int i = 0; i <= stacks; ++i) {
        float v = (float)i / (float)stacks;
        float theta = v * pi;
        float st = sinf(theta);
        float ct = cosf(theta);
        for (int j = 0; j <= slices; ++j) {
            float u = (float)j / (float)slices;
            float phi = u * 2.0f * pi;
            Vec3 dir(st * cosf(phi), ct, st * sinf(phi));
            float disp = 1.0f + amp * sinf(freq * dir.x) * cosf(freq * dir.y) * sinf(freq * dir.z);
            Vec3 p = center + dir * (radius * disp);
            // Approximate displaced normal via finite difference on unit sphere
            float eps = 0.02f;
            Vec3 t1, t2;
            build_onb(dir, t1, t2);
            Vec3 d1 = normalize(dir + t1 * eps);
            Vec3 d2 = normalize(dir + t2 * eps);
            float r1 = radius * (1.0f + amp * sinf(freq * d1.x) * cosf(freq * d1.y) * sinf(freq * d1.z));
            float r2 = radius * (1.0f + amp * sinf(freq * d2.x) * cosf(freq * d2.y) * sinf(freq * d2.z));
            Vec3 p1 = center + d1 * r1;
            Vec3 p2 = center + d2 * r2;
            Vec3 n = normalize(cross(p2 - p, p1 - p));
            if (dot(n, dir) < 0.0f) n = -n;
            mb.push_vert(p, n, u, v);
        }
    }
    int stride = slices + 1;
    for (int i = 0; i < stacks; ++i) {
        for (int j = 0; j < slices; ++j) {
            uint32_t a = base + (uint32_t)(i * stride + j);
            uint32_t b = a + 1;
            uint32_t c = a + (uint32_t)stride;
            uint32_t d = c + 1;
            mb.push_tri(a, c, b);
            mb.push_tri(b, c, d);
        }
    }
}

static Vec3 trefoil_pos(float t) {
    float x = sinf(t) + 2.0f * sinf(2.0f * t);
    float y = cosf(t) - 2.0f * cosf(2.0f * t);
    float z = -sinf(3.0f * t);
    return Vec3(x, z * 1.1f, y) * 0.42f;
}

static void add_trefoil_knot(MeshBuilder& mb, const Vec3& center, float tube_r, int segs, int sides) {
    uint32_t base = mb.vert_count;
    const float two_pi = 6.28318530718f;
    for (int i = 0; i <= segs; ++i) {
        float u = (float)i / (float)segs;
        float t = u * two_pi;
        Vec3 c = trefoil_pos(t);
        Vec3 c_next = trefoil_pos(t + 0.005f);
        Vec3 c_prev = trefoil_pos(t - 0.005f);
        Vec3 tangent = normalize(c_next - c_prev);
        Vec3 normal = normalize(c_next - c * 2.0f + c_prev);
        if (length_sq(normal) < 1e-6f) build_onb(tangent, normal, c_prev);
        Vec3 binormal = normalize(cross(tangent, normal));
        normal = normalize(cross(binormal, tangent));

        for (int j = 0; j <= sides; ++j) {
            float v = (float)j / (float)sides;
            float phi = v * two_pi;
            Vec3 ring_n = normalize(normal * cosf(phi) + binormal * sinf(phi));
            Vec3 p = center + c + ring_n * tube_r;
            mb.push_vert(p, ring_n, u * 4.0f, v);
        }
    }
    int stride = sides + 1;
    for (int i = 0; i < segs; ++i) {
        for (int j = 0; j < sides; ++j) {
            uint32_t a = base + (uint32_t)(i * stride + j);
            uint32_t b = a + 1;
            uint32_t c = a + (uint32_t)stride;
            uint32_t d = c + 1;
            mb.push_tri(a, b, c);
            mb.push_tri(b, d, c);
        }
    }
}

static void add_fluted_column(MeshBuilder& mb, const Vec3& base_center, float radius, float height,
                              int rings, int radial) {
    uint32_t base = mb.vert_count;
    const float two_pi = 6.28318530718f;
    for (int i = 0; i <= rings; ++i) {
        float v = (float)i / (float)rings;
        float y = base_center.y + v * height;
        float taper = 1.0f - 0.12f * v + 0.06f * sinf(v * 3.14159265f * 6.0f);
        for (int j = 0; j <= radial; ++j) {
            float u = (float)j / (float)radial;
            float phi = u * two_pi;
            float flute = 1.0f + 0.09f * cosf(12.0f * phi);
            float r = radius * taper * flute;
            Vec3 dir(cosf(phi), 0.0f, sinf(phi));
            Vec3 p(base_center.x + dir.x * r, y, base_center.z + dir.z * r);
            Vec3 n = normalize(Vec3(dir.x + 0.25f * sinf(12.0f * phi) * sinf(phi),
                                    0.05f,
                                    dir.z - 0.25f * sinf(12.0f * phi) * cosf(phi)));
            mb.push_vert(p, n, u, v);
        }
    }
    int stride = radial + 1;
    for (int i = 0; i < rings; ++i) {
        for (int j = 0; j < radial; ++j) {
            uint32_t a = base + (uint32_t)(i * stride + j);
            uint32_t b = a + 1;
            uint32_t c = a + (uint32_t)stride;
            uint32_t d = c + 1;
            mb.push_tri(a, c, b);
            mb.push_tri(b, c, d);
        }
    }
}

static void add_terrain_grid(MeshBuilder& mb, float y0, float half_w, int nx, int nz) {
    uint32_t base = mb.vert_count;
    for (int iz = 0; iz <= nz; ++iz) {
        float vz = (float)iz / (float)nz;
        float z = (vz * 2.0f - 1.0f) * half_w;
        for (int ix = 0; ix <= nx; ++ix) {
            float ux = (float)ix / (float)nx;
            float x = (ux * 2.0f - 1.0f) * half_w;
            float r = sqrtf(x * x + z * z);
            float h = 0.08f * sinf(x * 1.4f) * cosf(z * 1.4f) * clampf((r - 1.8f) * 0.45f, 0.0f, 1.0f);
            float dhdx = 0.08f * 1.4f * cosf(x * 1.4f) * cosf(z * 1.4f) * clampf((r - 1.8f) * 0.45f, 0.0f, 1.0f);
            float dhdz = -0.08f * 1.4f * sinf(x * 1.4f) * sinf(z * 1.4f) * clampf((r - 1.8f) * 0.45f, 0.0f, 1.0f);
            Vec3 n = normalize(Vec3(-dhdx, 1.0f, -dhdz));
            mb.push_vert(Vec3(x, y0 + h, z), n, ux * 8.0f, vz * 8.0f);
        }
    }
    int stride = nx + 1;
    for (int iz = 0; iz < nz; ++iz) {
        for (int ix = 0; ix < nx; ++ix) {
            uint32_t a = base + (uint32_t)(iz * stride + ix);
            uint32_t b = a + 1;
            uint32_t c = a + (uint32_t)stride;
            uint32_t d = c + 1;
            mb.push_tri(a, c, b);
            mb.push_tri(b, c, d);
        }
    }
}

struct ObjectDesc {
    MeshBuilder mb;
    uint16_t mat_id;
};

static void optimize_and_append(ObjectDesc& obj, Triangle* dst_tris, uint32_t* tri_cursor,
                                SceneStats* stats) {
    size_t idx_count = obj.mb.idx_count;
    size_t raw_vcount = obj.mb.vert_count;
    stats->raw_vertices += (uint32_t)raw_vcount;

    // 1. Real meshoptimizer vertex deduplication & remap
    uint32_t* remap = (uint32_t*)glorp_malloc(raw_vcount * sizeof(uint32_t));
    size_t unique_verts = meshopt_generateVertexRemap(
        remap, obj.mb.indices, idx_count, obj.mb.verts, raw_vcount, sizeof(Vertex));

    Vertex* opt_verts = (Vertex*)glorp_malloc(unique_verts * sizeof(Vertex));
    uint32_t* opt_indices = (uint32_t*)glorp_malloc(idx_count * sizeof(uint32_t));
    meshopt_remapVertexBuffer(opt_verts, obj.mb.verts, raw_vcount, sizeof(Vertex), remap);
    meshopt_remapIndexBuffer(opt_indices, obj.mb.indices, idx_count, remap);

    // 2. Real meshoptimizer vertex cache optimization
    meshopt_optimizeVertexCache(opt_indices, opt_indices, idx_count, unique_verts);

    // 3. Real meshoptimizer spatial triangle sorting (Morton-order locality for BVH build)
    uint32_t* sorted_indices = (uint32_t*)glorp_malloc(idx_count * sizeof(uint32_t));
    meshopt_spatialSortTriangles(sorted_indices, opt_indices, idx_count,
                                 &opt_verts[0].px, unique_verts, sizeof(Vertex));

    // 4. Real meshoptimizer meshlet clustering & cluster bounds analysis
    const size_t max_verts = 64;
    const size_t max_tris = 96;
    size_t max_meshlets = meshopt_buildMeshletsBound(idx_count, max_verts, max_tris);
    meshopt_Meshlet* meshlets = (meshopt_Meshlet*)glorp_malloc(max_meshlets * sizeof(meshopt_Meshlet));
    uint32_t* m_verts = (uint32_t*)glorp_malloc(max_meshlets * max_verts * sizeof(uint32_t));
    uint8_t* m_tris = (uint8_t*)glorp_malloc(max_meshlets * max_tris * 3);

    size_t mcount = meshopt_buildMeshlets(
        meshlets, m_verts, m_tris,
        sorted_indices, idx_count,
        &opt_verts[0].px, unique_verts, sizeof(Vertex),
        max_verts, max_tris, 0.25f);

    float radius_sum = 0.0f;
    uint32_t base_meshlet_id = stats->meshlet_count;
    for (size_t m = 0; m < mcount; ++m) {
        const meshopt_Meshlet& ml = meshlets[m];
        meshopt_Bounds b = meshopt_computeMeshletBounds(
            &m_verts[ml.vertex_offset],
            &m_tris[ml.triangle_offset],
            ml.triangle_count,
            &opt_verts[0].px, unique_verts, sizeof(Vertex));
        radius_sum += b.radius;

        for (uint32_t t = 0; t < ml.triangle_count; ++t) {
            uint32_t i0 = m_verts[ml.vertex_offset + m_tris[ml.triangle_offset + t * 3 + 0]];
            uint32_t i1 = m_verts[ml.vertex_offset + m_tris[ml.triangle_offset + t * 3 + 1]];
            uint32_t i2 = m_verts[ml.vertex_offset + m_tris[ml.triangle_offset + t * 3 + 2]];
            const Vertex& v0 = opt_verts[i0];
            const Vertex& v1 = opt_verts[i1];
            const Vertex& v2 = opt_verts[i2];
            Triangle& dst = dst_tris[(*tri_cursor)++];
            dst.v0 = Vec3(v0.px, v0.py, v0.pz);
            dst.v1 = Vec3(v1.px, v1.py, v1.pz);
            dst.v2 = Vec3(v2.px, v2.py, v2.pz);
            dst.n0 = normalize(Vec3(v0.nx, v0.ny, v0.nz));
            dst.n1 = normalize(Vec3(v1.nx, v1.ny, v1.nz));
            dst.n2 = normalize(Vec3(v2.nx, v2.ny, v2.nz));
            dst.mat_id = obj.mat_id;
            dst.meshlet_id = (uint16_t)(base_meshlet_id + (uint32_t)m);
        }
    }

    stats->opt_vertices += (uint32_t)unique_verts;
    stats->meshlet_count += (uint32_t)mcount;
    stats->avg_cluster_radius += radius_sum;
}

void build_scene(Scene* out) {
    memset(out, 0, sizeof(Scene));

    // Setup materials
    out->mat_count = 7;
    out->materials = (Material*)glorp_malloc(out->mat_count * sizeof(Material));
    // 0: Floor warm stone
    out->materials[0] = {Vec3(0.68f, 0.65f, 0.60f), Vec3(0.0f), 0.75f, 1.5f, MAT_DIFFUSE};
    // 1: Brushed gold metal (trefoil centerpiece)
    out->materials[1] = {Vec3(0.95f, 0.72f, 0.28f), Vec3(0.0f), 0.14f, 1.5f, MAT_METAL};
    // 2: Cobalt ceramic coated sphere
    out->materials[2] = {Vec3(0.18f, 0.42f, 0.84f), Vec3(0.0f), 0.20f, 1.55f, MAT_COATED};
    // 3: Jade displaced orb
    out->materials[3] = {Vec3(0.16f, 0.74f, 0.48f), Vec3(0.0f), 0.18f, 1.52f, MAT_COATED};
    // 4: Copper metallic column
    out->materials[4] = {Vec3(0.86f, 0.46f, 0.34f), Vec3(0.0f), 0.22f, 1.5f, MAT_METAL};
    // 5: Warm overhead area emitter
    out->materials[5] = {Vec3(1.0f, 0.96f, 0.88f), Vec3(9.0f, 8.2f, 7.0f), 1.0f, 1.0f, MAT_EMISSIVE};
    // 6: Terracotta backdrop wall
    out->materials[6] = {Vec3(0.76f, 0.34f, 0.28f), Vec3(0.0f), 0.85f, 1.5f, MAT_DIFFUSE};

    // Build 6 distinct procedural sub-meshes (~6,400 triangles total)
    ObjectDesc objs[6];
    objs[0].mat_id = 0; objs[0].mb.init(1024, 6144);
    add_terrain_grid(objs[0].mb, -1.25f, 6.5f, 24, 24);

    objs[1].mat_id = 1; objs[1].mb.init(2048, 12288);
    add_trefoil_knot(objs[1].mb, Vec3(0.0f, 0.35f, 0.0f), 0.24f, 64, 16);

    objs[2].mat_id = 2; objs[2].mb.init(1024, 6144);
    add_displaced_sphere(objs[2].mb, Vec3(-2.15f, -0.25f, -0.55f), 0.95f, 20, 28, 0.11f, 5.0f);

    objs[3].mat_id = 3; objs[3].mb.init(1024, 6144);
    add_displaced_sphere(objs[3].mb, Vec3(2.20f, -0.35f, -0.35f), 0.85f, 20, 28, 0.14f, 6.0f);

    objs[4].mat_id = 4; objs[4].mb.init(2048, 12288);
    add_fluted_column(objs[4].mb, Vec3(-3.2f, -1.25f, -2.8f), 0.42f, 4.2f, 12, 24);
    add_fluted_column(objs[4].mb, Vec3( 3.2f, -1.25f, -2.8f), 0.42f, 4.2f, 12, 24);
    add_fluted_column(objs[4].mb, Vec3( 0.0f, -1.25f, -3.6f), 0.48f, 4.2f, 12, 24);

    objs[5].mat_id = 5; objs[5].mb.init(64, 128);
    // Overhead softbox emitter + back accent wall (split material via emitter only)
    add_quad(objs[5].mb,
             Vec3(-2.0f, 3.8f, -1.2f), Vec3(2.0f, 3.8f, -1.2f),
             Vec3(2.0f, 3.8f,  1.2f), Vec3(-2.0f, 3.8f,  1.2f),
             Vec3(0.0f, -1.0f, 0.0f));

    uint32_t total_tris = 0;
    for (int i = 0; i < 6; ++i) {
        total_tris += objs[i].mb.idx_count / 3;
    }

    out->tris = (Triangle*)glorp_malloc((total_tris + 16) * sizeof(Triangle));
    uint32_t cursor = 0;
    for (int i = 0; i < 6; ++i) {
        optimize_and_append(objs[i], out->tris, &cursor, &out->stats);
    }

    // Add two backdrop walls directly
    auto push_wall_tri = [&](const Vec3& a, const Vec3& b, const Vec3& c, const Vec3& n, uint16_t mat) {
        Triangle& t = out->tris[cursor++];
        t.v0 = a; t.v1 = b; t.v2 = c;
        t.n0 = n; t.n1 = n; t.n2 = n;
        t.mat_id = mat;
        t.meshlet_id = (uint16_t)out->stats.meshlet_count;
    };
    Vec3 wn(0.0f, 0.0f, 1.0f);
    push_wall_tri(Vec3(-6.5f, -1.25f, -4.6f), Vec3(6.5f, -1.25f, -4.6f), Vec3(6.5f, 4.2f, -4.6f), wn, 6);
    push_wall_tri(Vec3(-6.5f, -1.25f, -4.6f), Vec3(6.5f, 4.2f, -4.6f), Vec3(-6.5f, 4.2f, -4.6f), wn, 6);

    out->tri_count = cursor;
    out->stats.triangle_count = cursor;
    if (out->stats.meshlet_count > 0) {
        out->stats.avg_cluster_radius /= (float)out->stats.meshlet_count;
    }

    out->bounds.reset();
    for (uint32_t i = 0; i < out->tri_count; ++i) {
        out->bounds.grow(out->tris[i].v0);
        out->bounds.grow(out->tris[i].v1);
        out->bounds.grow(out->tris[i].v2);
    }
}

} // namespace bvh8
