#include "obj_mtl.hpp"
#include "glorp_shim.h"
#include "meshoptimizer.h"
#include <math.h>
#include <string.h>

namespace {

inline Vec3 v_sub(Vec3 a, Vec3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline Vec3 v_scale(Vec3 a, float s) { return {a.x * s, a.y * s, a.z * s}; }
inline float v_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline Vec3 v_cross(Vec3 a, Vec3 b) {
    return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}
inline Vec3 v_norm(Vec3 a) {
    float l = sqrtf(v_dot(a, a));
    if (l < 1e-8f) return {1.0f, 0.0f, 0.0f};
    float inv = 1.0f / l;
    return {a.x * inv, a.y * inv, a.z * inv};
}

} // namespace

uint64_t deduplicate_and_build_tbn(ParsedObjScene *scene) {
    const size_t total_verts = scene->unindexed_count;
    scene->index_count = static_cast<uint32_t>(total_verts);

    uint32_t *remap = static_cast<uint32_t *>(glorp_malloc(total_verts * sizeof(uint32_t)));
    size_t unique_verts = meshopt_generateVertexRemap(
        remap,
        nullptr,
        total_verts,
        scene->unindexed_verts,
        total_verts,
        sizeof(ObjVertex)
    );

    scene->indexed_vert_count = static_cast<uint32_t>(unique_verts);
    scene->indices = static_cast<uint32_t *>(glorp_malloc(total_verts * sizeof(uint32_t)));
    scene->indexed_verts = static_cast<ObjVertex *>(glorp_malloc(unique_verts * sizeof(ObjVertex)));

    meshopt_remapIndexBuffer(scene->indices, nullptr, total_verts, remap);
    meshopt_remapVertexBuffer(scene->indexed_verts, scene->unindexed_verts, total_verts, sizeof(ObjVertex), remap);
    glorp_free(remap);

    // Eric Lengyel MikkTSpace-like TBN tangent accumulation & Gram-Schmidt orthogonalization
    Vec3 *tan1 = static_cast<Vec3 *>(glorp_calloc(unique_verts, sizeof(Vec3)));
    Vec3 *tan2 = static_cast<Vec3 *>(glorp_calloc(unique_verts, sizeof(Vec3)));

    for (uint32_t t = 0; t + 2 < scene->index_count; t += 3) {
        uint32_t i0 = scene->indices[t + 0];
        uint32_t i1 = scene->indices[t + 1];
        uint32_t i2 = scene->indices[t + 2];

        const ObjVertex &v0 = scene->indexed_verts[i0];
        const ObjVertex &v1 = scene->indexed_verts[i1];
        const ObjVertex &v2 = scene->indexed_verts[i2];

        Vec3 e1 = v_sub(v1.pos, v0.pos);
        Vec3 e2 = v_sub(v2.pos, v0.pos);
        float s1 = v1.uv.x - v0.uv.x;
        float t1 = v1.uv.y - v0.uv.y;
        float s2 = v2.uv.x - v0.uv.x;
        float t2 = v2.uv.y - v0.uv.y;

        float det = s1 * t2 - s2 * t1;
        if (fabsf(det) < 1e-10f) continue;
        float r = 1.0f / det;

        Vec3 sdir{(t2 * e1.x - t1 * e2.x) * r, (t2 * e1.y - t1 * e2.y) * r, (t2 * e1.z - t1 * e2.z) * r};
        Vec3 tdir{(s1 * e2.x - s2 * e1.x) * r, (s1 * e2.y - s2 * e1.y) * r, (s1 * e2.z - s2 * e1.z) * r};

        tan1[i0] = {tan1[i0].x + sdir.x, tan1[i0].y + sdir.y, tan1[i0].z + sdir.z};
        tan1[i1] = {tan1[i1].x + sdir.x, tan1[i1].y + sdir.y, tan1[i1].z + sdir.z};
        tan1[i2] = {tan1[i2].x + sdir.x, tan1[i2].y + sdir.y, tan1[i2].z + sdir.z};

        tan2[i0] = {tan2[i0].x + tdir.x, tan2[i0].y + tdir.y, tan2[i0].z + tdir.z};
        tan2[i1] = {tan2[i1].x + tdir.x, tan2[i1].y + tdir.y, tan2[i1].z + tdir.z};
        tan2[i2] = {tan2[i2].x + tdir.x, tan2[i2].y + tdir.y, tan2[i2].z + tdir.z};
    }

    uint32_t ortho_ok = 0;
    for (uint32_t i = 0; i < scene->indexed_vert_count; i++) {
        Vec3 n = v_norm(scene->indexed_verts[i].norm);
        Vec3 t = tan1[i];
        if (v_dot(t, t) < 1e-10f) {
            // Fallback tangent perpendicular to normal
            Vec3 up = fabsf(n.y) < 0.9f ? Vec3{0.0f, 1.0f, 0.0f} : Vec3{1.0f, 0.0f, 0.0f};
            t = v_cross(up, n);
        }
        // Gram-Schmidt orthogonalize T against N
        Vec3 ortho_t = v_norm(v_sub(t, v_scale(n, v_dot(n, t))));
        Vec3 b_calc = v_cross(n, ortho_t);
        float handedness = (v_dot(b_calc, tan2[i]) < 0.0f) ? -1.0f : 1.0f;

        scene->indexed_verts[i].norm = n;
        scene->indexed_verts[i].tangent = {ortho_t.x, ortho_t.y, ortho_t.z, handedness};

        if (fabsf(v_dot(n, ortho_t)) < 1e-4f) ortho_ok++;
    }

    glorp_free(tan1);
    glorp_free(tan2);

    // Optimize post-transform vertex cache & vertex fetch locality with meshoptimizer
    meshopt_optimizeVertexCache(scene->indices, scene->indices, scene->index_count, scene->indexed_vert_count);
    meshopt_optimizeVertexFetch(
        scene->indexed_verts,
        scene->indices,
        scene->index_count,
        scene->indexed_verts,
        scene->indexed_vert_count,
        sizeof(ObjVertex)
    );

    return (static_cast<uint64_t>(ortho_ok) << 32) | static_cast<uint64_t>(scene->indexed_vert_count);
}
