#include "radiosity.hpp"
#include "meshoptimizer.h"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }

static void emit_quad_patches(
    Vec3* verts, uint32_t* indices, uint8_t* mat_tags,
    int* v_count, int* i_count,
    Vec3 origin, Vec3 du, Vec3 dv, int nu, int nv, uint8_t tag, bool flip
) {
    int base_v = *v_count;
    for (int j = 0; j <= nv; j++) {
        for (int i = 0; i <= nu; i++) {
            float u = (float)i / (float)nu;
            float v = (float)j / (float)nv;
            verts[(*v_count)++] = v3_add(origin, v3_add(v3_scale(du, u), v3_scale(dv, v)));
        }
    }
    for (int j = 0; j < nv; j++) {
        for (int i = 0; i < nu; i++) {
            uint32_t a = (uint32_t)(base_v + j * (nu + 1) + i);
            uint32_t b = a + 1;
            uint32_t c = a + (uint32_t)(nu + 1);
            uint32_t d = c + 1;
            int tri_idx = (*i_count) / 3;
            if (!flip) {
                indices[(*i_count)++] = a; indices[(*i_count)++] = b; indices[(*i_count)++] = d;
                indices[(*i_count)++] = a; indices[(*i_count)++] = d; indices[(*i_count)++] = c;
            } else {
                indices[(*i_count)++] = a; indices[(*i_count)++] = d; indices[(*i_count)++] = b;
                indices[(*i_count)++] = a; indices[(*i_count)++] = c; indices[(*i_count)++] = d;
            }
            mat_tags[tri_idx] = tag;
            mat_tags[tri_idx + 1] = tag;
        }
    }
}

