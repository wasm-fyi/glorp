#include "vxgi.h"
#include "glorp_shim.h"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

static AABB aabb_empty(void) {
    AABB b;
    b.mn = v3(1e30f, 1e30f, 1e30f);
    b.mx = v3(-1e30f, -1e30f, -1e30f);
    return b;
}

static AABB aabb_union(AABB a, AABB b) {
    AABB r;
    r.mn = v3(a.mn.x < b.mn.x ? a.mn.x : b.mn.x,
              a.mn.y < b.mn.y ? a.mn.y : b.mn.y,
              a.mn.z < b.mn.z ? a.mn.z : b.mn.z);
    r.mx = v3(a.mx.x > b.mx.x ? a.mx.x : b.mx.x,
              a.mx.y > b.mx.y ? a.mx.y : b.mx.y,
              a.mx.z > b.mx.z ? a.mx.z : b.mx.z);
    return r;
}

static AABB aabb_expand_pt(AABB a, Vec3 p) {
    AABB r;
    r.mn = v3(a.mn.x < p.x ? a.mn.x : p.x,
              a.mn.y < p.y ? a.mn.y : p.y,
              a.mn.z < p.z ? a.mn.z : p.z);
    r.mx = v3(a.mx.x > p.x ? a.mx.x : p.x,
              a.mx.y > p.y ? a.mx.y : p.y,
              a.mx.z > p.z ? a.mx.z : p.z);
    return r;
}

static void add_mat(Scene *s, Vec3 alb, Vec3 em, float rough, float metal,
                    float nscale, float nstr, int32_t seed) {
    if (s->mat_count >= VXGI_MAX_MATS) return;
    Material *m = &s->mats[s->mat_count++];
    m->albedo = alb;
    m->emissive = em;
    m->roughness = rough;
    m->metallic = metal;
    m->noise_scale = nscale;
    m->noise_strength = nstr;
    m->noise_seed = seed;
}

static void add_tri(Scene *s, Vec3 a, Vec3 b, Vec3 c, int32_t mat_id) {
    if (s->tri_count >= VXGI_MAX_TRIS) return;
    Triangle *t = &s->tris[s->tri_count];
    t->v0 = a;
    t->v1 = b;
    t->v2 = c;
    t->normal = v3_norm(v3_cross(v3_sub(b, a), v3_sub(c, a)));
    AABB bb = aabb_empty();
    bb = aabb_expand_pt(bb, a);
    bb = aabb_expand_pt(bb, b);
    bb = aabb_expand_pt(bb, c);
    t->bounds = bb;
    t->centroid = v3_scale(v3_add(v3_add(a, b), c), 1.0f / 3.0f);
    t->mat_id = mat_id;
    s->tri_indices[s->tri_count] = s->tri_count;
    s->tri_count++;
}

static void add_quad(Scene *s, Vec3 a, Vec3 b, Vec3 c, Vec3 d, int32_t mat_id) {
    add_tri(s, a, b, c, mat_id);
    add_tri(s, a, c, d, mat_id);
}

static void add_box(Scene *s, Vec3 mn, Vec3 mx, int32_t mat_id) {
    Vec3 p000 = v3(mn.x, mn.y, mn.z);
    Vec3 p100 = v3(mx.x, mn.y, mn.z);
    Vec3 p110 = v3(mx.x, mx.y, mn.z);
    Vec3 p010 = v3(mn.x, mx.y, mn.z);
    Vec3 p001 = v3(mn.x, mn.y, mx.z);
    Vec3 p101 = v3(mx.x, mn.y, mx.z);
    Vec3 p111 = v3(mx.x, mx.y, mx.z);
    Vec3 p011 = v3(mn.x, mx.y, mx.z);
    /* +Z front */ add_quad(s, p001, p101, p111, p011, mat_id);
    /* -Z back  */ add_quad(s, p100, p000, p010, p110, mat_id);
    /* +X right */ add_quad(s, p101, p100, p110, p111, mat_id);
    /* -X left  */ add_quad(s, p000, p001, p011, p010, mat_id);
    /* +Y top   */ add_quad(s, p011, p111, p110, p010, mat_id);
    /* -Y bot   */ add_quad(s, p000, p100, p101, p001, mat_id);
}

