#include "scene.hpp"
#include "glorp_shim.h"
#include "meshoptimizer.h"

namespace {

struct Vertex {
    float x, y, z;
};

struct MeshBuilder {
    Vertex* verts;
    uint32_t vcount;
    uint32_t vcap;
    uint32_t* indices;
    uint32_t icount;
    uint32_t icap;
    uint32_t* tri_mats;
    uint32_t tcap;

    void init(uint32_t max_v, uint32_t max_t) {
        vcap = max_v;
        tcap = max_t;
        icap = max_t * 3;
        verts = (Vertex*)glorp_malloc(sizeof(Vertex) * vcap);
        indices = (uint32_t*)glorp_malloc(sizeof(uint32_t) * icap);
        tri_mats = (uint32_t*)glorp_malloc(sizeof(uint32_t) * tcap);
        vcount = 0;
        icount = 0;
    }

    uint32_t push_vert(float x, float y, float z) {
        uint32_t idx = vcount++;
        verts[idx] = Vertex{x, y, z};
        return idx;
    }

    void push_tri(uint32_t a, uint32_t b, uint32_t c, uint32_t mat_id) {
        uint32_t t = icount / 3;
        indices[icount++] = a;
        indices[icount++] = b;
        indices[icount++] = c;
        tri_mats[t] = mat_id;
    }
};

void add_box(MeshBuilder& mb, Vec3 c, Vec3 half, float yaw, uint32_t mat_id) {
    float cs = cosf(yaw);
    float sn = sinf(yaw);
    auto xform = [&](float lx, float ly, float lz) -> uint32_t {
        float rx = lx * cs - lz * sn;
        float rz = lx * sn + lz * cs;
        return mb.push_vert(c.x + rx, c.y + ly, c.z + rz);
    };
    uint32_t v[8] = {
        xform(-half.x, -half.y, -half.z),
        xform( half.x, -half.y, -half.z),
        xform( half.x,  half.y, -half.z),
        xform(-half.x,  half.y, -half.z),
        xform(-half.x, -half.y,  half.z),
        xform( half.x, -half.y,  half.z),
        xform( half.x,  half.y,  half.z),
        xform(-half.x,  half.y,  half.z),
    };
    const uint32_t faces[12][3] = {
        {0, 2, 1}, {0, 3, 2}, // -Z
        {4, 5, 6}, {4, 6, 7}, // +Z
        {0, 1, 5}, {0, 5, 4}, // -Y
        {3, 7, 6}, {3, 6, 2}, // +Y
        {0, 4, 7}, {0, 7, 3}, // -X
        {1, 2, 6}, {1, 6, 5}, // +X
    };
    for (int f = 0; f < 12; f++) {
        mb.push_tri(v[faces[f][0]], v[faces[f][1]], v[faces[f][2]], mat_id);
    }
}

void add_uv_sphere(MeshBuilder& mb, Vec3 center, float radius, int stacks, int slices, uint32_t mat_id) {
    uint32_t base = mb.vcount;
    for (int i = 0; i <= stacks; i++) {
        float v = (float)i / (float)stacks;
        float phi = v * (float)M_PI;
        float sp = sinf(phi);
        float cp = cosf(phi);
        for (int j = 0; j <= slices; j++) {
            float u = (float)j / (float)slices;
            float theta = u * 2.0f * (float)M_PI;
            float x = sp * cosf(theta);
            float y = cp;
            float z = sp * sinf(theta);
            mb.push_vert(center.x + radius * x, center.y + radius * y, center.z + radius * z);
        }
    }
    int row = slices + 1;
    for (int i = 0; i < stacks; i++) {
        for (int j = 0; j < slices; j++) {
            uint32_t a = base + (uint32_t)(i * row + j);
            uint32_t b = base + (uint32_t)((i + 1) * row + j);
            uint32_t c = base + (uint32_t)((i + 1) * row + j + 1);
            uint32_t d = base + (uint32_t)(i * row + j + 1);
            if (i != 0) mb.push_tri(a, b, d, mat_id);
            if (i != stacks - 1) mb.push_tri(b, c, d, mat_id);
        }
    }
}

void add_torus(MeshBuilder& mb, Vec3 center, float R, float r, int segU, int segV, float tilt, uint32_t mat_id) {
    uint32_t base = mb.vcount;
    float ct = cosf(tilt);
    float st = sinf(tilt);
    for (int i = 0; i <= segU; i++) {
        float u = (float)i / (float)segU * 2.0f * (float)M_PI;
        float cu = cosf(u), su = sinf(u);
        for (int j = 0; j <= segV; j++) {
            float v = (float)j / (float)segV * 2.0f * (float)M_PI;
            float cv = cosf(v), sv = sinf(v);
            float lx = (R + r * cv) * cu;
            float ly = r * sv;
            float lz = (R + r * cv) * su;
            float rx = lx;
            float ry = ly * ct - lz * st;
            float rz = ly * st + lz * ct;
            mb.push_vert(center.x + rx, center.y + ry, center.z + rz);
        }
    }
    int row = segV + 1;
    for (int i = 0; i < segU; i++) {
        for (int j = 0; j < segV; j++) {
            uint32_t a = base + (uint32_t)(i * row + j);
            uint32_t b = base + (uint32_t)((i + 1) * row + j);
            uint32_t c = base + (uint32_t)((i + 1) * row + j + 1);
            uint32_t d = base + (uint32_t)(i * row + j + 1);
            mb.push_tri(a, b, d, mat_id);
            mb.push_tri(b, c, d, mat_id);
        }
    }
}

void add_terrain_grid(MeshBuilder& mb, int nx, int nz, float size, uint32_t mat_id) {
    uint32_t base = mb.vcount;
    for (int iz = 0; iz <= nz; iz++) {
        float fz = ((float)iz / (float)nz - 0.5f) * size;
        for (int ix = 0; ix <= nx; ix++) {
            float fx = ((float)ix / (float)nx - 0.5f) * size;
            float fy = -1.2f + 0.14f * sinf(fx * 1.1f) * cosf(fz * 1.1f);
            mb.push_vert(fx, fy, fz);
        }
    }
    int row = nx + 1;
    for (int iz = 0; iz < nz; iz++) {
        for (int ix = 0; ix < nx; ix++) {
            uint32_t a = base + (uint32_t)(iz * row + ix);
            uint32_t b = base + (uint32_t)((iz + 1) * row + ix);
            uint32_t c = base + (uint32_t)((iz + 1) * row + ix + 1);
            uint32_t d = base + (uint32_t)(iz * row + ix + 1);
            mb.push_tri(a, b, d, mat_id);
            mb.push_tri(b, c, d, mat_id);
        }
    }
}

} // namespace

