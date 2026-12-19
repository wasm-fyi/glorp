#include "grasp.h"
#include <math.h>

static inline float fminf_s(float a, float b) { return a < b ? a : b; }
static inline float fmaxf_s(float a, float b) { return a > b ? a : b; }
static inline Vec3 v3(float x, float y, float z) { Vec3 r = { x, y, z }; return r; }
static inline Vec3 v3_sub(Vec3 a, Vec3 b) { return v3(a.x - b.x, a.y - b.y, a.z - b.z); }
static inline Vec3 v3_scale(Vec3 a, float s) { return v3(a.x * s, a.y * s, a.z * s); }
static inline float v3_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline Vec3 v3_norm(Vec3 a) {
    float l = sqrtf(v3_dot(a, a));
    if (l <= 1e-8f) return v3(0.0f, 1.0f, 0.0f);
    return v3_scale(a, 1.0f / l);
}

static float deterministic_noise(uint64_t *rng, float amp) {
    uint64_t u = glorp_splitmix64(rng);
    float f1 = (float)(u & 0xFFFFu) / 65535.0f;
    float f2 = (float)((u >> 16) & 0xFFFFu) / 65535.0f;
    return ((f1 + f2) - 1.0f) * amp;
}

void synthesize_object_cloud(uint32_t obj_id, PointCloudBvh *bvh) {
    uint64_t rng = 0x517cc1b727220a95ULL ^ ((uint64_t)obj_id * 0x9e3779b97f4a7c15ULL);
    const uint32_t max_pts = 720u;
    bvh->pts = (CloudPoint *)glorp_malloc(sizeof(CloudPoint) * max_pts);
    bvh->indices = (uint32_t *)glorp_malloc(sizeof(uint32_t) * max_pts);
    bvh->nodes = (BvhNode *)glorp_malloc(sizeof(BvhNode) * (max_pts * 2u));
    bvh->count = 0;
    bvh->node_count = 0;

    if (obj_id == 0u) {
        /* Object 0: Cylindrical mug body (R=0.038m, H=0.095m) + side handle */
        for (uint32_t iy = 0; iy < 18u; iy++) {
            float y = -0.045f + 0.095f * ((float)iy / 17.0f);
            for (uint32_t ia = 0; ia < 32u; ia++) {
                float a = 2.0f * (float)M_PI * ((float)ia / 32.0f);
                float r = 0.036f + deterministic_noise(&rng, 0.0012f);
                uint32_t idx = bvh->count++;
                bvh->pts[idx].pos = v3(r * cosf(a), y + deterministic_noise(&rng, 0.0008f), r * sinf(a));
                bvh->pts[idx].normal = v3(cosf(a), 0.0f, sinf(a));
                bvh->indices[idx] = idx;
            }
        }
        /* Mug handle arc */
        for (uint32_t i = 0; i < 96u; i++) {
            float t = -0.5f * (float)M_PI + (float)M_PI * ((float)i / 95.0f);
            float hx = 0.038f + 0.024f * cosf(t);
            float hy = 0.030f * sinf(t);
            float hz = ((i & 1u) ? 0.006f : -0.006f) + deterministic_noise(&rng, 0.0007f);
            uint32_t idx = bvh->count++;
            bvh->pts[idx].pos = v3(hx, hy, hz);
            bvh->pts[idx].normal = v3(cosf(t), sinf(t), (i & 1u) ? 1.0f : -1.0f);
            bvh->indices[idx] = idx;
        }
    } else if (obj_id == 1u) {
        /* Object 1: Tapered mechanical bracket block (graspable parallel walls + flange) */
        for (uint32_t i = 0; i < 640u; i++) {
            uint32_t face = i % 6u;
            float u = ((float)((i / 6u) % 10u) + 0.5f) / 10.0f - 0.5f;
            float v = ((float)((i / 60u) % 11u) + 0.5f) / 11.0f - 0.5f;
            Vec3 p, n;
            float sx = 0.064f, sy = 0.048f, sz = 0.034f;
            if (face == 0u)      { p = v3(sx * 0.5f, u * sy, v * sz); n = v3(1, 0, 0); }
            else if (face == 1u) { p = v3(-sx * 0.5f, u * sy, v * sz); n = v3(-1, 0, 0); }
            else if (face == 2u) { p = v3(u * sx, sy * 0.5f, v * sz); n = v3(0, 1, 0); }
            else if (face == 3u) { p = v3(u * sx, -sy * 0.5f, v * sz); n = v3(0, -1, 0); }
            else if (face == 4u) { p = v3(u * sx, v * sy, sz * 0.5f); n = v3(0, 0, 1); }
            else                 { p = v3(u * sx, v * sy, -sz * 0.5f); n = v3(0, 0, -1); }
            p.x += deterministic_noise(&rng, 0.0010f);
            p.y += deterministic_noise(&rng, 0.0010f);
            p.z += deterministic_noise(&rng, 0.0010f);
            uint32_t idx = bvh->count++;
            bvh->pts[idx].pos = p;
            bvh->pts[idx].normal = n;
            bvh->indices[idx] = idx;
        }
    } else {
        /* Object 2: Ellipsoidal ergonomic valve grip + stem */
        for (uint32_t i = 0; i < 660u; i++) {
            float u = (float)(i % 33u) / 33.0f;
            float v = (float)(i / 33u + 0.5f) / 20.0f;
            float phi = u * 2.0f * (float)M_PI;
            float cos_t = 1.0f - 2.0f * v;
            float sin_t = sqrtf(fmaxf_s(0.0f, 1.0f - cos_t * cos_t));
            float rx = 0.028f, ry = 0.052f, rz = 0.032f;
            Vec3 p = v3(
                rx * sin_t * cosf(phi) + deterministic_noise(&rng, 0.0009f),
                ry * cos_t + deterministic_noise(&rng, 0.0009f),
                rz * sin_t * sinf(phi) + deterministic_noise(&rng, 0.0009f)
            );
            Vec3 n = v3_norm(v3(p.x / (rx * rx), p.y / (ry * ry), p.z / (rz * rz)));
            uint32_t idx = bvh->count++;
            bvh->pts[idx].pos = p;
            bvh->pts[idx].normal = n;
            bvh->indices[idx] = idx;
        }
    }
}

