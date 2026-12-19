#define STB_PERLIN_IMPLEMENTATION
#include "visbuf.hpp"
#include "meshoptimizer.h"
#include "stb_perlin.h"
#include <math.h>
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete[](void *p) noexcept { glorp_free(p); }

static void mat4_mul(const float a[16], const float b[16], float out[16]) {
    for (int r = 0; r < 4; r++) {
        for (int c = 0; c < 4; c++) {
            float acc = 0.0f;
            for (int k = 0; k < 4; k++) acc += a[r * 4 + k] * b[k * 4 + c];
            out[r * 4 + c] = acc;
        }
    }
}

static void mat4_look_at(const Vec3 &eye, const Vec3 &at, const Vec3 &up, float out[16]) {
    float fx = at.x - eye.x, fy = at.y - eye.y, fz = at.z - eye.z;
    float fl = sqrtf(fx * fx + fy * fy + fz * fz);
    fx /= fl; fy /= fl; fz /= fl;

    float sx = fy * up.z - fz * up.y;
    float sy = fz * up.x - fx * up.z;
    float sz = fx * up.y - fy * up.x;
    float sl = sqrtf(sx * sx + sy * sy + sz * sz);
    sx /= sl; sy /= sl; sz /= sl;

    float ux = sy * fz - sz * fy;
    float uy = sz * fx - sx * fz;
    float uz = sx * fy - sy * fx;

    out[0] = sx;  out[1] = sy;  out[2] = sz;  out[3]  = -(sx * eye.x + sy * eye.y + sz * eye.z);
    out[4] = ux;  out[5] = uy;  out[6] = uz;  out[7]  = -(ux * eye.x + uy * eye.y + uz * eye.z);
    out[8] = -fx; out[9] = -fy; out[10] = -fz; out[11] = (fx * eye.x + fy * eye.y + fz * eye.z);
    out[12] = 0.0f; out[13] = 0.0f; out[14] = 0.0f; out[15] = 1.0f;
}

static void mat4_persp(float fov_rad, float aspect, float zn, float zf, float out[16]) {
    float f = 1.0f / (float)tan((double)(fov_rad * 0.5f));
    memset(out, 0, sizeof(float) * 16);
    out[0] = f / aspect;
    out[5] = f;
    out[10] = (zf + zn) / (zn - zf);
    out[11] = (2.0f * zf * zn) / (zn - zf);
    out[14] = -1.0f;
}

static void append_torus_mesh(Vertex *raw_v, uint32_t &vc, uint32_t *raw_i, uint32_t &ic,
                              int seg_u, int seg_v, float R, float r) {
    uint32_t base = vc;
    for (int iu = 0; iu <= seg_u; iu++) {
        float u = (float)iu / (float)seg_u;
        float phi = u * 2.0f * (float)M_PI;
        float cp = cosf(phi), sp = sinf(phi);
        for (int iv = 0; iv <= seg_v; iv++) {
            float v = (float)iv / (float)seg_v;
            float theta = v * 2.0f * (float)M_PI;
            float ct = cosf(theta), st = sinf(theta);

            float rad = R + r * ct;
            Vertex vx;
            vx.px = rad * cp;
            vx.py = r * st;
            vx.pz = rad * sp;
            vx.nx = ct * cp;
            vx.ny = st;
            vx.nz = ct * sp;
            vx.u = u * 3.0f;
            vx.v = v * 2.0f;
            raw_v[vc++] = vx;
        }
    }
    int stride = seg_v + 1;
    for (int iu = 0; iu < seg_u; iu++) {
        for (int iv = 0; iv < seg_v; iv++) {
            uint32_t a = base + (uint32_t)(iu * stride + iv);
            uint32_t b = a + (uint32_t)stride;
            uint32_t c = b + 1u;
            uint32_t d = a + 1u;
            raw_i[ic++] = a; raw_i[ic++] = b; raw_i[ic++] = c;
            raw_i[ic++] = a; raw_i[ic++] = c; raw_i[ic++] = d;
        }
    }
}

