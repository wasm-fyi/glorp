#include "msm.h"
#include "glorp_shim.h"

static void hit_sphere(Vec3 ro, Vec3 rd, Vec3 c, float r, Vec3 alb, float *best_t, Vec3 *out_p, Vec3 *out_n, Vec3 *out_a) {
    Vec3 oc = sub3(ro, c);
    float b = dot3(oc, rd);
    float cval = dot3(oc, oc) - r * r;
    float disc = b * b - cval;
    if (disc <= 0.0f) return;
    float t = -b - sqrtf(disc);
    if (t > 1e-3f && t < *best_t) {
        *best_t = t;
        *out_p = add3(ro, mul3(rd, t));
        *out_n = norm3(sub3(*out_p, c));
        *out_a = alb;
    }
}

static void hit_aabb(Vec3 ro, Vec3 rd, Vec3 bmin, Vec3 bmax, Vec3 alb, float *best_t, Vec3 *out_p, Vec3 *out_n, Vec3 *out_a) {
    float tmin = 1e-3f;
    float tmax = *best_t;
    int hit_axis = -1;
    float hit_sign = 1.0f;

    float r_o[3] = {ro.x, ro.y, ro.z};
    float r_d[3] = {rd.x, rd.y, rd.z};
    float mn[3] = {bmin.x, bmin.y, bmin.z};
    float mx[3] = {bmax.x, bmax.y, bmax.z};

    for (int a = 0; a < 3; a++) {
        if (fabsf(r_d[a]) < 1e-8f) {
            if (r_o[a] < mn[a] || r_o[a] > mx[a]) return;
        } else {
            float inv = 1.0f / r_d[a];
            float t0 = (mn[a] - r_o[a]) * inv;
            float t1 = (mx[a] - r_o[a]) * inv;
            float sgn = -1.0f;
            if (t0 > t1) {
                float tmp = t0; t0 = t1; t1 = tmp;
                sgn = 1.0f;
            }
            if (t0 > tmin) {
                tmin = t0;
                hit_axis = a;
                hit_sign = sgn;
            }
            if (t1 < tmax) tmax = t1;
            if (tmin > tmax) return;
        }
    }

    if (hit_axis >= 0 && tmin < *best_t) {
        *best_t = tmin;
        *out_p = add3(ro, mul3(rd, tmin));
        Vec3 n = {0.0f, 0.0f, 0.0f};
        if (hit_axis == 0) n.x = hit_sign;
        else if (hit_axis == 1) n.y = hit_sign;
        else n.z = hit_sign;
        *out_n = n;
        *out_a = alb;
    }
}

float scene_depth_at_ray(Vec3 ro, Vec3 rd, Vec3 *out_pos, Vec3 *out_norm, Vec3 *out_albedo) {
    float best_t = 100.0f;
    Vec3 p = {0, 0, 0}, n = {0, 1, 0}, alb = {0, 0, 0};

    // Ground plane y = 0
    if (fabsf(rd.y) > 1e-6f) {
        float tg = -ro.y / rd.y;
        if (tg > 1e-3f && tg < best_t) {
            best_t = tg;
            p = add3(ro, mul3(rd, tg));
            n = (Vec3){0.0f, rd.y < 0.0f ? 1.0f : -1.0f, 0.0f};
            int cx = (int)floorf(p.x * 1.5f);
            int cz = (int)floorf(p.z * 1.5f);
            float chk = ((cx + cz) & 1) ? 0.65f : 0.52f;
            alb = (Vec3){chk, chk * 0.98f, chk * 0.94f};
        }
    }

    // Courtyard pillars & overhead arch lintel
    hit_aabb(ro, rd, (Vec3){-2.2f, 0.0f, -1.6f}, (Vec3){-1.5f, 3.0f, -0.9f}, (Vec3){0.76f, 0.72f, 0.68f}, &best_t, &p, &n, &alb);
    hit_aabb(ro, rd, (Vec3){ 1.5f, 0.0f, -1.6f}, (Vec3){ 2.2f, 3.0f, -0.9f}, (Vec3){0.76f, 0.72f, 0.68f}, &best_t, &p, &n, &alb);
    hit_aabb(ro, rd, (Vec3){-2.4f, 2.7f, -1.7f}, (Vec3){ 2.4f, 3.4f, -0.8f}, (Vec3){0.72f, 0.68f, 0.62f}, &best_t, &p, &n, &alb);

    // Pedestal & spheres casting penumbra onto courtyard
    hit_aabb(ro, rd, (Vec3){-0.6f, 0.0f, 0.9f}, (Vec3){0.6f, 0.8f, 2.1f}, (Vec3){0.60f, 0.62f, 0.66f}, &best_t, &p, &n, &alb);
    hit_sphere(ro, rd, (Vec3){0.0f, 1.55f, 1.5f}, 0.75f, (Vec3){0.85f, 0.36f, 0.28f}, &best_t, &p, &n, &alb);
    hit_sphere(ro, rd, (Vec3){-1.3f, 1.9f, 0.2f}, 0.55f, (Vec3){0.30f, 0.68f, 0.82f}, &best_t, &p, &n, &alb);
    hit_sphere(ro, rd, (Vec3){ 1.4f, 1.2f, 0.4f}, 0.60f, (Vec3){0.88f, 0.74f, 0.32f}, &best_t, &p, &n, &alb);

    if (out_pos) *out_pos = p;
    if (out_norm) *out_norm = n;
    if (out_albedo) *out_albedo = alb;
    return best_t;
}