static void add_rotated_box(Scene *s, Vec3 center, Vec3 half, float yaw, int32_t mat_id) {
    float cy = cosf(yaw);
    float sy = sinf(yaw);
    Vec3 c[8];
    for (int i = 0; i < 8; i++) {
        float lx = (i & 1) ? half.x : -half.x;
        float ly = (i & 2) ? half.y : -half.y;
        float lz = (i & 4) ? half.z : -half.z;
        float rx = lx * cy - lz * sy;
        float rz = lx * sy + lz * cy;
        c[i] = v3(center.x + rx, center.y + ly, center.z + rz);
    }
    /* +Z */ add_quad(s, c[4], c[5], c[7], c[6], mat_id);
    /* -Z */ add_quad(s, c[1], c[0], c[2], c[3], mat_id);
    /* +X */ add_quad(s, c[5], c[1], c[3], c[7], mat_id);
    /* -X */ add_quad(s, c[0], c[4], c[6], c[2], mat_id);
    /* +Y */ add_quad(s, c[6], c[7], c[3], c[2], mat_id);
    /* -Y */ add_quad(s, c[0], c[1], c[5], c[4], mat_id);
}

static int32_t bvh_build_node(Scene *s, int32_t start, int32_t count) {
    int32_t idx = s->bvh_count++;
    BVHNode *node = &s->bvh[idx];
    AABB bounds = aabb_empty();
    AABB cbounds = aabb_empty();
    for (int32_t i = 0; i < count; i++) {
        const Triangle *t = &s->tris[s->tri_indices[start + i]];
        bounds = aabb_union(bounds, t->bounds);
        cbounds = aabb_expand_pt(cbounds, t->centroid);
    }
    node->bounds = bounds;
    if (count <= 4) {
        node->left = -1;
        node->right = -1;
        node->first_tri = start;
        node->tri_count = count;
        return idx;
    }

    Vec3 ext = v3_sub(cbounds.mx, cbounds.mn);
    int axis = 0;
    if (ext.y > ext.x && ext.y >= ext.z) axis = 1;
    else if (ext.z > ext.x && ext.z > ext.y) axis = 2;

    float split = (axis == 0) ? 0.5f * (cbounds.mn.x + cbounds.mx.x)
                : (axis == 1) ? 0.5f * (cbounds.mn.y + cbounds.mx.y)
                              : 0.5f * (cbounds.mn.z + cbounds.mx.z);

    int32_t mid = start;
    for (int32_t i = start; i < start + count; i++) {
        const Triangle *t = &s->tris[s->tri_indices[i]];
        float cval = (axis == 0) ? t->centroid.x : (axis == 1) ? t->centroid.y : t->centroid.z;
        if (cval < split) {
            int32_t tmp = s->tri_indices[i];
            s->tri_indices[i] = s->tri_indices[mid];
            s->tri_indices[mid] = tmp;
            mid++;
        }
    }
    if (mid == start || mid == start + count) {
        mid = start + count / 2;
    }

    node->first_tri = -1;
    node->tri_count = 0;
    node->left = bvh_build_node(s, start, mid - start);
    node->right = bvh_build_node(s, mid, start + count - mid);
    return idx;
}