/* Estimate surface normals via local neighborhood covariance PCA (3x3 symmetric Jacobi) */
void estimate_cloud_normals(PointCloudBvh *bvh) {
    const float rad2 = 0.018f * 0.018f;
    Vec3 *new_normals = (Vec3 *)glorp_malloc(sizeof(Vec3) * bvh->count);

    for (uint32_t i = 0; i < bvh->count; i++) {
        Vec3 pi = bvh->pts[i].pos;
        float cxx = 0, cxy = 0, cxz = 0, cyy = 0, cyz = 0, czz = 0;
        uint32_t nb = 0;
        for (uint32_t j = 0; j < bvh->count; j++) {
            Vec3 d = v3_sub(bvh->pts[j].pos, pi);
            float d2 = v3_dot(d, d);
            if (d2 <= rad2) {
                cxx += d.x * d.x; cxy += d.x * d.y; cxz += d.x * d.z;
                cyy += d.y * d.y; cyz += d.y * d.z; czz += d.z * d.z;
                nb++;
            }
        }
        if (nb < 5u) {
            new_normals[i] = v3_norm(bvh->pts[i].normal);
            continue;
        }
        /* Symmetric 3x3 Jacobi eigensolver -> smallest eigenvalue eigenvector is surface normal */
        float A[3][3] = { {cxx, cxy, cxz}, {cxy, cyy, cyz}, {cxz, cyz, czz} };
        float V[3][3] = { {1, 0, 0}, {0, 1, 0}, {0, 0, 1} };
        for (int it = 0; it < 12; it++) {
            int p = 0, q = 1;
            float best = fabsf(A[0][1]);
            if (fabsf(A[0][2]) > best) { best = fabsf(A[0][2]); p = 0; q = 2; }
            if (fabsf(A[1][2]) > best) { best = fabsf(A[1][2]); p = 1; q = 2; }
            if (best < 1e-10f) break;
            float app = A[p][p], aqq = A[q][q], apq = A[p][q];
            float tau = (aqq - app) / (2.0f * apq);
            float t = (tau >= 0.0f) ? (1.0f / (tau + sqrtf(1.0f + tau * tau)))
                                    : (-1.0f / (-tau + sqrtf(1.0f + tau * tau)));
            float c = 1.0f / sqrtf(1.0f + t * t);
            float s = t * c;
            A[p][p] = app - t * apq;
            A[q][q] = aqq + t * apq;
            A[p][q] = A[q][p] = 0.0f;
            for (int r = 0; r < 3; r++) {
                if (r != p && r != q) {
                    float arp = A[r][p], arq = A[r][q];
                    A[r][p] = A[p][r] = c * arp - s * arq;
                    A[r][q] = A[q][r] = s * arp + c * arq;
                }
                float vrp = V[r][p], vrq = V[r][q];
                V[r][p] = c * vrp - s * vrq;
                V[r][q] = s * vrp + c * vrq;
            }
        }
        int min_col = 0;
        if (A[1][1] < A[min_col][min_col]) min_col = 1;
        if (A[2][2] < A[min_col][min_col]) min_col = 2;
        Vec3 eig = v3_norm(v3(V[0][min_col], V[1][min_col], V[2][min_col]));
        /* Orient consistently with prior surface hint */
        if (v3_dot(eig, bvh->pts[i].normal) < 0.0f) eig = v3_scale(eig, -1.0f);
        new_normals[i] = eig;
    }

    for (uint32_t i = 0; i < bvh->count; i++) {
        bvh->pts[i].normal = new_normals[i];
    }
    glorp_free(new_normals);
}

