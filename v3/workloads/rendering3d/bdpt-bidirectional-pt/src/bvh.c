#include "bvh.h"

static inline AABB aabb_empty(void) {
    AABB b;
    b.bmin = v3(1.0e30f, 1.0e30f, 1.0e30f);
    b.bmax = v3(-1.0e30f, -1.0e30f, -1.0e30f);
    return b;
}

static inline AABB aabb_grow_pt(AABB b, Vec3 p) {
    b.bmin = v3_min(b.bmin, p);
    b.bmax = v3_max(b.bmax, p);
    return b;
}

static inline AABB aabb_union(AABB a, AABB b) {
    AABB r;
    r.bmin = v3_min(a.bmin, b.bmin);
    r.bmax = v3_max(a.bmax, b.bmax);
    return r;
}

static inline float aabb_surface_area(AABB b) {
    Vec3 d = v3_sub(b.bmax, b.bmin);
    if (d.x < 0.0f || d.y < 0.0f || d.z < 0.0f) return 0.0f;
    return 2.0f * (d.x * d.y + d.y * d.z + d.z * d.x);
}

static AABB prim_bounds(const Primitive *p) {
    AABB b = aabb_empty();
    if (p->kind == PRIM_TRIANGLE) {
        b = aabb_grow_pt(b, p->p0);
        b = aabb_grow_pt(b, p->p1);
        b = aabb_grow_pt(b, p->p2);
        Vec3 pad = v3_splat(1.0e-4f);
        b.bmin = v3_sub(b.bmin, pad);
        b.bmax = v3_add(b.bmax, pad);
    } else {
        Vec3 r = v3_splat(p->radius + 1.0e-4f);
        b.bmin = v3_sub(p->center, r);
        b.bmax = v3_add(p->center, r);
    }
    return b;
}

static inline float vec3_axis(Vec3 v, int axis) {
    return axis == 0 ? v.x : (axis == 1 ? v.y : v.z);
}

static int build_recursive(BVH *bvh, const Scene *scene, const AABB *pboxes, int start, int count) {
    int node_idx = bvh->num_nodes++;
    BVHNode *node = &bvh->nodes[node_idx];

    AABB full = aabb_empty();
    AABB cent = aabb_empty();
    for (int i = 0; i < count; i++) {
        int pid = bvh->prim_indices[start + i];
        full = aabb_union(full, pboxes[pid]);
        cent = aabb_grow_pt(cent, scene->prims[pid].center);
    }
    node->box = full;

    if (count <= 3) {
        node->left = -1;
        node->right = -1;
        node->start = start;
        node->count = count;
        return node_idx;
    }

    /* Binned Surface Area Heuristic (8 buckets across all 3 axes) */
    enum { NUM_BINS = 8 };
    int best_axis = -1;
    int best_split = -1;
    float best_cost = (float)count; /* Leaf cost baseline */
    float parent_area = aabb_surface_area(full);
    if (parent_area <= 1.0e-9f) parent_area = 1.0e-9f;

    for (int axis = 0; axis < 3; axis++) {
        float cmin = vec3_axis(cent.bmin, axis);
        float cmax = vec3_axis(cent.bmax, axis);
        float extent = cmax - cmin;
        if (extent < 1.0e-5f) continue;

        AABB bin_box[NUM_BINS];
        int bin_cnt[NUM_BINS];
        for (int b = 0; b < NUM_BINS; b++) {
            bin_box[b] = aabb_empty();
            bin_cnt[b] = 0;
        }

        float scale = (float)NUM_BINS / extent;
        for (int i = 0; i < count; i++) {
            int pid = bvh->prim_indices[start + i];
            float c = vec3_axis(scene->prims[pid].center, axis);
            int bi = (int)((c - cmin) * scale);
            if (bi < 0) bi = 0;
            if (bi >= NUM_BINS) bi = NUM_BINS - 1;
            bin_box[bi] = aabb_union(bin_box[bi], pboxes[pid]);
            bin_cnt[bi]++;
        }

        float left_area[NUM_BINS - 1];
        int left_cnt[NUM_BINS - 1];
        AABB acc = aabb_empty();
        int cnt = 0;
        for (int b = 0; b < NUM_BINS - 1; b++) {
            acc = aabb_union(acc, bin_box[b]);
            cnt += bin_cnt[b];
            left_area[b] = aabb_surface_area(acc);
            left_cnt[b] = cnt;
        }

        acc = aabb_empty();
        cnt = 0;
        for (int b = NUM_BINS - 1; b >= 1; b--) {
            acc = aabb_union(acc, bin_box[b]);
            cnt += bin_cnt[b];
            float r_area = aabb_surface_area(acc);
            int l_cnt = left_cnt[b - 1];
            if (l_cnt > 0 && cnt > 0) {
                float cost = 0.5f + (left_area[b - 1] * (float)l_cnt + r_area * (float)cnt) / parent_area;
                if (cost < best_cost) {
                    best_cost = cost;
                    best_axis = axis;
                    best_split = b;
                }
            }
        }
    }

    if (best_axis < 0) {
        node->left = -1;
        node->right = -1;
        node->start = start;
        node->count = count;
        return node_idx;
    }

    float cmin = vec3_axis(cent.bmin, best_axis);
    float cmax = vec3_axis(cent.bmax, best_axis);
    float split_val = cmin + (cmax - cmin) * ((float)best_split / (float)NUM_BINS);

    /* In-place Hoare partition around split_val */
    int mid = start;
    for (int i = start; i < start + count; i++) {
        int pid = bvh->prim_indices[i];
        if (vec3_axis(scene->prims[pid].center, best_axis) < split_val) {
            int tmp = bvh->prim_indices[mid];
            bvh->prim_indices[mid] = pid;
            bvh->prim_indices[i] = tmp;
            mid++;
        }
    }
    int left_n = mid - start;
    if (left_n == 0 || left_n == count) {
        left_n = count / 2;
    }

    node->start = -1;
    node->count = 0;
    node->left = build_recursive(bvh, scene, pboxes, start, left_n);
    node->right = build_recursive(bvh, scene, pboxes, start + left_n, count - left_n);
    return node_idx;
}