void scene_build(Scene *s, int32_t frame_idx) {
    s->tri_count = 0;
    s->bvh_count = 0;
    s->mat_count = 0;
    s->light_count = 0;

    /* 0: Warm limestone floor (Perlin textured) */
    add_mat(s, v3(0.74f, 0.71f, 0.65f), v3(0, 0, 0), 0.62f, 0.0f, 1.35f, 0.14f, 11);
    /* 1: Matte plaster white ceiling/back wall */
    add_mat(s, v3(0.82f, 0.81f, 0.78f), v3(0, 0, 0), 0.85f, 0.0f, 0.90f, 0.06f, 23);
    /* 2: Crimson bounce wall (left) */
    add_mat(s, v3(0.76f, 0.14f, 0.11f), v3(0, 0, 0), 0.78f, 0.0f, 1.10f, 0.08f, 37);
    /* 3: Emerald bounce wall (right) */
    add_mat(s, v3(0.12f, 0.64f, 0.22f), v3(0, 0, 0), 0.78f, 0.0f, 1.10f, 0.08f, 41);
    /* 4: Brushed brass glossy monolith (specular GI receiver) */
    add_mat(s, v3(0.88f, 0.68f, 0.28f), v3(0, 0, 0), 0.18f, 0.85f, 2.20f, 0.06f, 53);
    /* 5: Cobalt ceramic pedestal */
    add_mat(s, v3(0.16f, 0.34f, 0.74f), v3(0, 0, 0), 0.28f, 0.15f, 1.80f, 0.09f, 67);
    /* 6: Ceiling area emissive panel */
    add_mat(s, v3(0.95f, 0.95f, 0.95f), v3(11.0f, 10.2f, 8.8f), 0.90f, 0.0f, 0.0f, 0.0f, 0);
    /* 7: Dynamic cyan-teal neon light bar */
    add_mat(s, v3(0.80f, 0.96f, 1.00f), v3(2.2f, 7.8f, 9.5f), 0.90f, 0.0f, 0.0f, 0.0f, 0);
    /* 8: Dark slate architectural arch/columns */
    add_mat(s, v3(0.26f, 0.28f, 0.32f), v3(0, 0, 0), 0.42f, 0.20f, 1.60f, 0.10f, 79);
    /* 9: Mirror-chrome sphere/prism reflector */
    add_mat(s, v3(0.92f, 0.93f, 0.95f), v3(0, 0, 0), 0.10f, 0.96f, 0.0f, 0.0f, 0);

    /* Room enclosure: [-4, 4] x [0, 6] x [-4, 4] */
    /* Floor (y = 0, normal +Y) */
    add_quad(s, v3(-4, 0, 4), v3(4, 0, 4), v3(4, 0, -4), v3(-4, 0, -4), 0);
    /* Ceiling (y = 6, normal -Y) */
    add_quad(s, v3(-4, 6, -4), v3(4, 6, -4), v3(4, 6, 4), v3(-4, 6, 4), 1);
    /* Back wall (z = -4, normal +Z) */
    add_quad(s, v3(-4, 0, -4), v3(4, 0, -4), v3(4, 6, -4), v3(-4, 6, -4), 1);
    /* Left wall (x = -4, normal +X) */
    add_quad(s, v3(-4, 0, 4), v3(-4, 0, -4), v3(-4, 6, -4), v3(-4, 6, 4), 2);
    /* Right wall (x = +4, normal -X) */
    add_quad(s, v3(4, 0, -4), v3(4, 0, 4), v3(4, 6, 4), v3(4, 6, -4), 3);

    /* Ceiling skylight emissive panel */
    add_quad(s, v3(-1.4f, 5.95f, -1.2f), v3(1.4f, 5.95f, -1.2f),
                v3(1.4f, 5.95f, 1.2f), v3(-1.4f, 5.95f, 1.2f), 6);

    /* Two architectural columns + overhead lintel arch (creates indirect bounce cavities) */
    add_box(s, v3(-2.6f, 0.0f, -2.5f), v3(-1.9f, 5.2f, -1.8f), 8);
    add_box(s, v3( 1.9f, 0.0f, -2.5f), v3( 2.6f, 5.2f, -1.8f), 8);
    add_box(s, v3(-2.7f, 4.5f, -2.55f), v3( 2.7f, 5.25f, -1.75f), 8);

    /* Rotated tall brushed-brass monolith (left-center) */
    add_rotated_box(s, v3(-1.25f, 1.55f, -0.55f), v3(0.75f, 1.55f, 0.75f), 0.34f, 4);

    /* Rotated cobalt ceramic pedestal + chrome top cube (right-front) */
    add_rotated_box(s, v3(1.35f, 0.80f, 0.55f), v3(0.85f, 0.80f, 0.85f), -0.42f, 5);
    add_rotated_box(s, v3(1.35f, 2.05f, 0.55f), v3(0.45f, 0.45f, 0.45f), 0.25f + 0.22f * frame_idx, 9);

    /* Stepped central plinth & low baffle wall (forces multi-bounce occlusion) */
    add_box(s, v3(-0.75f, 0.0f, 1.15f), v3(0.55f, 0.48f, 2.15f), 0);
    add_box(s, v3(-3.95f, 1.9f, -0.35f), v3(-2.45f, 2.15f, 1.35f), 1);

    /* Dynamic moving emissive neon bar (changes position between frame 0 and frame 1) */
    float bar_x = (frame_idx == 0) ? 2.65f : -2.20f;
    float bar_y = (frame_idx == 0) ? 2.85f : 3.35f;
    add_box(s, v3(bar_x - 0.16f, bar_y - 0.16f, -1.4f),
               v3(bar_x + 0.16f, bar_y + 0.16f,  1.2f), 7);

    /* Area lights for direct shadow-tested lighting */
    s->lights[0].pos = v3(0.0f, 5.75f, 0.0f);
    s->lights[0].color = v3(1.00f, 0.95f, 0.86f);
    s->lights[0].intensity = 28.0f;
    s->lights[0].radius = 1.2f;

    s->lights[1].pos = v3(bar_x, bar_y, -0.1f);
    s->lights[1].color = v3(0.32f, 0.86f, 1.00f);
    s->lights[1].intensity = 11.5f;
    s->lights[1].radius = 0.45f;

    s->light_count = 2;

    bvh_build_node(s, 0, s->tri_count);
}