static int32_t build_bvh_rec(PointCloudBvh *bvh, uint32_t start, uint32_t count) {
    uint32_t nid = bvh->node_count++;
    BvhNode *n = &bvh->nodes[nid];
    n->start = start;
    n->count = count;
    n->left = -1;
    n->right = -1;

    Vec3 bmin = v3(1e9f, 1e9f, 1e9f);
    Vec3 bmax = v3(-1e9f, -1e9f, -1e9f);
    for (uint32_t i = 0; i < count; i++) {
        Vec3 p = bvh->pts[bvh->indices[start + i]].pos;
        if (p.x < bmin.x) bmin.x = p.x; if (p.y < bmin.y) bmin.y = p.y; if (p.z < bmin.z) bmin.z = p.z;
        if (p.x > bmax.x) bmax.x = p.x; if (p.y > bmax.y) bmax.y = p.y; if (p.z > bmax.z) bmax.z = p.z;
    }
    /* Inflate point leaf boxes by 6mm splat radius */
    const float pad = 0.006f;
    n->bmin = v3(bmin.x - pad, bmin.y - pad, bmin.z - pad);
    n->bmax = v3(bmax.x + pad, bmax.y + pad, bmax.z + pad);

    if (count <= 8u) return (int32_t)nid;

    Vec3 ext = v3_sub(bmax, bmin);
    int axis = 0;
    if (ext.y > ext.x && ext.y >= ext.z) axis = 1;
    else if (ext.z > ext.x && ext.z >= ext.y) axis = 2;

    float mid = (axis == 0) ? 0.5f * (bmin.x + bmax.x)
              : (axis == 1) ? 0.5f * (bmin.y + bmax.y)
                            : 0.5f * (bmin.z + bmax.z);

    uint32_t lo = start, hi = start + count;
    while (lo < hi) {
        Vec3 p = bvh->pts[bvh->indices[lo]].pos;
        float val = (axis == 0) ? p.x : (axis == 1 ? p.y : p.z);
        if (val < mid) {
            lo++;
        } else {
            hi--;
            uint32_t tmp = bvh->indices[lo];
            bvh->indices[lo] = bvh->indices[hi];
            bvh->indices[hi] = tmp;
        }
    }
    uint32_t left_cnt = lo - start;
    if (left_cnt == 0u || left_cnt == count) left_cnt = count >> 1;

    n->left = build_bvh_rec(bvh, start, left_cnt);
    n->right = build_bvh_rec(bvh, start + left_cnt, count - left_cnt);
    return (int32_t)nid;
}