static void append_ground_grid(Vertex *raw_v, uint32_t &vc, uint32_t *raw_i, uint32_t &ic, int n) {
    uint32_t base = vc;
    for (int iz = 0; iz <= n; iz++) {
        float v = (float)iz / (float)n;
        float z = (v - 0.5f) * 8.0f;
        for (int ix = 0; ix <= n; ix++) {
            float u = (float)ix / (float)n;
            float x = (u - 0.5f) * 8.0f;
            float y = -1.15f + 0.22f * sinf(x * 1.1f) * cosf(z * 0.9f);
            float dydx = 0.22f * 1.1f * cosf(x * 1.1f) * cosf(z * 0.9f);
            float dydz = -0.22f * 0.9f * sinf(x * 1.1f) * sinf(z * 0.9f);
            float nl = sqrtf(dydx * dydx + 1.0f + dydz * dydz);
            Vertex vx;
            vx.px = x; vx.py = y; vx.pz = z;
            vx.nx = -dydx / nl; vx.ny = 1.0f / nl; vx.nz = -dydz / nl;
            vx.u = u * 4.0f; vx.v = v * 4.0f;
            raw_v[vc++] = vx;
        }
    }
    int stride = n + 1;
    for (int iz = 0; iz < n; iz++) {
        for (int ix = 0; ix < n; ix++) {
            uint32_t a = base + (uint32_t)(iz * stride + ix);
            uint32_t b = a + 1u;
            uint32_t c = a + (uint32_t)stride + 1u;
            uint32_t d = a + (uint32_t)stride;
            raw_i[ic++] = a; raw_i[ic++] = c; raw_i[ic++] = b;
            raw_i[ic++] = a; raw_i[ic++] = d; raw_i[ic++] = c;
        }
    }
}

static void build_mip_textures(SceneData *sc) {
    const uint32_t dims[4] = { 128u, 64u, 32u, 16u };
    for (uint32_t m = 0; m < 4u; m++) {
        uint32_t dim = dims[0];
        sc->tex_mips[m][0] = (uint8_t *)glorp_malloc(dim * dim * 4u);
        for (uint32_t y = 0; y < dim; y++) {
            float v = ((float)y + 0.5f) / (float)dim;
            for (uint32_t x = 0; x < dim; x++) {
                float u = ((float)x + 0.5f) / (float)dim;
                float n = stb_perlin_noise3_seed(u * 8.0f, v * 8.0f, (float)m * 1.7f, 0, 0, 0, (int)(31u + m * 17u));
                float n2 = stb_perlin_noise3_seed(u * 20.0f, v * 20.0f, 2.3f, 0, 0, 0, (int)(73u + m * 5u));
                float checker = (((x >> 4) ^ (y >> 4)) & 1u) ? 0.92f : 0.62f;
                float r, g, b;
                if (m == 0u) {
                    r = (0.82f * checker + 0.16f * n);
                    g = (0.34f * checker + 0.12f * n2);
                    b = (0.22f * checker + 0.10f * n);
                } else if (m == 1u) {
                    r = (0.26f + 0.20f * n) * checker;
                    g = (0.58f + 0.24f * n2) * checker;
                    b = (0.82f + 0.15f * n) * checker;
                } else if (m == 2u) {
                    r = 0.85f * (0.6f + 0.35f * n);
                    g = 0.68f * (0.6f + 0.35f * n2);
                    b = 0.24f * (0.7f + 0.25f * n);
                } else {
                    r = 0.42f * checker + 0.18f * n;
                    g = 0.48f * checker + 0.20f * n2;
                    b = 0.38f * checker + 0.15f * n;
                }
                auto cl = [](float val) -> uint8_t {
                    if (val <= 0.0f) return 0;
                    if (val >= 1.0f) return 255;
                    return (uint8_t)(val * 255.0f + 0.5f);
                };
                uint8_t *px = sc->tex_mips[m][0] + (y * dim + x) * 4u;
                px[0] = cl(r); px[1] = cl(g); px[2] = cl(b); px[3] = 255;
            }
        }
        /* Box downsample mips 1..3 */
        for (uint32_t mip = 1u; mip < 4u; mip++) {
            uint32_t prev_d = dims[mip - 1u];
            uint32_t cur_d = dims[mip];
            sc->tex_mips[m][mip] = (uint8_t *)glorp_malloc(cur_d * cur_d * 4u);
            const uint8_t *src = sc->tex_mips[m][mip - 1u];
            uint8_t *dst = sc->tex_mips[m][mip];
            for (uint32_t y = 0; y < cur_d; y++) {
                for (uint32_t x = 0; x < cur_d; x++) {
                    const uint8_t *p00 = src + ((y * 2u) * prev_d + (x * 2u)) * 4u;
                    const uint8_t *p10 = p00 + 4u;
                    const uint8_t *p01 = p00 + prev_d * 4u;
                    const uint8_t *p11 = p01 + 4u;
                    uint8_t *out = dst + (y * cur_d + x) * 4u;
                    for (uint32_t c = 0; c < 4u; c++) {
                        out[c] = (uint8_t)(((uint32_t)p00[c] + p10[c] + p01[c] + p11[c] + 2u) >> 2);
                    }
                }
            }
        }
    }
}