void scene_eval_material(const Material *m, Vec3 pos, Vec3 *out_albedo, float *out_roughness) {
    Vec3 alb = m->albedo;
    float rough = m->roughness;
    if (m->noise_strength > 0.0f && m->noise_scale > 0.0f) {
        float n = stb_perlin_noise3_seed(
            pos.x * m->noise_scale,
            pos.y * m->noise_scale,
            pos.z * m->noise_scale,
            0, 0, 0, m->noise_seed
        );
        float n2 = stb_perlin_noise3_seed(
            pos.x * m->noise_scale * 2.1f + 3.7f,
            pos.y * m->noise_scale * 2.1f - 1.3f,
            pos.z * m->noise_scale * 2.1f + 5.1f,
            0, 0, 0, m->noise_seed + 7
        );
        float fbm = 0.67f * n + 0.33f * n2;
        float mod = 1.0f + fbm * m->noise_strength;
        alb = v3(clampf(alb.x * mod, 0.02f, 0.98f),
                 clampf(alb.y * mod, 0.02f, 0.98f),
                 clampf(alb.z * mod, 0.02f, 0.98f));
        rough = clampf(rough + fbm * 0.08f, 0.06f, 0.98f);
    }
    *out_albedo = alb;
    *out_roughness = rough;
}

static bool ray_aabb(Vec3 ro, Vec3 inv_rd, AABB b, float t_min, float t_max) {
    float tx1 = (b.mn.x - ro.x) * inv_rd.x;
    float tx2 = (b.mx.x - ro.x) * inv_rd.x;
    float tmin = tx1 < tx2 ? tx1 : tx2;
    float tmax = tx1 > tx2 ? tx1 : tx2;
    if (tmin > t_min) t_min = tmin;
    if (tmax < t_max) t_max = tmax;

    float ty1 = (b.mn.y - ro.y) * inv_rd.y;
    float ty2 = (b.mx.y - ro.y) * inv_rd.y;
    tmin = ty1 < ty2 ? ty1 : ty2;
    tmax = ty1 > ty2 ? ty1 : ty2;
    if (tmin > t_min) t_min = tmin;
    if (tmax < t_max) t_max = tmax;

    float tz1 = (b.mn.z - ro.z) * inv_rd.z;
    float tz2 = (b.mx.z - ro.z) * inv_rd.z;
    tmin = tz1 < tz2 ? tz1 : tz2;
    tmax = tz1 > tz2 ? tz1 : tz2;
    if (tmin > t_min) t_min = tmin;
    if (tmax < t_max) t_max = tmax;

    return t_max >= t_min;
}

static bool ray_tri(Vec3 ro, Vec3 rd, const Triangle *tri, float t_min, float t_max, float *out_t) {
    Vec3 e1 = v3_sub(tri->v1, tri->v0);
    Vec3 e2 = v3_sub(tri->v2, tri->v0);
    Vec3 p = v3_cross(rd, e2);
    float det = v3_dot(e1, p);
    if (fabsf(det) < 1e-7f) return false;
    float inv_det = 1.0f / det;
    Vec3 tv = v3_sub(ro, tri->v0);
    float u = v3_dot(tv, p) * inv_det;
    if (u < 0.0f || u > 1.0f) return false;
    Vec3 q = v3_cross(tv, e1);
    float v = v3_dot(rd, q) * inv_det;
    if (v < 0.0f || u + v > 1.0f) return false;
    float t = v3_dot(e2, q) * inv_det;
    if (t < t_min || t > t_max) return false;
    *out_t = t;
    return true;
}