Scene build_scene_with_meshopt() {
    meshopt_setAllocator(glorp_malloc, glorp_free);

    MeshBuilder mb;
    mb.init(4096, 6144);

    // Build rich 3D scene: terrain floor + 2 high-res spheres + tilted torus + 6 architectural pillars
    add_terrain_grid(mb, 20, 20, 12.0f, 0);
    add_uv_sphere(mb, Vec3(-1.35f, -0.05f, 0.25f), 0.95f, 20, 28, 1);
    add_uv_sphere(mb, Vec3(1.55f, -0.35f, 1.1f), 0.70f, 16, 24, 2);
    add_torus(mb, Vec3(0.15f, 0.25f, -0.65f), 1.05f, 0.32f, 28, 16, 0.55f, 3);

    for (int k = 0; k < 6; k++) {
        float ang = (float)k * (float)M_PI / 3.0f + 0.3f;
        float px = 3.2f * cosf(ang);
        float pz = 3.2f * sinf(ang);
        add_box(mb, Vec3(px, 0.3f, pz), Vec3(0.35f, 1.5f, 0.35f), ang * 0.5f, (uint32_t)(4 + (k % 2)));
    }
    // Back reflector wall & canopy arch
    add_box(mb, Vec3(0.0f, 1.2f, -4.4f), Vec3(4.5f, 2.5f, 0.2f), 0.0f, 4);
    add_box(mb, Vec3(-3.8f, 0.8f, 0.0f), Vec3(0.2f, 2.1f, 4.2f), 0.0f, 5);

    uint32_t tri_count = mb.icount / 3;

    // Run real meshoptimizer pipeline: vertex deduplication, vertex cache opt, spatial triangle sort
    uint32_t* remap = (uint32_t*)glorp_malloc(sizeof(uint32_t) * mb.vcount);
    size_t unique_verts = meshopt_generateVertexRemap(
        remap, mb.indices, mb.icount, mb.verts, mb.vcount, sizeof(Vertex)
    );

    Vertex* opt_verts = (Vertex*)glorp_malloc(sizeof(Vertex) * unique_verts);
    uint32_t* opt_indices = (uint32_t*)glorp_malloc(sizeof(uint32_t) * mb.icount);
    meshopt_remapVertexBuffer(opt_verts, mb.verts, mb.vcount, sizeof(Vertex), remap);
    meshopt_remapIndexBuffer(opt_indices, mb.indices, mb.icount, remap);

    uint32_t* vcache_indices = (uint32_t*)glorp_malloc(sizeof(uint32_t) * mb.icount);
    meshopt_optimizeVertexCache(vcache_indices, opt_indices, mb.icount, unique_verts);

    uint32_t* spatial_indices = (uint32_t*)glorp_malloc(sizeof(uint32_t) * mb.icount);
    meshopt_spatialSortTriangles(
        spatial_indices, vcache_indices, mb.icount,
        &opt_verts[0].x, unique_verts, sizeof(Vertex)
    );

    Triangle* tris = (Triangle*)glorp_malloc(sizeof(Triangle) * tri_count);
    for (uint32_t t = 0; t < tri_count; t++) {
        uint32_t i0 = spatial_indices[t * 3 + 0];
        uint32_t i1 = spatial_indices[t * 3 + 1];
        uint32_t i2 = spatial_indices[t * 3 + 2];
        Vec3 v0(opt_verts[i0].x, opt_verts[i0].y, opt_verts[i0].z);
        Vec3 v1(opt_verts[i1].x, opt_verts[i1].y, opt_verts[i1].z);
        Vec3 v2(opt_verts[i2].x, opt_verts[i2].y, opt_verts[i2].z);
        Vec3 e1 = v1 - v0;
        Vec3 e2 = v2 - v0;
        Vec3 n = normalize(cross(e1, e2));
        // Recover material from centroid height/position deterministically after spatial reorder
        Vec3 cen = (v0 + v1 + v2) * (1.0f / 3.0f);
        uint32_t mat_id = 0;
        if (cen.y < -0.98f) {
            mat_id = 0;
        } else if (cen.x < -0.2f && cen.x > -2.5f && cen.z > -0.9f && cen.z < 1.4f) {
            mat_id = 1;
        } else if (cen.x > 0.7f && cen.z > 0.2f && cen.z < 2.0f) {
            mat_id = 2;
        } else if (cen.z < -0.1f && cen.z > -2.1f && cen.x > -1.4f && cen.x < 1.7f) {
            mat_id = 3;
        } else {
            mat_id = (cen.x < -3.3f) ? 5u : 4u;
        }
        tris[t] = Triangle{v0, e1, e2, n, mat_id};
    }

    const uint32_t mat_count = 6;
    Material* mats = (Material*)glorp_malloc(sizeof(Material) * mat_count);
    mats[0] = Material{Vec3(0.55f, 0.57f, 0.60f), 0.75f, 0.0f}; // terrain slate
    mats[1] = Material{Vec3(0.88f, 0.34f, 0.26f), 0.25f, 0.85f}; // copper-red sphere
    mats[2] = Material{Vec3(0.26f, 0.74f, 0.86f), 0.20f, 0.20f}; // ceramic cyan sphere
    mats[3] = Material{Vec3(0.92f, 0.78f, 0.32f), 0.18f, 0.95f}; // brushed gold torus
    mats[4] = Material{Vec3(0.76f, 0.74f, 0.70f), 0.65f, 0.0f}; // limestone pillars/wall
    mats[5] = Material{Vec3(0.28f, 0.62f, 0.38f), 0.60f, 0.0f}; // moss green side wall

    return Scene{tris, tri_count, mats, mat_count, (uint32_t)unique_verts};
}
