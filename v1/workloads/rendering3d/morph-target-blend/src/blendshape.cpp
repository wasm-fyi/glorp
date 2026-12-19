#include "blendshape.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

namespace {

inline Vec3 v_add(Vec3 a, Vec3 b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
inline Vec3 v_sub(Vec3 a, Vec3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline Vec3 v_scale(Vec3 a, float s) { return {a.x * s, a.y * s, a.z * s}; }
inline float v_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline Vec3 v_cross(Vec3 a, Vec3 b) {
    return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}
inline Vec3 v_norm(Vec3 a) {
    float l = sqrtf(v_dot(a, a));
    if (l < 1e-7f) return {0.0f, 0.0f, 1.0f};
    float inv = 1.0f / l;
    return {a.x * inv, a.y * inv, a.z * inv};
}

constexpr uint32_t GRID_U = 24;
constexpr uint32_t GRID_V = 24;
constexpr uint32_t NUM_TARGETS = 16;

struct RegionSpec {
    float cx, cy;
    float rx, ry;
    Vec3 disp;
    float curl;
};

constexpr RegionSpec kTargets[NUM_TARGETS] = {
    {-0.32f,  0.42f, 0.24f, 0.14f, { 0.00f,  0.075f,  0.025f},  0.15f}, // 0: L inner brow raise
    { 0.32f,  0.42f, 0.24f, 0.14f, { 0.00f,  0.075f,  0.025f}, -0.15f}, // 1: R inner brow raise
    {-0.28f,  0.38f, 0.26f, 0.15f, { 0.05f, -0.055f,  0.030f}, -0.20f}, // 2: L brow furrow
    { 0.28f,  0.38f, 0.26f, 0.15f, {-0.05f, -0.055f,  0.030f},  0.20f}, // 3: R brow furrow
    {-0.34f,  0.22f, 0.18f, 0.11f, { 0.00f, -0.065f,  0.015f},  0.00f}, // 4: L eyelid blink
    { 0.34f,  0.22f, 0.18f, 0.11f, { 0.00f, -0.065f,  0.015f},  0.00f}, // 5: R eyelid blink
    {-0.42f, -0.06f, 0.25f, 0.22f, {-0.03f,  0.050f,  0.055f},  0.10f}, // 6: L cheek puff/raise
    { 0.42f, -0.06f, 0.25f, 0.22f, { 0.03f,  0.050f,  0.055f}, -0.10f}, // 7: R cheek puff/raise
    {-0.26f, -0.28f, 0.22f, 0.14f, {-0.085f, 0.065f, -0.020f},  0.25f}, // 8: L smile corner pull
    { 0.26f, -0.28f, 0.22f, 0.14f, { 0.085f, 0.065f, -0.020f}, -0.25f}, // 9: R smile corner pull
    { 0.00f, -0.19f, 0.24f, 0.10f, { 0.00f,  0.050f,  0.045f},  0.00f}, // 10: Upper lip lift
    { 0.00f, -0.45f, 0.30f, 0.26f, { 0.00f, -0.145f, -0.035f},  0.00f}, // 11: Jaw drop
    { 0.00f, -0.28f, 0.18f, 0.16f, { 0.00f,  0.005f,  0.085f},  0.00f}, // 12: Lip pucker
    {-0.16f,  0.04f, 0.14f, 0.14f, {-0.02f,  0.042f,  0.022f},  0.12f}, // 13: L nose wrinkle
    { 0.16f,  0.04f, 0.14f, 0.14f, { 0.02f,  0.042f,  0.022f}, -0.12f}, // 14: R nose wrinkle
    { 0.00f, -0.28f, 0.34f, 0.16f, { 0.00f, -0.045f,  0.015f},  0.00f}, // 15: Mouth frown
};

} // namespace

void build_facial_base_mesh(FaceMesh *mesh) {
    mesh->vert_count = (GRID_U + 1) * (GRID_V + 1);
    mesh->tri_count = GRID_U * GRID_V * 2;

    mesh->base_pos = static_cast<Vec3 *>(glorp_malloc(mesh->vert_count * sizeof(Vec3)));
    mesh->base_norm = static_cast<Vec3 *>(glorp_malloc(mesh->vert_count * sizeof(Vec3)));
    mesh->out_pos = static_cast<Vec3 *>(glorp_malloc(mesh->vert_count * sizeof(Vec3)));
    mesh->out_norm = static_cast<Vec3 *>(glorp_malloc(mesh->vert_count * sizeof(Vec3)));
    mesh->indices = static_cast<uint32_t *>(glorp_malloc(mesh->tri_count * 3 * sizeof(uint32_t)));

    for (uint32_t iv = 0; iv <= GRID_V; iv++) {
        float v = static_cast<float>(iv) / static_cast<float>(GRID_V);
        float y = (v * 2.0f - 1.0f) * 1.05f;
        for (uint32_t iu = 0; iu <= GRID_U; iu++) {
            float u = static_cast<float>(iu) / static_cast<float>(GRID_U);
            float x = (u * 2.0f - 1.0f) * 0.85f;

            // Ellipsoidal head dome + nose bridge & brow ridge relief
            float r2 = (x * x) / 0.85f + (y * y) / 1.25f;
            float z = 0.85f * expf(-r2 * 1.35f);
            float nose = 0.18f * expf(-((x * x) / 0.018f + ((y + 0.02f) * (y + 0.02f)) / 0.06f));
            float brow = 0.05f * expf(-((y - 0.34f) * (y - 0.34f)) / 0.008f) * expf(-(x * x) / 0.25f);
            Vec3 p{x, y, z + nose + brow};

            uint32_t idx = iv * (GRID_U + 1) + iu;
            mesh->base_pos[idx] = p;
            mesh->base_norm[idx] = v_norm({x * 1.3f, y * 0.9f, z + 0.35f});
        }
    }

    uint32_t k = 0;
    for (uint32_t iv = 0; iv < GRID_V; iv++) {
        for (uint32_t iu = 0; iu < GRID_U; iu++) {
            uint32_t i0 = iv * (GRID_U + 1) + iu;
            uint32_t i1 = i0 + 1;
            uint32_t i2 = i0 + (GRID_U + 1);
            uint32_t i3 = i2 + 1;
            mesh->indices[k++] = i0; mesh->indices[k++] = i1; mesh->indices[k++] = i3;
            mesh->indices[k++] = i0; mesh->indices[k++] = i3; mesh->indices[k++] = i2;
        }
    }
}

void build_csr_blendshapes(const FaceMesh *mesh, CsrBlendshapes *csr) {
    csr->num_targets = NUM_TARGETS;
    csr->row_offsets = static_cast<uint32_t *>(glorp_malloc((NUM_TARGETS + 1) * sizeof(uint32_t)));

    // First pass: count sparse non-zero entries
    uint32_t nnz = 0;
    csr->row_offsets[0] = 0;
    for (uint32_t t = 0; t < NUM_TARGETS; t++) {
        const RegionSpec &sp = kTargets[t];
        for (uint32_t v = 0; v < mesh->vert_count; v++) {
            Vec3 p = mesh->base_pos[v];
            float dx = (p.x - sp.cx) / sp.rx;
            float dy = (p.y - sp.cy) / sp.ry;
            float d2 = dx * dx + dy * dy;
            if (d2 < 1.0f) nnz++;
        }
        csr->row_offsets[t + 1] = nnz;
    }

    csr->nnz = nnz;
    csr->vert_indices = static_cast<uint32_t *>(glorp_malloc(nnz * sizeof(uint32_t)));
    csr->pos_deltas = static_cast<Vec3 *>(glorp_malloc(nnz * sizeof(Vec3)));
    csr->norm_deltas = static_cast<Vec3 *>(glorp_malloc(nnz * sizeof(Vec3)));

    uint32_t cursor = 0;
    for (uint32_t t = 0; t < NUM_TARGETS; t++) {
        const RegionSpec &sp = kTargets[t];
        for (uint32_t v = 0; v < mesh->vert_count; v++) {
            Vec3 p = mesh->base_pos[v];
            float dx = (p.x - sp.cx) / sp.rx;
            float dy = (p.y - sp.cy) / sp.ry;
            float d2 = dx * dx + dy * dy;
            if (d2 >= 1.0f) continue;

            float falloff = 1.0f - d2;
            falloff = falloff * falloff;

            Vec3 dp = v_scale(sp.disp, falloff);
            dp.y += sp.curl * dx * falloff * 0.08f;

            // Approximate perturbed normal delta
            Vec3 dn = v_norm({-dp.x * 2.4f, -dp.y * 2.4f, falloff * 0.35f});
            dn = v_scale(v_sub(dn, mesh->base_norm[v]), falloff * 0.45f);

            csr->vert_indices[cursor] = v;
            csr->pos_deltas[cursor] = dp;
            csr->norm_deltas[cursor] = dn;
            cursor++;
        }
    }
}

void evaluate_blendshapes(FaceMesh *mesh, const CsrBlendshapes *csr, const float *weights) {
    memcpy(mesh->out_pos, mesh->base_pos, mesh->vert_count * sizeof(Vec3));
    memcpy(mesh->out_norm, mesh->base_norm, mesh->vert_count * sizeof(Vec3));

    for (uint32_t t = 0; t < csr->num_targets; t++) {
        float w = weights[t];
        if (fabsf(w) < 1e-5f) continue;
        uint32_t begin = csr->row_offsets[t];
        uint32_t end = csr->row_offsets[t + 1];
        for (uint32_t i = begin; i < end; i++) {
            uint32_t vi = csr->vert_indices[i];
            Vec3 dp = csr->pos_deltas[i];
            Vec3 dn = csr->norm_deltas[i];
            mesh->out_pos[vi].x += dp.x * w;
            mesh->out_pos[vi].y += dp.y * w;
            mesh->out_pos[vi].z += dp.z * w;
            mesh->out_norm[vi].x += dn.x * w;
            mesh->out_norm[vi].y += dn.y * w;
            mesh->out_norm[vi].z += dn.z * w;
        }
    }

    for (uint32_t v = 0; v < mesh->vert_count; v++) {
        mesh->out_norm[v] = v_norm(mesh->out_norm[v]);
    }
}

uint64_t compute_mesh_topology_metrics(const FaceMesh *mesh) {
    double area_sum = 0.0;
    Vec3 centroid_sum{0.0f, 0.0f, 0.0f};
    for (uint32_t t = 0; t < mesh->tri_count; t++) {
        Vec3 a = mesh->out_pos[mesh->indices[t * 3 + 0]];
        Vec3 b = mesh->out_pos[mesh->indices[t * 3 + 1]];
        Vec3 c = mesh->out_pos[mesh->indices[t * 3 + 2]];
        Vec3 cr = v_cross(v_sub(b, a), v_sub(c, a));
        area_sum += 0.5 * static_cast<double>(sqrtf(v_dot(cr, cr)));
        centroid_sum = v_add(centroid_sum, v_scale(v_add(a, v_add(b, c)), 1.0f / 3.0f));
    }
    uint64_t q_area = static_cast<uint64_t>(area_sum * 100000.0);
    uint64_t q_cx = static_cast<uint64_t>(fabsf(centroid_sum.x) * 10000.0f);
    uint64_t q_cy = static_cast<uint64_t>(fabsf(centroid_sum.y) * 10000.0f);
    return (q_area * 1315423911ULL) ^ (q_cx << 17) ^ q_cy;
}