RayHit scene_intersect(const Scene *scene, Vec3 ro, Vec3 rd, float t_min, float t_max) {
    RayHit best;
    best.t = t_max;
    best.hit = false;
    best.tri_idx = -1;
    best.pos = v3(0, 0, 0);
    best.normal = v3(0, 1, 0);

    Vec3 inv_rd = v3(
        fabsf(rd.x) > 1e-8f ? 1.0f / rd.x : 1e8f,
        fabsf(rd.y) > 1e-8f ? 1.0f / rd.y : 1e8f,
        fabsf(rd.z) > 1e-8f ? 1.0f / rd.z : 1e8f
    );

    int32_t stack[64];
    int32_t sp = 0;
    stack[sp++] = 0;

    while (sp > 0) {
        int32_t idx = stack[--sp];
        const BVHNode *node = &scene->bvh[idx];
        if (!ray_aabb(ro, inv_rd, node->bounds, t_min, best.t)) continue;
        if (node->tri_count > 0) {
            for (int32_t i = 0; i < node->tri_count; i++) {
                int32_t tid = scene->tri_indices[node->first_tri + i];
                float t_hit;
                if (ray_tri(ro, rd, &scene->tris[tid], t_min, best.t, &t_hit)) {
                    best.t = t_hit;
                    best.tri_idx = tid;
                    best.hit = true;
                }
            }
        } else {
            if (node->right >= 0) stack[sp++] = node->right;
            if (node->left >= 0) stack[sp++] = node->left;
        }
    }

    if (best.hit) {
        best.pos = v3_add(ro, v3_scale(rd, best.t));
        Vec3 n = scene->tris[best.tri_idx].normal;
        if (v3_dot(n, rd) > 0.0f) n = v3_scale(n, -1.0f);
        best.normal = n;
    }
    return best;
}

bool scene_occluded(const Scene *scene, Vec3 ro, Vec3 rd, float t_min, float t_max) {
    Vec3 inv_rd = v3(
        fabsf(rd.x) > 1e-8f ? 1.0f / rd.x : 1e8f,
        fabsf(rd.y) > 1e-8f ? 1.0f / rd.y : 1e8f,
        fabsf(rd.z) > 1e-8f ? 1.0f / rd.z : 1e8f
    );

    int32_t stack[64];
    int32_t sp = 0;
    stack[sp++] = 0;

    while (sp > 0) {
        int32_t idx = stack[--sp];
        const BVHNode *node = &scene->bvh[idx];
        if (!ray_aabb(ro, inv_rd, node->bounds, t_min, t_max)) continue;
        if (node->tri_count > 0) {
            for (int32_t i = 0; i < node->tri_count; i++) {
                int32_t tid = scene->tri_indices[node->first_tri + i];
                const Triangle *tri = &scene->tris[tid];
                /* Emissive light geometry does not cast shadows onto itself */
                if (scene->mats[tri->mat_id].emissive.x > 0.5f ||
                    scene->mats[tri->mat_id].emissive.y > 0.5f ||
                    scene->mats[tri->mat_id].emissive.z > 0.5f) {
                    continue;
                }
                float t_hit;
                if (ray_tri(ro, rd, tri, t_min, t_max, &t_hit)) {
                    return true;
                }
            }
        } else {
            if (node->right >= 0) stack[sp++] = node->right;
            if (node->left >= 0) stack[sp++] = node->left;
        }
    }
    return false;
}

