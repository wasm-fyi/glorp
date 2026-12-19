#include "vxgi.h"

/* Fast deterministic log2 approximation for continuous mip level selection */
static inline float fast_log2f(float x) {
    if (x <= 1.0f) return 0.0f;
    return logf(x) * 1.4426950408889634f;
}

/* Trilinear sample of a single 3D voxel grid using Relaxed-SIMD FMA interpolation */
static v128_t sample_grid_trilinear(const Vec4 *grid, int32_t res, Vec3 uvw) {
    float fx = uvw.x * (float)res - 0.5f;
    float fy = uvw.y * (float)res - 0.5f;
    float fz = uvw.z * (float)res - 0.5f;

    int32_t x0 = (int32_t)floorf(fx);
    int32_t y0 = (int32_t)floorf(fy);
    int32_t z0 = (int32_t)floorf(fz);
    float tx = fx - (float)x0;
    float ty = fy - (float)y0;
    float tz = fz - (float)z0;

    int32_t x1 = x0 + 1;
    int32_t y1 = y0 + 1;
    int32_t z1 = z0 + 1;

    if (x0 < 0) x0 = 0; else if (x0 >= res) x0 = res - 1;
    if (y0 < 0) y0 = 0; else if (y0 >= res) y0 = res - 1;
    if (z0 < 0) z0 = 0; else if (z0 >= res) z0 = res - 1;
    if (x1 < 0) x1 = 0; else if (x1 >= res) x1 = res - 1;
    if (y1 < 0) y1 = 0; else if (y1 >= res) y1 = res - 1;
    if (z1 < 0) z1 = 0; else if (z1 >= res) z1 = res - 1;

    v128_t c000 = v4_load(&grid[vidx3(x0, y0, z0, res)]);
    v128_t c100 = v4_load(&grid[vidx3(x1, y0, z0, res)]);
    v128_t c010 = v4_load(&grid[vidx3(x0, y1, z0, res)]);
    v128_t c110 = v4_load(&grid[vidx3(x1, y1, z0, res)]);
    v128_t c001 = v4_load(&grid[vidx3(x0, y0, z1, res)]);
    v128_t c101 = v4_load(&grid[vidx3(x1, y0, z1, res)]);
    v128_t c011 = v4_load(&grid[vidx3(x0, y1, z1, res)]);
    v128_t c111 = v4_load(&grid[vidx3(x1, y1, z1, res)]);

    v128_t c00 = vxgi_lerp_relaxed(c000, c100, tx);
    v128_t c10 = vxgi_lerp_relaxed(c010, c110, tx);
    v128_t c01 = vxgi_lerp_relaxed(c001, c101, tx);
    v128_t c11 = vxgi_lerp_relaxed(c011, c111, tx);

    v128_t c0 = vxgi_lerp_relaxed(c00, c10, ty);
    v128_t c1 = vxgi_lerp_relaxed(c01, c11, ty);
    return vxgi_lerp_relaxed(c0, c1, tz);
}