static void filter_moments_separable(const Moment4 *src, Moment4 *dst, int size) {
    Moment4 *tmp = (Moment4 *)glorp_malloc(sizeof(Moment4) * (size_t)size * (size_t)size);
    const v128_t w0 = wasm_f32x4_splat(1.0f / 16.0f);
    const v128_t w1 = wasm_f32x4_splat(4.0f / 16.0f);
    const v128_t w2 = wasm_f32x4_splat(6.0f / 16.0f);

    // Horizontal 5-tap pass
    for (int y = 0; y < size; y++) {
        for (int x = 0; x < size; x++) {
            int xm2 = x - 2 < 0 ? 0 : x - 2;
            int xm1 = x - 1 < 0 ? 0 : x - 1;
            int xp1 = x + 1 >= size ? size - 1 : x + 1;
            int xp2 = x + 2 >= size ? size - 1 : x + 2;

            v128_t acc = wasm_f32x4_mul(wasm_v128_load(src[y * size + xm2].b), w0);
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(src[y * size + xm1].b), w1));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(src[y * size + x].b), w2));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(src[y * size + xp1].b), w1));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(src[y * size + xp2].b), w0));
            wasm_v128_store(tmp[y * size + x].b, acc);
        }
    }

    // Vertical 5-tap pass
    for (int y = 0; y < size; y++) {
        int ym2 = y - 2 < 0 ? 0 : y - 2;
        int ym1 = y - 1 < 0 ? 0 : y - 1;
        int yp1 = y + 1 >= size ? size - 1 : y + 1;
        int yp2 = y + 2 >= size ? size - 1 : y + 2;
        for (int x = 0; x < size; x++) {
            v128_t acc = wasm_f32x4_mul(wasm_v128_load(tmp[ym2 * size + x].b), w0);
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(tmp[ym1 * size + x].b), w1));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(tmp[y * size + x].b), w2));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(tmp[yp1 * size + x].b), w1));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(tmp[yp2 * size + x].b), w0));
            wasm_v128_store(dst[y * size + x].b, acc);
        }
    }

    glorp_free(tmp);
}

static void downsample_mip(const Moment4 *src, int src_size, Moment4 *dst) {
    int dst_size = src_size / 2;
    const v128_t quarter = wasm_f32x4_splat(0.25f);
    for (int y = 0; y < dst_size; y++) {
        for (int x = 0; x < dst_size; x++) {
            int sx = x * 2;
            int sy = y * 2;
            v128_t m00 = wasm_v128_load(src[sy * src_size + sx].b);
            v128_t m10 = wasm_v128_load(src[sy * src_size + sx + 1].b);
            v128_t m01 = wasm_v128_load(src[(sy + 1) * src_size + sx].b);
            v128_t m11 = wasm_v128_load(src[(sy + 1) * src_size + sx + 1].b);
            v128_t sum = wasm_f32x4_add(wasm_f32x4_add(m00, m10), wasm_f32x4_add(m01, m11));
            wasm_v128_store(dst[y * dst_size + x].b, wasm_f32x4_mul(sum, quarter));
        }
    }
}