void bvh_build(BVH *bvh, const Scene *scene) {
    AABB pboxes[MAX_PRIMS];
    for (int i = 0; i < scene->num_prims; i++) {
        bvh->prim_indices[i] = i;
        pboxes[i] = prim_bounds(&scene->prims[i]);
    }
    bvh->num_nodes = 0;
    if (scene->num_prims > 0) {
        build_recursive(bvh, scene, pboxes, 0, scene->num_prims);
    }
}

/* Relaxed-SIMD ray-AABB slab intersection using wasm_f32x4_relaxed_madd */
static inline bool ray_aabb_hit(const AABB *box, const Ray *ray, float t_max, float *t_near_out) {
    v128_t neg_orig_inv = wasm_f32x4_mul(wasm_f32x4_neg(v3_load(ray->origin)), v3_load(ray->inv_dir));
    v128_t inv_d = v3_load(ray->inv_dir);
    v128_t t0 = wasm_f32x4_relaxed_madd(v3_load(box->bmin), inv_d, neg_orig_inv);
    v128_t t1 = wasm_f32x4_relaxed_madd(v3_load(box->bmax), inv_d, neg_orig_inv);

    v128_t tmin_v = wasm_f32x4_min(t0, t1);
    v128_t tmax_v = wasm_f32x4_max(t0, t1);

    float tn = wasm_f32x4_extract_lane(tmin_v, 0);
    float tny = wasm_f32x4_extract_lane(tmin_v, 1);
    float tnz = wasm_f32x4_extract_lane(tmin_v, 2);
    if (tny > tn) tn = tny;
    if (tnz > tn) tn = tnz;
    if (ray->t_min > tn) tn = ray->t_min;

    float tf = wasm_f32x4_extract_lane(tmax_v, 0);
    float tfy = wasm_f32x4_extract_lane(tmax_v, 1);
    float tfz = wasm_f32x4_extract_lane(tmax_v, 2);
    if (tfy < tf) tf = tfy;
    if (tfz < tf) tf = tfz;
    if (t_max < tf) tf = t_max;

    *t_near_out = tn;
    return tf >= tn;
}