/* Anisotropic directional mip lookup in a single clipmap cascade */
static v128_t sample_level_aniso(const ClipmapLevel *lv, Vec3 uvw, Vec3 dir, float mip) {
    int32_t fx = dir.x >= 0.0f ? 0 : 1;
    int32_t fy = dir.y >= 0.0f ? 2 : 3;
    int32_t fz = dir.z >= 0.0f ? 4 : 5;
    float wx = dir.x * dir.x;
    float wy = dir.y * dir.y;
    float wz = dir.z * dir.z;

    float m = clampf(mip, 0.0f, 3.0f);
    int32_t m0 = (int32_t)floorf(m);
    int32_t m1 = m0 < 3 ? m0 + 1 : 3;
    float frac = m - (float)m0;

    v128_t s0, s1;
    if (m0 == 0) {
        s0 = sample_grid_trilinear(lv->base, VXGI_BASE_RES, uvw);
    } else {
        Vec4 *const *arr0 = (m0 == 1) ? lv->mip1 : (m0 == 2) ? lv->mip2 : lv->mip3;
        int32_t r0 = (m0 == 1) ? VXGI_MIP1_RES : (m0 == 2) ? VXGI_MIP2_RES : VXGI_MIP3_RES;
        v128_t vx = sample_grid_trilinear(arr0[fx], r0, uvw);
        v128_t vy = sample_grid_trilinear(arr0[fy], r0, uvw);
        v128_t vz = sample_grid_trilinear(arr0[fz], r0, uvw);
        s0 = wasm_f32x4_relaxed_madd(wasm_f32x4_splat(wx), vx,
             wasm_f32x4_relaxed_madd(wasm_f32x4_splat(wy), vy,
             wasm_f32x4_mul(wasm_f32x4_splat(wz), vz)));
    }

    if (m1 == m0 || frac < 1e-4f) return s0;

    Vec4 *const *arr1 = (m1 == 1) ? lv->mip1 : (m1 == 2) ? lv->mip2 : lv->mip3;
    int32_t r1 = (m1 == 1) ? VXGI_MIP1_RES : (m1 == 2) ? VXGI_MIP2_RES : VXGI_MIP3_RES;
    v128_t vx1 = sample_grid_trilinear(arr1[fx], r1, uvw);
    v128_t vy1 = sample_grid_trilinear(arr1[fy], r1, uvw);
    v128_t vz1 = sample_grid_trilinear(arr1[fz], r1, uvw);
    s1 = wasm_f32x4_relaxed_madd(wasm_f32x4_splat(wx), vx1,
         wasm_f32x4_relaxed_madd(wasm_f32x4_splat(wy), vy1,
         wasm_f32x4_mul(wasm_f32x4_splat(wz), vz1)));

    return vxgi_lerp_relaxed(s0, s1, frac);
}

/* Sample across the 3-cascade clipmap with smooth cascade selection */
static v128_t sample_clipmap(const VXGIClipmap *cm, Vec3 world_pos, Vec3 dir, float diameter) {
    for (int32_t c = 0; c < VXGI_CLIP_LEVELS; c++) {
        const ClipmapLevel *lv = &cm->levels[c];
        Vec3 rel = v3_sub(world_pos, lv->center);
        float inv_span = 0.5f / lv->half_extent;
        Vec3 uvw = v3(rel.x * inv_span + 0.5f,
                      rel.y * inv_span + 0.5f,
                      rel.z * inv_span + 0.5f);
        if (uvw.x >= 0.04f && uvw.x <= 0.96f &&
            uvw.y >= 0.04f && uvw.y <= 0.96f &&
            uvw.z >= 0.04f && uvw.z <= 0.96f) {
            float mip = fast_log2f(diameter / lv->voxel_size);
            if (mip <= 2.6f || c == VXGI_CLIP_LEVELS - 1) {
                return sample_level_aniso(lv, uvw, dir, mip);
            }
        }
    }
    return wasm_f32x4_splat(0.0f);
}

/* Tail-call recursive cone marcher through the anisotropic 3D voxel clipmap */
typedef struct {
    const VXGIClipmap *cm;
    Vec3 origin;
    Vec3 dir;
    float tan_half_angle;
    float max_dist;
    float step_scale;
    float min_diam;
} ConeParams;

static Vec4 cone_march_tail(const ConeParams *p, float t, int32_t step, v128_t accum);

__attribute__((noinline))
static Vec4 cone_march_advance(const ConeParams *p, float t, int32_t step, v128_t accum) {
    float diam = 2.0f * t * p->tan_half_angle;
    if (diam < p->min_diam) diam = p->min_diam;

    Vec3 sample_pos = v3_add(p->origin, v3_scale(p->dir, t));
    v128_t s = sample_clipmap(p->cm, sample_pos, p->dir, diam);

    /* Opacity correction for variable step size along cone */
    float step_len = diam * p->step_scale;
    float occ_corr = clampf(step_len / diam, 0.25f, 1.0f);
    v128_t corr_s = wasm_f32x4_mul(s, wasm_f32x4_splat(occ_corr));

    v128_t next_accum = vxgi_over_relaxed(accum, corr_s);
    float next_t = t + step_len;

    __attribute__((musttail))
    return cone_march_tail(p, next_t, step + 1, next_accum);
}