void build_point_bvh(PointCloudBvh *bvh) {
    bvh->node_count = 0;
    build_bvh_rec(bvh, 0u, bvh->count);
}

static int ray_aabb(Vec3 ro, Vec3 inv_d, Vec3 bmin, Vec3 bmax, float max_t) {
    float t1 = (bmin.x - ro.x) * inv_d.x, t2 = (bmax.x - ro.x) * inv_d.x;
    float tmin = fminf_s(t1, t2), tmax = fmaxf_s(t1, t2);
    t1 = (bmin.y - ro.y) * inv_d.y; t2 = (bmax.y - ro.y) * inv_d.y;
    tmin = fmaxf_s(tmin, fminf_s(t1, t2)); tmax = fminf_s(tmax, fmaxf_s(t1, t2));
    t1 = (bmin.z - ro.z) * inv_d.z; t2 = (bmax.z - ro.z) * inv_d.z;
    tmin = fmaxf_s(tmin, fminf_s(t1, t2)); tmax = fminf_s(tmax, fmaxf_s(t1, t2));
    return tmax >= fmaxf_s(tmin, 0.0f) && tmin <= max_t;
}

int bvh_raycast_exit(const PointCloudBvh *bvh, Vec3 orig, Vec3 dir, uint32_t ignore_pt,
                     float max_dist, uint32_t *out_pt_idx, float *out_dist) {
    Vec3 inv_d = v3(
        fabsf(dir.x) > 1e-6f ? 1.0f / dir.x : 1e6f,
        fabsf(dir.y) > 1e-6f ? 1.0f / dir.y : 1e6f,
        fabsf(dir.z) > 1e-6f ? 1.0f / dir.z : 1e6f
    );
    const float splat_r2 = 0.0065f * 0.0065f;
    float best_t = max_dist;
    uint32_t best_pt = 0u;
    int found = 0;

    int32_t stack[64];
    int sp = 0;
    stack[sp++] = 0;

    while (sp > 0) {
        const BvhNode *n = &bvh->nodes[stack[--sp]];
        if (!ray_aabb(orig, inv_d, n->bmin, n->bmax, best_t)) continue;
        if (n->left < 0) {
            for (uint32_t i = 0; i < n->count; i++) {
                uint32_t pid = bvh->indices[n->start + i];
                if (pid == ignore_pt) continue;
                Vec3 rel = v3_sub(bvh->pts[pid].pos, orig);
                float t = v3_dot(rel, dir);
                if (t > 0.008f && t < best_t) {
                    Vec3 perp = v3_sub(rel, v3_scale(dir, t));
                    if (v3_dot(perp, perp) <= splat_r2) {
                        best_t = t;
                        best_pt = pid;
                        found = 1;
                    }
                }
            }
        } else {
            if (sp < 62) {
                stack[sp++] = n->left;
                stack[sp++] = n->right;
            }
        }
    }
    *out_pt_idx = best_pt;
    *out_dist = best_t;
    return found;
}

int bvh_check_box_collision(const PointCloudBvh *bvh, Vec3 bmin, Vec3 bmax, uint32_t skip_a, uint32_t skip_b) {
    int32_t stack[64];
    int sp = 0;
    stack[sp++] = 0;
    while (sp > 0) {
        const BvhNode *n = &bvh->nodes[stack[--sp]];
        if (n->bmax.x < bmin.x || n->bmin.x > bmax.x ||
            n->bmax.y < bmin.y || n->bmin.y > bmax.y ||
            n->bmax.z < bmin.z || n->bmin.z > bmax.z) continue;
        if (n->left < 0) {
            for (uint32_t i = 0; i < n->count; i++) {
                uint32_t pid = bvh->indices[n->start + i];
                if (pid == skip_a || pid == skip_b) continue;
                Vec3 p = bvh->pts[pid].pos;
                if (p.x >= bmin.x && p.x <= bmax.x &&
                    p.y >= bmin.y && p.y <= bmax.y &&
                    p.z >= bmin.z && p.z <= bmax.z) {
                    return 1;
                }
            }
        } else {
            if (sp < 62) {
                stack[sp++] = n->left;
                stack[sp++] = n->right;
            }
        }
    }
    return 0;
}