void build_scene_and_meshlets(SceneData *sc) {
    sc->vertices = (Vertex *)glorp_malloc(sizeof(Vertex) * SceneData::MAX_VERTS);
    sc->indices = (uint32_t *)glorp_malloc(sizeof(uint32_t) * SceneData::MAX_INDICES);
    sc->meshlets = (MeshletInfo *)glorp_malloc(sizeof(MeshletInfo) * SceneData::MAX_MESHLETS);
    sc->meshlet_vertices = (uint32_t *)glorp_malloc(sizeof(uint32_t) * SceneData::MAX_MESHLET_VERTS);
    sc->meshlet_triangles = (uint8_t *)glorp_malloc(sizeof(uint8_t) * SceneData::MAX_MESHLET_TRIS);

    /* Build raw meshes: mesh A = torus (0..torus_idx), mesh B = ground grid */
    Vertex *raw_v = (Vertex *)glorp_malloc(sizeof(Vertex) * SceneData::MAX_VERTS);
    uint32_t *raw_i = (uint32_t *)glorp_malloc(sizeof(uint32_t) * SceneData::MAX_INDICES);
    uint32_t raw_vc = 0, raw_ic = 0;

    append_torus_mesh(raw_v, raw_vc, raw_i, raw_ic, 28, 16, 1.35f, 0.48f);
    uint32_t torus_ic = raw_ic;
    append_ground_grid(raw_v, raw_vc, raw_i, raw_ic, 16);

    /* Deduplicate & optimize vertex cache using vendored meshoptimizer */
    uint32_t *remap = (uint32_t *)glorp_malloc(sizeof(uint32_t) * raw_vc);
    size_t unique_verts = meshopt_generateVertexRemap(remap, raw_i, raw_ic, raw_v, raw_vc, sizeof(Vertex));
    meshopt_remapIndexBuffer(sc->indices, raw_i, raw_ic, remap);
    meshopt_remapVertexBuffer(sc->vertices, raw_v, raw_vc, sizeof(Vertex), remap);
    sc->vertex_count = (uint32_t)unique_verts;
    sc->index_count = raw_ic;

    /* Optimize vertex cache separately for torus subrange and ground subrange */
    meshopt_optimizeVertexCache(sc->indices, sc->indices, torus_ic, sc->vertex_count);
    meshopt_optimizeVertexCache(sc->indices + torus_ic, sc->indices + torus_ic, raw_ic - torus_ic, sc->vertex_count);

    glorp_free(remap);
    glorp_free(raw_i);
    glorp_free(raw_v);

    /* Build meshlets using meshoptimizer */
    const size_t max_verts = 64;
    const size_t max_tris = 124;
    const float cone_weight = 0.0f;

    meshopt_Meshlet *tmp_ml = (meshopt_Meshlet *)glorp_malloc(sizeof(meshopt_Meshlet) * SceneData::MAX_MESHLETS);
    size_t ml_torus = meshopt_buildMeshlets(
        tmp_ml, sc->meshlet_vertices, sc->meshlet_triangles,
        sc->indices, torus_ic, &sc->vertices[0].px, sc->vertex_count, sizeof(Vertex),
        max_verts, max_tris, cone_weight
    );
    uint32_t mv_off = 0, mt_off = 0;
    sc->meshlet_count = 0;
    for (size_t i = 0; i < ml_torus; i++) {
        MeshletInfo &mi = sc->meshlets[sc->meshlet_count++];
        mi.vertex_offset = tmp_ml[i].vertex_offset;
        mi.triangle_offset = tmp_ml[i].triangle_offset;
        mi.vertex_count = tmp_ml[i].vertex_count;
        mi.triangle_count = tmp_ml[i].triangle_count;
        mi.material_id = 0u;
        uint32_t end_v = mi.vertex_offset + mi.vertex_count;
        uint32_t end_t = mi.triangle_offset + ((mi.triangle_count * 3u + 3u) & ~3u);
        if (end_v > mv_off) mv_off = end_v;
        if (end_t > mt_off) mt_off = end_t;
    }

    size_t ml_ground = meshopt_buildMeshlets(
        tmp_ml, sc->meshlet_vertices + mv_off, sc->meshlet_triangles + mt_off,
        sc->indices + torus_ic, raw_ic - torus_ic, &sc->vertices[0].px, sc->vertex_count, sizeof(Vertex),
        max_verts, max_tris, cone_weight
    );
    uint32_t ground_ml_start = sc->meshlet_count;
    for (size_t i = 0; i < ml_ground; i++) {
        MeshletInfo &mi = sc->meshlets[sc->meshlet_count++];
        mi.vertex_offset = mv_off + tmp_ml[i].vertex_offset;
        mi.triangle_offset = mt_off + tmp_ml[i].triangle_offset;
        mi.vertex_count = tmp_ml[i].vertex_count;
        mi.triangle_count = tmp_ml[i].triangle_count;
        mi.material_id = 3u;
    }
    glorp_free(tmp_ml);

    /* Configure 3 instances: Torus A (mat 0), Torus B (mat 1), Ground (mat 3), plus floating Torus C (mat 2) */
    sc->instance_count = 4u;
    auto make_model = [](float tx, float ty, float tz, float ry, float s, float out[16]) {
        float c = cosf(ry), sn = sinf(ry);
        out[0] = c * s;  out[1] = 0.0f; out[2] = sn * s; out[3] = tx;
        out[4] = 0.0f;   out[5] = s;    out[6] = 0.0f;   out[7] = ty;
        out[8] = -sn * s; out[9] = 0.0f; out[10] = c * s; out[11] = tz;
        out[12] = 0.0f; out[13] = 0.0f; out[14] = 0.0f; out[15] = 1.0f;
    };

    make_model(-1.25f, 0.35f, 0.2f, 0.45f, 0.85f, sc->instances[0].model);
    sc->instances[0].meshlet_start = 0u;
    sc->instances[0].meshlet_count = (uint32_t)ml_torus;
    sc->instances[0].material_id = 0u;

    make_model(1.35f, 0.55f, -0.35f, -0.8f, 0.72f, sc->instances[1].model);
    sc->instances[1].meshlet_start = 0u;
    sc->instances[1].meshlet_count = (uint32_t)ml_torus;
    sc->instances[1].material_id = 1u;

    make_model(0.05f, 1.35f, -1.3f, 1.15f, 0.55f, sc->instances[2].model);
    sc->instances[2].meshlet_start = 0u;
    sc->instances[2].meshlet_count = (uint32_t)ml_torus;
    sc->instances[2].material_id = 2u;

    make_model(0.0f, 0.0f, 0.0f, 0.0f, 1.0f, sc->instances[3].model);
    sc->instances[3].meshlet_start = ground_ml_start;
    sc->instances[3].meshlet_count = (uint32_t)ml_ground;
    sc->instances[3].material_id = 3u;

    /* Pre-transform all vertices per instance into clip & world space */
    float view[16], proj[16], vp[16];
    mat4_look_at({ 0.0f, 2.65f, 5.2f }, { 0.0f, 0.15f, -0.2f }, { 0.0f, 1.0f, 0.0f }, view);
    mat4_persp(52.0f * (float)M_PI / 180.0f, 160.0f / 120.0f, 0.25f, 40.0f, proj);
    mat4_mul(proj, view, vp);

    sc->inst_vert_stride = sc->vertex_count;
    uint32_t total_inst_verts = sc->instance_count * sc->inst_vert_stride;
    sc->clip_positions = (Vec4 *)glorp_malloc(sizeof(Vec4) * total_inst_verts);
    sc->world_positions = (Vec3 *)glorp_malloc(sizeof(Vec3) * total_inst_verts);
    sc->world_normals = (Vec3 *)glorp_malloc(sizeof(Vec3) * total_inst_verts);

    for (uint32_t inst = 0; inst < sc->instance_count; inst++) {
        const float *M = sc->instances[inst].model;
        float mvp[16];
        mat4_mul(vp, M, mvp);
        uint32_t base = inst * sc->inst_vert_stride;
        for (uint32_t v = 0; v < sc->vertex_count; v++) {
            const Vertex &src = sc->vertices[v];
            Vec3 wp;
            wp.x = M[0] * src.px + M[1] * src.py + M[2] * src.pz + M[3];
            wp.y = M[4] * src.px + M[5] * src.py + M[6] * src.pz + M[7];
            wp.z = M[8] * src.px + M[9] * src.py + M[10] * src.pz + M[11];
            sc->world_positions[base + v] = wp;

            Vec3 wn;
            wn.x = M[0] * src.nx + M[1] * src.ny + M[2] * src.nz;
            wn.y = M[4] * src.nx + M[5] * src.ny + M[6] * src.nz;
            wn.z = M[8] * src.nx + M[9] * src.ny + M[10] * src.nz;
            float nl = sqrtf(wn.x * wn.x + wn.y * wn.y + wn.z * wn.z);
            if (nl > 1e-6f) { wn.x /= nl; wn.y /= nl; wn.z /= nl; }
            sc->world_normals[base + v] = wn;

            Vec4 cp;
            cp.x = mvp[0] * src.px + mvp[1] * src.py + mvp[2] * src.pz + mvp[3];
            cp.y = mvp[4] * src.px + mvp[5] * src.py + mvp[6] * src.pz + mvp[7];
            cp.z = mvp[8] * src.px + mvp[9] * src.py + mvp[10] * src.pz + mvp[11];
            cp.w = mvp[12] * src.px + mvp[13] * src.py + mvp[14] * src.pz + mvp[15];
            sc->clip_positions[base + v] = cp;
        }
    }

    build_mip_textures(sc);
}