void build_spacecraft_scene(RadiositySystem* sys) {
    meshopt_setAllocator(glorp_malloc, glorp_free);

    static constexpr int MAX_V = 512;
    static constexpr int MAX_I = 1024;
    Vec3* verts = (Vec3*)glorp_malloc(sizeof(Vec3) * MAX_V);
    uint32_t* indices = (uint32_t*)glorp_malloc(sizeof(uint32_t) * MAX_I);
    uint8_t* mat_tags = (uint8_t*)glorp_malloc(MAX_I / 3);
    int v_cnt = 0;
    int i_cnt = 0;

    // 1. Spacecraft radiator bay enclosure (open at +Z deep space port)
    // Back avionics bulkhead (-Z) - high heater dissipation (tag 1)
    emit_quad_patches(verts, indices, mat_tags, &v_cnt, &i_cnt,
                      v3(-1.5f, -1.5f, -1.5f), v3(3.0f, 0, 0), v3(0, 3.0f, 0), 4, 4, 1, false);
    // Floor (-Y) MLI blanket (tag 0)
    emit_quad_patches(verts, indices, mat_tags, &v_cnt, &i_cnt,
                      v3(-1.5f, -1.5f, -1.5f), v3(3.0f, 0, 0), v3(0, 0, 3.0f), 3, 3, 0, true);
    // Ceiling (+Y) solar concentrator panel (tag 2)
    emit_quad_patches(verts, indices, mat_tags, &v_cnt, &i_cnt,
                      v3(-1.5f, 1.5f, -1.5f), v3(3.0f, 0, 0), v3(0, 0, 3.0f), 3, 3, 2, false);
    // Left wall (-X) white thermal radiator coating (tag 3)
    emit_quad_patches(verts, indices, mat_tags, &v_cnt, &i_cnt,
                      v3(-1.5f, -1.5f, -1.5f), v3(0, 3.0f, 0), v3(0, 0, 3.0f), 3, 3, 3, false);
    // Right wall (+X) white thermal radiator coating (tag 3)
    emit_quad_patches(verts, indices, mat_tags, &v_cnt, &i_cnt,
                      v3(1.5f, -1.5f, -1.5f), v3(0, 3.0f, 0), v3(0, 0, 3.0f), 3, 3, 3, true);

    // 2. Internal electronics chassis + two thermal louvre baffles
    emit_quad_patches(verts, indices, mat_tags, &v_cnt, &i_cnt,
                      v3(-0.6f, -1.5f, -0.6f), v3(1.2f, 0, 0), v3(0, 0, 1.0f), 2, 2, 1, false);
    emit_quad_patches(verts, indices, mat_tags, &v_cnt, &i_cnt,
                      v3(-0.6f, -1.5f, 0.4f), v3(1.2f, 0, 0), v3(0, 0.9f, 0), 2, 2, 1, false);
    // Louvre baffle 1 & 2 (tag 4: anodized aluminum baffle)
    emit_quad_patches(verts, indices, mat_tags, &v_cnt, &i_cnt,
                      v3(-0.9f, 0.15f, -0.4f), v3(0, 0, 1.2f), v3(0.9f, 0.45f, 0), 2, 2, 4, false);
    emit_quad_patches(verts, indices, mat_tags, &v_cnt, &i_cnt,
                      v3(0.1f, -0.15f, -0.2f), v3(0, 0, 1.1f), v3(0.9f, -0.4f, 0), 2, 2, 4, true);

    int num_tris = i_cnt / 3;

    // Optimize vertex cache and spatial Morton triangle ordering via vendor/meshoptimizer
    uint32_t* opt_idx = (uint32_t*)glorp_malloc(sizeof(uint32_t) * (size_t)i_cnt);
    meshopt_optimizeVertexCache(opt_idx, indices, (size_t)i_cnt, (size_t)v_cnt);
    uint32_t* spatial_idx = (uint32_t*)glorp_malloc(sizeof(uint32_t) * (size_t)i_cnt);
    meshopt_spatialSortTriangles(spatial_idx, opt_idx, (size_t)i_cnt, &verts[0].x, (size_t)v_cnt, sizeof(Vec3));

    sys->num_patches = num_tris;
    sys->patches = (Patch*)glorp_malloc(sizeof(Patch) * (size_t)num_tris);
    sys->form_factors = (float*)glorp_calloc((size_t)(num_tris * num_tris), sizeof(float));

    for (int p = 0; p < num_tris; p++) {
        uint32_t i0 = spatial_idx[p * 3 + 0];
        uint32_t i1 = spatial_idx[p * 3 + 1];
        uint32_t i2 = spatial_idx[p * 3 + 2];

        Patch& pat = sys->patches[p];
        pat.v0 = verts[i0];
        pat.v1 = verts[i1];
        pat.v2 = verts[i2];
        pat.center = v3_scale(v3_add(pat.v0, v3_add(pat.v1, pat.v2)), 1.0f / 3.0f);
        Vec3 cross = v3_cross(v3_sub(pat.v1, pat.v0), v3_sub(pat.v2, pat.v0));
        float len = v3_len(cross);
        pat.area = 0.5f * len;
        pat.normal = (len > 1e-7f) ? v3_scale(cross, 1.0f / len) : v3(0, 0, 1);

        // Assign material optical/thermal properties based on spatial region
        Vec3 c = pat.center;
        if (c.z < -1.45f || (fabsf(c.x) < 0.65f && c.y < -0.55f)) {
            // Heated electronics bulkhead
            pat.albedo = 0.32f;
            pat.emissivity = 0.85f;
            pat.q_emit = 18.0f;
        } else if (c.y > 1.45f) {
            // Solar absorbed flux panel
            pat.albedo = 0.45f;
            pat.emissivity = 0.78f;
            pat.q_emit = 11.5f;
        } else if (fabsf(c.x) > 1.45f) {
            // High-emissivity white thermal radiator wall
            pat.albedo = 0.82f;
            pat.emissivity = 0.92f;
            pat.q_emit = 0.5f;
        } else {
            // Anodized baffle / MLI blanket
            pat.albedo = 0.68f;
            pat.emissivity = 0.55f;
            pat.q_emit = 1.2f;
        }
        pat.rad_total = pat.q_emit;
        pat.rad_unshot = pat.q_emit;
        pat.temp_k = 295.0f;
    }
}
