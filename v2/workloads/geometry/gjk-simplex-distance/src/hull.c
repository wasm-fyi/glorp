#include "hull.h"
#include "glorp_shim.h"
#include <math.h>

static inline v128_t v3_normalize(v128_t v) {
    float n2 = v3_norm2(v);
    if (n2 <= 1e-12f) return v3_make(1.0f, 0.0f, 0.0f);
    return v3_scale(v, 1.0f / sqrtf(n2));
}

static void build_knn_adjacency(ConvexHull *h, int32_t k) {
    int32_t n = h->n_verts;
    if (k >= n) k = n - 1;
    h->adj_off = (int32_t *)glorp_malloc((size_t)(n + 1) * sizeof(int32_t));
    h->adj_idx = (int32_t *)glorp_malloc((size_t)(n * k) * sizeof(int32_t));

    for (int32_t i = 0; i < n; i++) {
        h->adj_off[i] = i * k;
        v128_t ui = v3_normalize(h->verts[i]);
        int32_t best_idx[16];
        float best_dot[16];
        for (int32_t slot = 0; slot < k; slot++) {
            best_idx[slot] = -1;
            best_dot[slot] = -1e30f;
        }
        for (int32_t j = 0; j < n; j++) {
            if (i == j) continue;
            float d = v3_dot(ui, v3_normalize(h->verts[j]));
            if (d > best_dot[k - 1]) {
                int32_t p = k - 1;
                while (p > 0 && d > best_dot[p - 1]) {
                    best_dot[p] = best_dot[p - 1];
                    best_idx[p] = best_idx[p - 1];
                    p--;
                }
                best_dot[p] = d;
                best_idx[p] = j;
            }
        }
        for (int32_t slot = 0; slot < k; slot++) {
            h->adj_idx[i * k + slot] = best_idx[slot] >= 0 ? best_idx[slot] : ((i + slot + 1) % n);
        }
    }
    h->adj_off[n] = n * k;
}

ConvexHull *hull_make_sphere_poly(int32_t n_verts, float rx, float ry, float rz, uint64_t seed) {
    ConvexHull *h = (ConvexHull *)glorp_malloc(sizeof(ConvexHull));
    h->n_verts = n_verts;
    h->verts = (v128_t *)glorp_malloc((size_t)n_verts * sizeof(v128_t));
    h->cache_idx = 0;

    uint64_t st = seed;
    const float golden = 2.399963229728653f;
    uint64_t r0 = glorp_splitmix64(&st);
    float skew = 0.08f * (((float)(r0 & 0xFFu) / 255.0f) - 0.5f);
    for (int32_t i = 0; i < n_verts; i++) {
        float t = ((float)i + 0.5f) / (float)n_verts;
        float y = 1.0f - 2.0f * t;
        float yy = 1.0f - y * y;
        float rad = sqrtf(yy > 0.0f ? yy : 0.0f);
        float phi = (float)i * golden;
        float x = cosf(phi) * rad;
        float z = sinf(phi) * rad;
        /* Strictly convex ellipsoid + slight linear shear keeps every vertex extreme */
        h->verts[i] = v3_make((x + skew * y) * rx, y * ry, z * rz);
    }

    build_knn_adjacency(h, 14);
    hull_set_pose(h, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f);
    return h;
}

ConvexHull *hull_make_prism(int32_t sides, float r, float half_h, uint64_t seed) {
    int32_t n_verts = sides * 2;
    ConvexHull *h = (ConvexHull *)glorp_malloc(sizeof(ConvexHull));
    h->n_verts = n_verts;
    h->verts = (v128_t *)glorp_malloc((size_t)n_verts * sizeof(v128_t));
    h->cache_idx = 0;

    uint64_t st = seed;
    uint64_t rnd = glorp_splitmix64(&st);
    float aspect = 0.78f + 0.44f * ((float)(rnd & 0xFFFFu) / 65535.0f);
    const float two_pi = 6.283185307179586f;
    for (int32_t i = 0; i < sides; i++) {
        float ang = two_pi * (float)i / (float)sides;
        float cx = cosf(ang) * r;
        float cz = sinf(ang) * r * aspect;
        h->verts[i] = v3_make(cx, -half_h, cz);
        h->verts[sides + i] = v3_make(cx * 0.88f, half_h, cz * 0.88f);
    }

    build_knn_adjacency(h, 12);
    hull_set_pose(h, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f);
    return h;
}

void hull_set_pose(ConvexHull *h, float yaw, float pitch, float roll, float tx, float ty, float tz) {
    float cy = cosf(yaw), sy = sinf(yaw);
    float cp = cosf(pitch), sp = sinf(pitch);
    float cr = cosf(roll), sr = sinf(roll);

    h->rot_rows[0] = v3_make(cy * cp, cy * sp * sr - sy * cr, cy * sp * cr + sy * sr);
    h->rot_rows[1] = v3_make(sy * cp, sy * sp * sr + cy * cr, sy * sp * cr - cy * sr);
    h->rot_rows[2] = v3_make(-sp, cp * sr, cp * cr);
    h->pos = v3_make(tx, ty, tz);
}

static inline v128_t world_dir_to_local(const ConvexHull *h, v128_t d) {
    float dx = wasm_f32x4_extract_lane(d, 0);
    float dy = wasm_f32x4_extract_lane(d, 1);
    float dz = wasm_f32x4_extract_lane(d, 2);
    /* R^T * d = dx*row0 + dy*row1 + dz*row2 */
    v128_t res = v3_scale(h->rot_rows[0], dx);
    res = v3_add(res, v3_scale(h->rot_rows[1], dy));
    res = v3_add(res, v3_scale(h->rot_rows[2], dz));
    return res;
}

static inline v128_t local_pt_to_world(const ConvexHull *h, v128_t p) {
    float wx = v3_dot(h->rot_rows[0], p);
    float wy = v3_dot(h->rot_rows[1], p);
    float wz = v3_dot(h->rot_rows[2], p);
    return v3_add(v3_make(wx, wy, wz), h->pos);
}

v128_t hull_support_cached(ConvexHull *h, v128_t world_dir, int32_t *out_idx) {
    v128_t ldir = world_dir_to_local(h, world_dir);
    int32_t cur = h->cache_idx;
    if (cur < 0 || cur >= h->n_verts) cur = 0;
    float best_dot = v3_dot(h->verts[cur], ldir);

    for (int32_t iter = 0; iter < h->n_verts; iter++) {
        int32_t next_best = -1;
        int32_t start = h->adj_off[cur];
        int32_t end = h->adj_off[cur + 1];
        for (int32_t k = start; k < end; k++) {
            int32_t nb = h->adj_idx[k];
            float d = v3_dot(h->verts[nb], ldir);
            if (d > best_dot + 1e-6f) {
                best_dot = d;
                next_best = nb;
            }
        }
        if (next_best < 0) break;
        cur = next_best;
    }

    h->cache_idx = cur;
    if (out_idx) *out_idx = cur;
    return local_pt_to_world(h, h->verts[cur]);
}

v128_t hull_support_exact(const ConvexHull *h, v128_t world_dir, int32_t *out_idx) {
    v128_t ldir = world_dir_to_local(h, world_dir);
    int32_t best = 0;
    float best_dot = v3_dot(h->verts[0], ldir);
    for (int32_t i = 1; i < h->n_verts; i++) {
        float d = v3_dot(h->verts[i], ldir);
        if (d > best_dot) {
            best_dot = d;
            best = i;
        }
    }
    if (out_idx) *out_idx = best;
    return local_pt_to_world(h, h->verts[best]);
}