__attribute__((noinline))
static Vec4 cone_march_tail(const ConeParams *p, float t, int32_t step, v128_t accum) {
    float alpha = wasm_f32x4_extract_lane(accum, 3);
    if (alpha >= 0.96f || t >= p->max_dist || step >= 18) {
        Vec4 out;
        v4_store(&out, accum);
        return out;
    }

    __attribute__((musttail))
    return cone_march_advance(p, t, step, accum);
}

static Vec4 trace_cone(const VXGIClipmap *cm, Vec3 origin, Vec3 dir,
                       float tan_half_angle, float max_dist, float step_scale) {
    ConeParams params;
    params.cm = cm;
    params.origin = origin;
    params.dir = dir;
    params.tan_half_angle = tan_half_angle;
    params.max_dist = max_dist;
    params.step_scale = step_scale;
    params.min_diam = cm->levels[0].voxel_size;

    float start_t = cm->levels[0].voxel_size * 1.4f;
    return cone_march_tail(&params, start_t, 0, wasm_f32x4_splat(0.0f));
}

/* Frisvad orthonormal basis around surface normal */
static void make_basis(Vec3 n, Vec3 *t_out, Vec3 *b_out) {
    Vec3 up = fabsf(n.y) < 0.92f ? v3(0.0f, 1.0f, 0.0f) : v3(1.0f, 0.0f, 0.0f);
    Vec3 t = v3_norm(v3_cross(up, n));
    Vec3 b = v3_cross(n, t);
    *t_out = t;
    *b_out = b;
}

/* ACES filmic tone mapping */
static float aces_channel(float x) {
    float a = 2.51f;
    float b = 0.03f;
    float c = 2.43f;
    float d = 0.59f;
    float e = 0.14f;
    return clampf((x * (a * x + b)) / (x * (c * x + d) + e), 0.0f, 1.0f);
}