/* Cook-Torrance GGX direct illumination with shadow rays */
Vec3 scene_direct_lighting(const Scene *scene, Vec3 pos, Vec3 normal, Vec3 view_dir,
                           Vec3 albedo, float roughness, float metallic) {
    Vec3 accum = v3(0.0f, 0.0f, 0.0f);
    float a = roughness * roughness;
    float a2 = a * a;
    float ndotv = clampf(v3_dot(normal, view_dir), 0.001f, 1.0f);
    Vec3 f0 = v3(
        0.04f * (1.0f - metallic) + albedo.x * metallic,
        0.04f * (1.0f - metallic) + albedo.y * metallic,
        0.04f * (1.0f - metallic) + albedo.z * metallic
    );

    for (int32_t li = 0; li < scene->light_count; li++) {
        const AreaLight *L = &scene->lights[li];
        Vec3 to_l = v3_sub(L->pos, pos);
        float dist2 = v3_dot(to_l, to_l);
        float dist = sqrtf(dist2);
        if (dist < 1e-4f) continue;
        Vec3 ldir = v3_scale(to_l, 1.0f / dist);
        float ndotl = v3_dot(normal, ldir);
        if (ndotl <= 0.0f) continue;

        Vec3 shadow_o = v3_add(pos, v3_scale(normal, 0.025f));
        if (scene_occluded(scene, shadow_o, ldir, 0.01f, dist - 0.08f)) {
            continue;
        }

        Vec3 h = v3_norm(v3_add(view_dir, ldir));
        float ndoth = clampf(v3_dot(normal, h), 0.0f, 1.0f);
        float vdoth = clampf(v3_dot(view_dir, h), 0.0f, 1.0f);

        float denom = (ndoth * ndoth) * (a2 - 1.0f) + 1.0f;
        float D = a2 / (3.14159265f * denom * denom + 1e-5f);
        float k = (roughness + 1.0f);
        k = (k * k) * 0.125f;
        float gv = ndotv / (ndotv * (1.0f - k) + k);
        float gl = ndotl / (ndotl * (1.0f - k) + k);
        float G = gv * gl;

        float fpow = 1.0f - vdoth;
        float f5 = fpow * fpow * fpow * fpow * fpow;
        Vec3 F = v3(
            f0.x + (1.0f - f0.x) * f5,
            f0.y + (1.0f - f0.y) * f5,
            f0.z + (1.0f - f0.z) * f5
        );

        float spec_denom = 4.0f * ndotv * ndotl + 1e-4f;
        Vec3 spec = v3_scale(F, (D * G) / spec_denom);
        Vec3 kd = v3((1.0f - F.x) * (1.0f - metallic),
                     (1.0f - F.y) * (1.0f - metallic),
                     (1.0f - F.z) * (1.0f - metallic));
        Vec3 diff = v3_scale(v3_mul(kd, albedo), 1.0f / 3.14159265f);

        float atten = L->intensity / (dist2 + L->radius * L->radius + 0.5f);
        Vec3 rad = v3_scale(L->color, atten * ndotl);
        accum = v3_add(accum, v3_mul(v3_add(diff, spec), rad));
    }
    return accum;
}

void scene_render_gbuffer(const Scene *scene, Vec3 cam_pos, Vec3 cam_target,
                          GBufferPixel *gbuf) {
    Vec3 forward = v3_norm(v3_sub(cam_target, cam_pos));
    Vec3 right = v3_norm(v3_cross(forward, v3(0.0f, 1.0f, 0.0f)));
    Vec3 up = v3_cross(right, forward);

    float aspect = (float)VXGI_WIDTH / (float)VXGI_HEIGHT;
    float fov_scale = 0.62f; /* tan(fov/2) */

    for (int32_t py = 0; py < VXGI_HEIGHT; py++) {
        float ndc_y = 1.0f - 2.0f * (((float)py + 0.5f) / (float)VXGI_HEIGHT);
        for (int32_t px = 0; px < VXGI_WIDTH; px++) {
            float ndc_x = 2.0f * (((float)px + 0.5f) / (float)VXGI_WIDTH) - 1.0f;
            Vec3 rd = v3_norm(v3_add(
                forward,
                v3_add(v3_scale(right, ndc_x * aspect * fov_scale),
                       v3_scale(up, ndc_y * fov_scale))
            ));

            RayHit hit = scene_intersect(scene, cam_pos, rd, 0.01f, 50.0f);
            GBufferPixel *gp = &gbuf[py * VXGI_WIDTH + px];
            if (hit.hit) {
                const Material *m = &scene->mats[scene->tris[hit.tri_idx].mat_id];
                Vec3 alb;
                float rough;
                scene_eval_material(m, hit.pos, &alb, &rough);
                gp->pos = hit.pos;
                gp->normal = hit.normal;
                gp->albedo = alb;
                gp->emissive = m->emissive;
                gp->roughness = rough;
                gp->metallic = m->metallic;
                gp->depth = hit.t;
                gp->valid = 1;
            } else {
                gp->valid = 0;
                gp->depth = 50.0f;
            }
        }
    }
}
