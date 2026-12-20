#include "culler.h"
#include <math.h>
#include <stddef.h>

static inline Vec3 vec3_sub(Vec3 a, Vec3 b) {
    return (Vec3){ a.x - b.x, a.y - b.y, a.z - b.z };
}

static inline float vec3_dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

static inline Vec3 vec3_cross(Vec3 a, Vec3 b) {
    return (Vec3){
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}

static inline Vec3 vec3_norm(Vec3 v) {
    float l = sqrtf(vec3_dot(v, v));
    if (l < 1e-7f) return (Vec3){ 0.0f, 0.0f, 1.0f };
    float inv = 1.0f / l;
    return (Vec3){ v.x * inv, v.y * inv, v.z * inv };
}

void mat4_mul(Mat4 *out, const Mat4 *a, const Mat4 *b) {
    Mat4 r;
    for (int col = 0; col < 4; col++) {
        for (int row = 0; row < 4; row++) {
            float s = 0.0f;
            for (int k = 0; k < 4; k++) {
                s += a->m[k * 4 + row] * b->m[col * 4 + k];
            }
            r.m[col * 4 + row] = s;
        }
    }
    *out = r;
}

static inline float minf(float a, float b) { return a < b ? a : b; }
static inline float maxf(float a, float b) { return a > b ? a : b; }

void mat4_perspective(Mat4 *out, float fov_y, float aspect, float near_z, float far_z) {
    float f = 1.0f / (float)tan((double)(fov_y * 0.5f));
    float nf = 1.0f / (near_z - far_z);
    for (int i = 0; i < 16; i++) out->m[i] = 0.0f;
    out->m[0] = f / aspect;
    out->m[5] = f;
    out->m[10] = (far_z + near_z) * nf;
    out->m[11] = -1.0f;
    out->m[14] = (2.0f * far_z * near_z) * nf;
}

void mat4_look_at(Mat4 *out, Vec3 eye, Vec3 target, Vec3 up) {
    Vec3 f = vec3_norm(vec3_sub(target, eye));
    Vec3 s = vec3_norm(vec3_cross(f, up));
    Vec3 u = vec3_cross(s, f);
    out->m[0] = s.x;  out->m[4] = s.y;  out->m[8]  = s.z;  out->m[12] = -vec3_dot(s, eye);
    out->m[1] = u.x;  out->m[5] = u.y;  out->m[9]  = u.z;  out->m[13] = -vec3_dot(u, eye);
    out->m[2] = -f.x; out->m[6] = -f.y; out->m[10] = -f.z; out->m[14] = vec3_dot(f, eye);
    out->m[3] = 0.0f; out->m[7] = 0.0f; out->m[11] = 0.0f; out->m[15] = 1.0f;
}

Vec4 mat4_mul_vec3(const Mat4 *m, Vec3 v) {
    return (Vec4){
        m->m[0] * v.x + m->m[4] * v.y + m->m[8]  * v.z + m->m[12],
        m->m[1] * v.x + m->m[5] * v.y + m->m[9]  * v.z + m->m[13],
        m->m[2] * v.x + m->m[6] * v.y + m->m[10] * v.z + m->m[14],
        m->m[3] * v.x + m->m[7] * v.y + m->m[11] * v.z + m->m[15]
    };
}

static inline Plane normalize_plane(float a, float b, float c, float d) {
    float len = sqrtf(a * a + b * b + c * c);
    float inv = (len > 1e-8f) ? (1.0f / len) : 1.0f;
    return (Plane){ a * inv, b * inv, c * inv, d * inv };
}

void frustum_extract_gribb_hartmann(Frustum *f, const Mat4 *vp) {
    /* Column-major VP: row r is (vp[0*4+r], vp[1*4+r], vp[2*4+r], vp[3*4+r]) */
    const float *m = vp->m;
    /* Left: row3 + row0 */
    f->planes[0] = normalize_plane(m[3] + m[0], m[7] + m[4], m[11] + m[8],  m[15] + m[12]);
    /* Right: row3 - row0 */
    f->planes[1] = normalize_plane(m[3] - m[0], m[7] - m[4], m[11] - m[8],  m[15] - m[12]);
    /* Bottom: row3 + row1 */
    f->planes[2] = normalize_plane(m[3] + m[1], m[7] + m[5], m[11] + m[9],  m[15] + m[13]);
    /* Top: row3 - row1 */
    f->planes[3] = normalize_plane(m[3] - m[1], m[7] - m[5], m[11] - m[9],  m[15] - m[13]);
    /* Near: row3 + row2 */
    f->planes[4] = normalize_plane(m[3] + m[2], m[7] + m[6], m[11] + m[10], m[15] + m[14]);
    /* Far: row3 - row2 */
    f->planes[5] = normalize_plane(m[3] - m[2], m[7] - m[6], m[11] - m[10], m[15] - m[14]);
}

CullResult frustum_test_sphere_aabb(const Frustum *f, const SceneObject *obj) {
    /* Fast bounding sphere rejection first */
    for (int i = 0; i < 6; i++) {
        const Plane *p = &f->planes[i];
        float dist = p->a * obj->center.x + p->b * obj->center.y + p->c * obj->center.z + p->d;
        if (dist < -obj->radius) return CULL_OUTSIDE;
    }

    /* Exact AABB p-vertex / n-vertex classification */
    bool all_inside = true;
    for (int i = 0; i < 6; i++) {
        const Plane *p = &f->planes[i];
        float px = (p->a >= 0.0f) ? obj->max.x : obj->min.x;
        float py = (p->b >= 0.0f) ? obj->max.y : obj->min.y;
        float pz = (p->c >= 0.0f) ? obj->max.z : obj->min.z;
        if (p->a * px + p->b * py + p->c * pz + p->d < 0.0f) {
            return CULL_OUTSIDE;
        }

        float nx = (p->a >= 0.0f) ? obj->min.x : obj->max.x;
        float ny = (p->b >= 0.0f) ? obj->min.y : obj->max.y;
        float nz = (p->c >= 0.0f) ? obj->min.z : obj->max.z;
        if (p->a * nx + p->b * ny + p->c * nz + p->d < 0.0f) {
            all_inside = false;
        }
    }
    return all_inside ? CULL_INSIDE : CULL_INTERSECT;
}

uint32_t cull_scene_objects(
    const Frustum *f,
    const SceneObject *objs,
    uint32_t count,
    uint64_t *vis_bitset,
    uint64_t *inside_bitset,
    CullStats *stats
) {
    uint32_t words = (count + 63u) >> 6;
    for (uint32_t w = 0; w < words; w++) {
        vis_bitset[w] = 0ULL;
        inside_bitset[w] = 0ULL;
    }

    uint32_t visible = 0;
    for (uint32_t i = 0; i < count; i++) {
        CullResult res = frustum_test_sphere_aabb(f, &objs[i]);
        if (res != CULL_OUTSIDE) {
            uint32_t w = i >> 6;
            uint64_t bit = 1ULL << (i & 63u);
            vis_bitset[w] |= bit;
            visible++;
            if (res == CULL_INSIDE) {
                inside_bitset[w] |= bit;
                stats->frustum_inside++;
            }
        }
    }
    stats->total_objects += count;
    stats->frustum_visible += visible;
    return visible;
}

/* Outward CCW unit cube vertices and 12 triangles */
static const Vec3 CUBE_VERTS[8] = {
    { -1.0f, -1.0f,  1.0f }, /* 0: LBF */
    {  1.0f, -1.0f,  1.0f }, /* 1: RBF */
    {  1.0f,  1.0f,  1.0f }, /* 2: RTF */
    { -1.0f,  1.0f,  1.0f }, /* 3: LTF */
    { -1.0f, -1.0f, -1.0f }, /* 4: LBB */
    {  1.0f, -1.0f, -1.0f }, /* 5: RBB */
    {  1.0f,  1.0f, -1.0f }, /* 6: RTB */
    { -1.0f,  1.0f, -1.0f }  /* 7: LTB */
};

static const uint8_t CUBE_TRIS[12][3] = {
    {0, 1, 2}, {0, 2, 3}, /* +Z front */
    {5, 4, 7}, {5, 7, 6}, /* -Z back */
    {4, 0, 3}, {4, 3, 7}, /* -X left */
    {1, 5, 6}, {1, 6, 2}, /* +X right */
    {3, 2, 6}, {3, 6, 7}, /* +Y top */
    {4, 5, 1}, {4, 1, 0}  /* -Y bottom */
};

/* Outward CCW octahedron (6 verts, 8 tris) */
static const Vec3 OCT_VERTS[6] = {
    {  1.0f,  0.0f,  0.0f },
    { -1.0f,  0.0f,  0.0f },
    {  0.0f,  1.0f,  0.0f },
    {  0.0f, -1.0f,  0.0f },
    {  0.0f,  0.0f,  1.0f },
    {  0.0f,  0.0f, -1.0f }
};

static const uint8_t OCT_TRIS[8][3] = {
    {4, 0, 2}, {0, 5, 2}, {5, 1, 2}, {1, 4, 2},
    {0, 4, 3}, {5, 0, 3}, {1, 5, 3}, {4, 1, 3}
};

void cull_visible_mesh_backfaces(
    const Mat4 *vp,
    const SceneObject *objs,
    uint32_t count,
    const uint64_t *vis_bitset,
    float viewport_w,
    float viewport_h,
    CullStats *stats
) {
    uint32_t words = (count + 63u) >> 6;
    for (uint32_t w = 0; w < words; w++) {
        uint64_t bits = vis_bitset[w];
        while (bits != 0ULL) {
            uint32_t bit = (uint32_t)__builtin_ctzll(bits);
            bits &= bits - 1ULL;
            uint32_t idx = (w << 6) | bit;
            if (idx >= count) break;

            const SceneObject *obj = &objs[idx];
            float hx = (obj->max.x - obj->min.x) * 0.5f;
            float hy = (obj->max.y - obj->min.y) * 0.5f;
            float hz = (obj->max.z - obj->min.z) * 0.5f;
            float cy = cosf(obj->yaw);
            float sy = sinf(obj->yaw);

            const Vec3 *src_v = (obj->mesh_kind == 0) ? CUBE_VERTS : OCT_VERTS;
            const uint32_t v_count = (obj->mesh_kind == 0) ? 8u : 6u;
            const uint8_t (*tris)[3] = (obj->mesh_kind == 0) ? CUBE_TRIS : OCT_TRIS;
            const uint32_t t_count = (obj->mesh_kind == 0) ? 12u : 8u;

            float sx[8], sy_s[8], inv_w[8];
            bool behind[8];

            for (uint32_t v = 0; v < v_count; v++) {
                float lx = src_v[v].x * hx;
                float ly = src_v[v].y * hy;
                float lz = src_v[v].z * hz;
                Vec3 wp = {
                    obj->center.x + lx * cy + lz * sy,
                    obj->center.y + ly,
                    obj->center.z - lx * sy + lz * cy
                };
                Vec4 clip = mat4_mul_vec3(vp, wp);
                if (clip.w <= 0.05f) {
                    behind[v] = true;
                    sx[v] = 0.0f;
                    sy_s[v] = 0.0f;
                    inv_w[v] = 0.0f;
                } else {
                    behind[v] = false;
                    float iw = 1.0f / clip.w;
                    inv_w[v] = iw;
                    sx[v] = (clip.x * iw * 0.5f + 0.5f) * viewport_w;
                    sy_s[v] = (clip.y * iw * 0.5f + 0.5f) * viewport_h; /* +Y up screen coords -> CCW > 0 */
                }
            }

            for (uint32_t t = 0; t < t_count; t++) {
                stats->tris_tested++;
                uint8_t i0 = tris[t][0];
                uint8_t i1 = tris[t][1];
                uint8_t i2 = tris[t][2];
                if (behind[i0] || behind[i1] || behind[i2]) {
                    stats->tris_offscreen++;
                    continue;
                }

                float x0 = sx[i0], y0 = sy_s[i0];
                float x1 = sx[i1], y1 = sy_s[i1];
                float x2 = sx[i2], y2 = sy_s[i2];

                /* Screen-space signed area (2 * area): CCW front-facing requires det > 0 */
                float det = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
                if (det <= 0.25f) {
                    stats->tris_backface++;
                    continue;
                }

                /* Viewport bounds scissor rejection */
                float minx = minf(x0, minf(x1, x2));
                float maxx = maxf(x0, maxf(x1, x2));
                float miny = minf(y0, minf(y1, y2));
                float maxy = maxf(y0, maxf(y1, y2));
                if (maxx < 0.0f || minx > viewport_w || maxy < 0.0f || miny > viewport_h) {
                    stats->tris_offscreen++;
                    continue;
                }

                stats->tris_passed++;
                stats->area_accum_q += (uint64_t)(det * 16.0f);
            }
        }
    }
}