static inline bool intersect_prim(const Primitive *p, const Ray *ray, float t_best, HitInfo *hit, int prim_id) {
    if (p->kind == PRIM_TRIANGLE) {
        /* Moller-Trumbore ray-triangle intersection */
        Vec3 e1 = v3_sub(p->p1, p->p0);
        Vec3 e2 = v3_sub(p->p2, p->p0);
        Vec3 pvec = v3_cross(ray->dir, e2);
        float det = v3_dot(e1, pvec);
        if (absf(det) < 1.0e-8f) return false;
        float inv_det = 1.0f / det;
        Vec3 tvec = v3_sub(ray->origin, p->p0);
        float u = v3_dot(tvec, pvec) * inv_det;
        if (u < 0.0f || u > 1.0f) return false;
        Vec3 qvec = v3_cross(tvec, e1);
        float v = v3_dot(ray->dir, qvec) * inv_det;
        if (v < 0.0f || (u + v) > 1.0f) return false;
        float t = v3_dot(e2, qvec) * inv_det;
        if (t <= ray->t_min || t >= t_best) return false;

        hit->hit = true;
        hit->t = t;
        hit->pos = v3_smadd(ray->dir, t, ray->origin);
        hit->ng = p->n;
        hit->ns = p->n;
        hit->mat_id = p->mat_id;
        hit->light_id = p->light_id;
        hit->prim_id = prim_id;
        return true;
    } else {
        /* Analytic ray-sphere intersection */
        Vec3 oc = v3_sub(ray->origin, p->center);
        float b = v3_dot(oc, ray->dir);
        float c = v3_dot(oc, oc) - p->radius * p->radius;
        float disc = b * b - c;
        if (disc < 0.0f) return false;
        float sd = __builtin_sqrtf(disc);
        float t = -b - sd;
        if (t <= ray->t_min || t >= t_best) {
            t = -b + sd;
            if (t <= ray->t_min || t >= t_best) return false;
        }
        hit->hit = true;
        hit->t = t;
        hit->pos = v3_smadd(ray->dir, t, ray->origin);
        Vec3 n = v3_scale(v3_sub(hit->pos, p->center), 1.0f / p->radius);
        hit->ng = n;
        hit->ns = n;
        hit->mat_id = p->mat_id;
        hit->light_id = p->light_id;
        hit->prim_id = prim_id;
        return true;
    }
}

bool bvh_intersect(const BVH *bvh, const Scene *scene, Ray ray, HitInfo *out_hit) {
    out_hit->hit = false;
    out_hit->t = ray.t_max;
    if (bvh->num_nodes == 0) return false;

    int stack[64];
    int sp = 0;
    float root_tn = 0.0f;
    if (!ray_aabb_hit(&bvh->nodes[0].box, &ray, out_hit->t, &root_tn)) return false;
    stack[sp++] = 0;

    while (sp > 0) {
        const BVHNode *node = &bvh->nodes[stack[--sp]];
        if (node->count > 0) {
            for (int i = 0; i < node->count; i++) {
                int pid = bvh->prim_indices[node->start + i];
                intersect_prim(&scene->prims[pid], &ray, out_hit->t, out_hit, pid);
            }
        } else {
            float tn_l = 0.0f, tn_r = 0.0f;
            bool hit_l = ray_aabb_hit(&bvh->nodes[node->left].box, &ray, out_hit->t, &tn_l);
            bool hit_r = ray_aabb_hit(&bvh->nodes[node->right].box, &ray, out_hit->t, &tn_r);
            if (hit_l && hit_r) {
                if (tn_l < tn_r) {
                    stack[sp++] = node->right;
                    stack[sp++] = node->left;
                } else {
                    stack[sp++] = node->left;
                    stack[sp++] = node->right;
                }
            } else if (hit_l) {
                stack[sp++] = node->left;
            } else if (hit_r) {
                stack[sp++] = node->right;
            }
        }
    }
    return out_hit->hit;
}

bool bvh_occluded(const BVH *bvh, const Scene *scene, Vec3 p_from, Vec3 p_to) {
    Vec3 diff = v3_sub(p_to, p_from);
    float dist = v3_len(diff);
    if (dist <= 2.0f * BDPT_EPS) return false;
    Vec3 dir = v3_scale(diff, 1.0f / dist);
    Ray ray = ray_make(p_from, dir, 3.0f * BDPT_EPS, dist - 3.0f * BDPT_EPS);

    if (bvh->num_nodes == 0) return false;
    int stack[64];
    int sp = 0;
    float tn = 0.0f;
    if (!ray_aabb_hit(&bvh->nodes[0].box, &ray, ray.t_max, &tn)) return false;
    stack[sp++] = 0;

    HitInfo tmp;
    while (sp > 0) {
        const BVHNode *node = &bvh->nodes[stack[--sp]];
        if (node->count > 0) {
            for (int i = 0; i < node->count; i++) {
                int pid = bvh->prim_indices[node->start + i];
                if (intersect_prim(&scene->prims[pid], &ray, ray.t_max, &tmp, pid)) {
                    return true;
                }
            }
        } else {
            float tn_l = 0.0f, tn_r = 0.0f;
            if (ray_aabb_hit(&bvh->nodes[node->left].box, &ray, ray.t_max, &tn_l)) {
                stack[sp++] = node->left;
            }
            if (ray_aabb_hit(&bvh->nodes[node->right].box, &ray, ray.t_max, &tn_r)) {
                stack[sp++] = node->right;
            }
        }
    }
    return false;
}