void vxgi_shade_frame(const Scene *scene, const VXGIClipmap *cm,
                      const GBufferPixel *gbuf, Vec3 cam_pos,
                      Vec3 *hdr_out, uint8_t *ldr_out) {
    /* 6 Crassin hemisphere diffuse cones (1 center + 5 sixty-degree ring) */
    static const float cone_dirs[6][3] = {
        {  0.000000f,  0.000000f, 1.000000f },
        {  0.866025f,  0.000000f, 0.500000f },
        {  0.267617f,  0.823639f, 0.500000f },
        { -0.700629f,  0.509037f, 0.500000f },
        { -0.700629f, -0.509037f, 0.500000f },
        {  0.267617f, -0.823639f, 0.500000f }
    };
    static const float cone_weights[6] = {
        0.25f, 0.15f, 0.15f, 0.15f, 0.15f, 0.15f
    };

    float base_vs = cm->levels[0].voxel_size;

    for (int32_t i = 0; i < VXGI_PIXELS; i++) {
        const GBufferPixel *gp = &gbuf[i];
        if (!gp->valid) {
            hdr_out[i] = v3(0.02f, 0.025f, 0.04f);
            ldr_out[i * 3 + 0] = 36;
            ldr_out[i * 3 + 1] = 40;
            ldr_out[i * 3 + 2] = 52;
            continue;
        }

        Vec3 V = v3_norm(v3_sub(cam_pos, gp->pos));
        Vec3 N = gp->normal;
        Vec3 T, B;
        make_basis(N, &T, &B);

        /* Offset cone origin along normal to prevent self-occlusion */
        Vec3 cone_orig = v3_add(gp->pos, v3_scale(N, base_vs * 1.25f));

        /* 1. Direct Cook-Torrance GGX + emissive */
        Vec3 direct = scene_direct_lighting(scene, gp->pos, N, V,
                                            gp->albedo, gp->roughness, gp->metallic);

        /* 2. Indirect diffuse GI via 6 hemisphere cones (60 deg aperture, tan(30)=0.577) */
        Vec3 diff_gi = v3(0.0f, 0.0f, 0.0f);
        float ao_accum = 0.0f;
        for (int32_t c = 0; c < 6; c++) {
            Vec3 cdir = v3_norm(v3_add(
                v3_add(v3_scale(T, cone_dirs[c][0]), v3_scale(B, cone_dirs[c][1])),
                v3_scale(N, cone_dirs[c][2])
            ));
            Vec4 res = trace_cone(cm, cone_orig, cdir, 0.57735f, 9.5f, 0.72f);
            float w = cone_weights[c];
            diff_gi = v3_add(diff_gi, v3_scale(v3(res.r, res.g, res.b), w));
            ao_accum += res.a * w;
        }
        float ao = clampf(1.0f - 0.65f * ao_accum, 0.15f, 1.0f);

        /* 3. Indirect specular GI via narrow roughness-dependent reflection cone */
        Vec3 R = v3_norm(v3_sub(v3_scale(N, 2.0f * v3_dot(N, V)), V));
        float spec_tan = clampf(gp->roughness * gp->roughness * 0.58f, 0.045f, 0.55f);
        Vec4 spec_res = trace_cone(cm, cone_orig, R, spec_tan, 10.5f, 0.62f);

        float ndotv = clampf(v3_dot(N, V), 0.0f, 1.0f);
        float fpow = 1.0f - ndotv;
        float f5 = fpow * fpow * fpow * fpow * fpow;
        Vec3 f0 = v3(
            0.04f * (1.0f - gp->metallic) + gp->albedo.x * gp->metallic,
            0.04f * (1.0f - gp->metallic) + gp->albedo.y * gp->metallic,
            0.04f * (1.0f - gp->metallic) + gp->albedo.z * gp->metallic
        );
        Vec3 fresnel = v3(
            f0.x + (1.0f - f0.x) * f5,
            f0.y + (1.0f - f0.y) * f5,
            f0.z + (1.0f - f0.z) * f5
        );

        /* 4. Soft cone-traced ambient shadow occlusion toward primary skylight */
        Vec3 to_sky = v3_sub(scene->lights[0].pos, gp->pos);
        float sky_dist = v3_len(to_sky);
        Vec3 sky_dir = v3_scale(to_sky, 1.0f / (sky_dist + 1e-5f));
        float soft_vis = 1.0f;
        if (v3_dot(N, sky_dir) > 0.05f) {
            Vec4 sh = trace_cone(cm, cone_orig, sky_dir, 0.16f, sky_dist - 0.35f, 0.65f);
            soft_vis = clampf(1.0f - 0.55f * sh.a, 0.25f, 1.0f);
        }

        Vec3 ind_diff = v3_scale(v3_mul(diff_gi, gp->albedo), (1.0f - gp->metallic) * 1.15f);
        Vec3 ind_spec = v3_mul(v3(spec_res.r, spec_res.g, spec_res.b), fresnel);
        Vec3 total = v3_add(gp->emissive,
                     v3_add(v3_scale(direct, soft_vis),
                            v3_scale(v3_add(ind_diff, ind_spec), ao)));

        hdr_out[i] = total;

        float tr = powf(aces_channel(total.x * 0.85f), 1.0f / 2.2f);
        float tg = powf(aces_channel(total.y * 0.85f), 1.0f / 2.2f);
        float tb = powf(aces_channel(total.z * 0.85f), 1.0f / 2.2f);
        ldr_out[i * 3 + 0] = (uint8_t)clampf(floorf(tr * 255.0f + 0.5f), 0.0f, 255.0f);
        ldr_out[i * 3 + 1] = (uint8_t)clampf(floorf(tg * 255.0f + 0.5f), 0.0f, 255.0f);
        ldr_out[i * 3 + 2] = (uint8_t)clampf(floorf(tb * 255.0f + 0.5f), 0.0f, 255.0f);
    }
}