MomentShadowMap build_and_filter_msm(void) {
    MomentShadowMap msm;
    msm.light_pos = (Vec3){4.5f, 8.5f, 4.2f};
    msm.light_dir = norm3(sub3((Vec3){0.0f, 0.8f, 0.0f}, msm.light_pos));
    msm.light_right = norm3(cross3(msm.light_dir, (Vec3){0.0f, 1.0f, 0.0f}));
    msm.light_up = cross3(msm.light_right, msm.light_dir);
    msm.ortho_half = 5.2f;
    msm.z_near = 1.0f;
    msm.z_far = 18.0f;

    Moment4 *raw = (Moment4 *)glorp_malloc(sizeof(Moment4) * SM_SIZE * SM_SIZE);
    msm.mip0 = (Moment4 *)glorp_malloc(sizeof(Moment4) * SM_SIZE * SM_SIZE);
    msm.mip1 = (Moment4 *)glorp_malloc(sizeof(Moment4) * (SM_SIZE / 2) * (SM_SIZE / 2));
    msm.mip2 = (Moment4 *)glorp_malloc(sizeof(Moment4) * (SM_SIZE / 4) * (SM_SIZE / 4));

    float inv_depth_range = 1.0f / (msm.z_far - msm.z_near);

    for (int y = 0; y < SM_SIZE; y++) {
        float v = (2.0f * ((float)y + 0.5f) / (float)SM_SIZE - 1.0f) * msm.ortho_half;
        for (int x = 0; x < SM_SIZE; x++) {
            float u = (2.0f * ((float)x + 0.5f) / (float)SM_SIZE - 1.0f) * msm.ortho_half;
            Vec3 ro = add3(msm.light_pos, add3(mul3(msm.light_right, u), mul3(msm.light_up, v)));
            float t = scene_depth_at_ray(ro, msm.light_dir, NULL, NULL, NULL);
            float z = clampf((t - msm.z_near) * inv_depth_range, 0.0f, 1.0f);
            float z2 = z * z;
            float z3 = z2 * z;
            float z4 = z2 * z2;
            raw[y * SM_SIZE + x] = (Moment4){{z, z2, z3, z4}};
        }
    }

    filter_moments_separable(raw, msm.mip0, SM_SIZE);
    downsample_mip(msm.mip0, SM_SIZE, msm.mip1);
    downsample_mip(msm.mip1, SM_SIZE / 2, msm.mip2);

    glorp_free(raw);
    return msm;
}

static Moment4 sample_bilinear_simd(const Moment4 *tex, int size, float u, float v) {
    float fx = clampf(u * (float)size - 0.5f, 0.0f, (float)(size - 1));
    float fy = clampf(v * (float)size - 0.5f, 0.0f, (float)(size - 1));
    int x0 = (int)fx;
    int y0 = (int)fy;
    int x1 = x0 + 1 < size ? x0 + 1 : size - 1;
    int y1 = y0 + 1 < size ? y0 + 1 : size - 1;
    float tx = fx - (float)x0;
    float ty = fy - (float)y0;

    v128_t c00 = wasm_v128_load(tex[y0 * size + x0].b);
    v128_t c10 = wasm_v128_load(tex[y0 * size + x1].b);
    v128_t c01 = wasm_v128_load(tex[y1 * size + x0].b);
    v128_t c11 = wasm_v128_load(tex[y1 * size + x1].b);

    v128_t vtx = wasm_f32x4_splat(tx);
    v128_t vty = wasm_f32x4_splat(ty);
    v128_t r0 = wasm_f32x4_add(c00, wasm_f32x4_mul(wasm_f32x4_sub(c10, c00), vtx));
    v128_t r1 = wasm_f32x4_add(c01, wasm_f32x4_mul(wasm_f32x4_sub(c11, c01), vtx));
    v128_t res = wasm_f32x4_add(r0, wasm_f32x4_mul(wasm_f32x4_sub(r1, r0), vty));

    Moment4 out;
    wasm_v128_store(out.b, res);
    return out;
}

Moment4 sample_msm_trilinear(const MomentShadowMap *msm, float u, float v, float mip_lod) {
    float lod = clampf(mip_lod, 0.0f, 2.0f);
    if (lod <= 1.0f) {
        Moment4 a = sample_bilinear_simd(msm->mip0, SM_SIZE, u, v);
        Moment4 b = sample_bilinear_simd(msm->mip1, SM_SIZE / 2, u, v);
        v128_t va = wasm_v128_load(a.b);
        v128_t vb = wasm_v128_load(b.b);
        v128_t vt = wasm_f32x4_splat(lod);
        Moment4 out;
        wasm_v128_store(out.b, wasm_f32x4_add(va, wasm_f32x4_mul(wasm_f32x4_sub(vb, va), vt)));
        return out;
    } else {
        Moment4 a = sample_bilinear_simd(msm->mip1, SM_SIZE / 2, u, v);
        Moment4 b = sample_bilinear_simd(msm->mip2, SM_SIZE / 4, u, v);
        v128_t va = wasm_v128_load(a.b);
        v128_t vb = wasm_v128_load(b.b);
        v128_t vt = wasm_f32x4_splat(lod - 1.0f);
        Moment4 out;
        wasm_v128_store(out.b, wasm_f32x4_add(va, wasm_f32x4_mul(wasm_f32x4_sub(vb, va), vt)));
        return out;
    }
}
