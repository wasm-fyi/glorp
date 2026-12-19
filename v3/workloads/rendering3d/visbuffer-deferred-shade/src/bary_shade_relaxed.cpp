#include "visbuf.hpp"
#include <math.h>
#include <wasm_simd128.h>

struct BaryDerivs {
    Vec3 lambda;
    Vec3 ddx;
    Vec3 ddy;
};

/*
 * Analytical perspective-correct barycentric coordinates & exact screen-space derivatives
 * following Burns & Hunt (2013) "The Visibility Buffer: A Cache-Friendly Approach to Deferred Shading":
 * Given clip-space triangle vertices c0, c1, c2 and pixel NDC (ndc_x, ndc_y),
 * solve homogeneous 3x3 edge matrix directly and apply quotient rule for d(lambda)/d(ndc).
 */
static BaryDerivs compute_bary_and_derivs(const Vec4 &c0, const Vec4 &c1, const Vec4 &c2,
                                          float ndc_x, float ndc_y, float inv_w_px, float inv_h_px) {
    /* 3x3 adjugate / cross-product rows in clip-space (x, y, w) */
    float inv_w0 = 1.0f / c0.w;
    float inv_w1 = 1.0f / c1.w;
    float inv_w2 = 1.0f / c2.w;

    Vec2 p0 = { c0.x * inv_w0, c0.y * inv_w0 };
    Vec2 p1 = { c1.x * inv_w1, c1.y * inv_w1 };
    Vec2 p2 = { c2.x * inv_w2, c2.y * inv_w2 };

    float det = (p1.x - p0.x) * (p2.y - p0.y) - (p1.y - p0.y) * (p2.x - p0.x);
    float inv_det = (fabsf(det) > 1e-12f) ? (1.0f / det) : 0.0f;

    /* Screen-space linear barycentric partials wrt NDC (x, y) */
    float d0_dx = (p1.y - p2.y) * inv_det;
    float d0_dy = (p2.x - p1.x) * inv_det;
    float d1_dx = (p2.y - p0.y) * inv_det;
    float d1_dy = (p0.x - p2.x) * inv_det;
    float d2_dx = (p0.y - p1.y) * inv_det;
    float d2_dy = (p1.x - p0.x) * inv_det;

    float l0_scr = ((ndc_x - p1.x) * (p1.y - p2.y) - (ndc_y - p1.y) * (p1.x - p2.x)) * inv_det;
    float l1_scr = ((ndc_x - p2.x) * (p2.y - p0.y) - (ndc_y - p2.y) * (p2.x - p0.x)) * inv_det;
    float l2_scr = 1.0f - l0_scr - l1_scr;

    /* Perspective interpolation: lambda_i = (l_i_scr * inv_w_i) / sum(l_j_scr * inv_w_j) */
    float n0 = l0_scr * inv_w0;
    float n1 = l1_scr * inv_w1;
    float n2 = l2_scr * inv_w2;
    float denom = n0 + n1 + n2;
    float inv_denom = (fabsf(denom) > 1e-12f) ? (1.0f / denom) : 0.0f;

    float b0 = n0 * inv_denom;
    float b1 = n1 * inv_denom;
    float b2 = n2 * inv_denom;

    /* Quotient rule for exact d(b_i)/d(pixel_x) and d(b_i)/d(pixel_y) */
    float dn0_dx = d0_dx * inv_w0, dn1_dx = d1_dx * inv_w1, dn2_dx = d2_dx * inv_w2;
    float dn0_dy = d0_dy * inv_w0, dn1_dy = d1_dy * inv_w1, dn2_dy = d2_dy * inv_w2;
    float dden_dx = dn0_dx + dn1_dx + dn2_dx;
    float dden_dy = dn0_dy + dn1_dy + dn2_dy;

    /* NDC step per pixel = (2.0 / width, -2.0 / height) */
    float ndc_sx = 2.0f * inv_w_px;
    float ndc_sy = -2.0f * inv_h_px;

    BaryDerivs res;
    res.lambda = { b0, b1, b2 };
    res.ddx.x = (dn0_dx - b0 * dden_dx) * inv_denom * ndc_sx;
    res.ddx.y = (dn1_dx - b1 * dden_dx) * inv_denom * ndc_sx;
    res.ddx.z = (dn2_dx - b2 * dden_dx) * inv_denom * ndc_sx;
    res.ddy.x = (dn0_dy - b0 * dden_dy) * inv_denom * ndc_sy;
    res.ddy.y = (dn1_dy - b1 * dden_dy) * inv_denom * ndc_sy;
    res.ddy.z = (dn2_dy - b2 * dden_dy) * inv_denom * ndc_sy;
    return res;
}

static Vec3 sample_mip_bilinear(const uint8_t *tex, uint32_t dim, float u, float v) {
    float fu = u - floorf(u);
    float fv = v - floorf(v);
    float sx = fu * (float)dim - 0.5f;
    float sy = fv * (float)dim - 0.5f;
    if (sx < 0.0f) sx += (float)dim;
    if (sy < 0.0f) sy += (float)dim;
    int ix = (int)sx;
    int iy = (int)sy;
    float fx = sx - (float)ix;
    float fy = sy - (float)iy;
    uint32_t mask = dim - 1u;
    uint32_t x0 = (uint32_t)ix & mask, x1 = (uint32_t)(ix + 1) & mask;
    uint32_t y0 = (uint32_t)iy & mask, y1 = (uint32_t)(iy + 1) & mask;

    auto load4 = [&](uint32_t x, uint32_t y) -> v128_t {
        const uint8_t *p = tex + (y * dim + x) * 4u;
        return wasm_f32x4_make((float)p[0], (float)p[1], (float)p[2], 255.0f);
    };

    v128_t c00 = load4(x0, y0), c10 = load4(x1, y0);
    v128_t c01 = load4(x0, y1), c11 = load4(x1, y1);
    v128_t vfx = wasm_f32x4_splat(fx);
    v128_t vfy = wasm_f32x4_splat(fy);

    v128_t top = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(c10, c00), vfx, c00);
    v128_t bot = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(c11, c01), vfx, c01);
    v128_t res = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(bot, top), vfy, top);

    const float inv255 = 1.0f / 255.0f;
    return {
        wasm_f32x4_extract_lane(res, 0) * inv255,
        wasm_f32x4_extract_lane(res, 1) * inv255,
        wasm_f32x4_extract_lane(res, 2) * inv255
    };
}

uint64_t shade_visbuffer_analytical(const SceneData *sc, const uint32_t *vis_buf, int width, int height,
                                    uint64_t &out_shaded_pixels, uint64_t &out_mip_accum) {
    uint64_t digest = glorp_fnv1a64_init();
    out_shaded_pixels = 0;
    out_mip_accum = 0;

    float inv_w = 1.0f / (float)width;
    float inv_h = 1.0f / (float)height;
    const uint32_t dims[4] = { 128u, 64u, 32u, 16u };

    Vec3 cam_pos = { 0.0f, 2.65f, 5.2f };
    Vec3 light_dir = { 0.48f, 0.78f, 0.40f };
    float ll = sqrtf(light_dir.x * light_dir.x + light_dir.y * light_dir.y + light_dir.z * light_dir.z);
    light_dir.x /= ll; light_dir.y /= ll; light_dir.z /= ll;

    for (int py = 0; py < height; py++) {
        float ndc_y = 1.0f - 2.0f * ((float)py + 0.5f) * inv_h;
        for (int px = 0; px < width; px++) {
            uint32_t vis = vis_buf[py * width + px];
            if ((vis & 0x80000000u) == 0u) {
                /* Sky gradient */
                float t = 0.5f * (ndc_y + 1.0f);
                uint32_t r = (uint32_t)((0.20f + 0.25f * t) * 255.0f);
                uint32_t g = (uint32_t)((0.35f + 0.30f * t) * 255.0f);
                uint32_t b = (uint32_t)((0.55f + 0.35f * t) * 255.0f);
                digest = glorp_fnv1a64_u64(digest, (r << 16) | (g << 8) | b);
                continue;
            }

            out_shaded_pixels++;
            uint32_t inst_id, ml_id, tri_id;
            unpack_vis_id(vis, inst_id, ml_id, tri_id);

            const MeshletInfo &ml = sc->meshlets[ml_id];
            uint32_t base_v = inst_id * sc->inst_vert_stride;

            uint8_t li0 = sc->meshlet_triangles[ml.triangle_offset + tri_id * 3u + 0u];
            uint8_t li1 = sc->meshlet_triangles[ml.triangle_offset + tri_id * 3u + 1u];
            uint8_t li2 = sc->meshlet_triangles[ml.triangle_offset + tri_id * 3u + 2u];

            uint32_t vi0 = sc->meshlet_vertices[ml.vertex_offset + li0];
            uint32_t vi1 = sc->meshlet_vertices[ml.vertex_offset + li1];
            uint32_t vi2 = sc->meshlet_vertices[ml.vertex_offset + li2];

            const Vec4 &c0 = sc->clip_positions[base_v + vi0];
            const Vec4 &c1 = sc->clip_positions[base_v + vi1];
            const Vec4 &c2 = sc->clip_positions[base_v + vi2];

            float ndc_x = 2.0f * ((float)px + 0.5f) * inv_w - 1.0f;
            BaryDerivs bd = compute_bary_and_derivs(c0, c1, c2, ndc_x, ndc_y, inv_w, inv_h);

            const Vertex &vx0 = sc->vertices[vi0];
            const Vertex &vx1 = sc->vertices[vi1];
            const Vertex &vx2 = sc->vertices[vi2];

            /* Interpolated UV + exact analytical screen-space texture gradients dUV/dx, dUV/dy */
            float u = bd.lambda.x * vx0.u + bd.lambda.y * vx1.u + bd.lambda.z * vx2.u;
            float v = bd.lambda.x * vx0.v + bd.lambda.y * vx1.v + bd.lambda.z * vx2.v;

            float dudx = bd.ddx.x * vx0.u + bd.ddx.y * vx1.u + bd.ddx.z * vx2.u;
            float dvdx = bd.ddx.x * vx0.v + bd.ddx.y * vx1.v + bd.ddx.z * vx2.v;
            float dudy = bd.ddy.x * vx0.u + bd.ddy.y * vx1.u + bd.ddy.z * vx2.u;
            float dvdy = bd.ddy.x * vx0.v + bd.ddy.y * vx1.v + bd.ddy.z * vx2.v;

            float rx2 = (dudx * dudx + dvdx * dvdx) * (128.0f * 128.0f);
            float ry2 = (dudy * dudy + dvdy * dvdy) * (128.0f * 128.0f);
            float rho2 = rx2 > ry2 ? rx2 : ry2;
            if (rho2 < 1.0f) rho2 = 1.0f;
            float lod = 0.5f * logf(rho2) / logf(2.0f);
            if (lod < 0.0f) lod = 0.0f;
            if (lod > 2.999f) lod = 2.999f;

            uint32_t m0 = (uint32_t)lod;
            uint32_t m1 = m0 + 1u;
            float m_frac = lod - (float)m0;
            out_mip_accum += (uint64_t)(lod * 256.0f);

            uint32_t mat_id = sc->instances[inst_id].material_id;
            Vec3 a0 = sample_mip_bilinear(sc->tex_mips[mat_id][m0], dims[m0], u, v);
            Vec3 a1 = sample_mip_bilinear(sc->tex_mips[mat_id][m1], dims[m1], u, v);
            v128_t va0 = wasm_f32x4_make(a0.x, a0.y, a0.z, 0.0f);
            v128_t va1 = wasm_f32x4_make(a1.x, a1.y, a1.z, 0.0f);
            v128_t albedo = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(va1, va0), wasm_f32x4_splat(m_frac), va0);

            /* Interpolate world pos & normal for PBR Blinn-GGX lighting */
            const Vec3 &wp0 = sc->world_positions[base_v + vi0];
            const Vec3 &wp1 = sc->world_positions[base_v + vi1];
            const Vec3 &wp2 = sc->world_positions[base_v + vi2];
            Vec3 wp = {
                bd.lambda.x * wp0.x + bd.lambda.y * wp1.x + bd.lambda.z * wp2.x,
                bd.lambda.x * wp0.y + bd.lambda.y * wp1.y + bd.lambda.z * wp2.y,
                bd.lambda.x * wp0.z + bd.lambda.y * wp1.z + bd.lambda.z * wp2.z
            };

            const Vec3 &wn0 = sc->world_normals[base_v + vi0];
            const Vec3 &wn1 = sc->world_normals[base_v + vi1];
            const Vec3 &wn2 = sc->world_normals[base_v + vi2];
            Vec3 wn = {
                bd.lambda.x * wn0.x + bd.lambda.y * wn1.x + bd.lambda.z * wn2.x,
                bd.lambda.x * wn0.y + bd.lambda.y * wn1.y + bd.lambda.z * wn2.y,
                bd.lambda.x * wn0.z + bd.lambda.y * wn1.z + bd.lambda.z * wn2.z
            };
            float wnl = sqrtf(wn.x * wn.x + wn.y * wn.y + wn.z * wn.z);
            if (wnl > 1e-6f) { wn.x /= wnl; wn.y /= wnl; wn.z /= wnl; }

            Vec3 vd = { cam_pos.x - wp.x, cam_pos.y - wp.y, cam_pos.z - wp.z };
            float vdl = sqrtf(vd.x * vd.x + vd.y * vd.y + vd.z * vd.z);
            if (vdl > 1e-6f) { vd.x /= vdl; vd.y /= vdl; vd.z /= vdl; }

            Vec3 hvec = { light_dir.x + vd.x, light_dir.y + vd.y, light_dir.z + vd.z };
            float hl = sqrtf(hvec.x * hvec.x + hvec.y * hvec.y + hvec.z * hvec.z);
            if (hl > 1e-6f) { hvec.x /= hl; hvec.y /= hl; hvec.z /= hl; }

            float ndl = wn.x * light_dir.x + wn.y * light_dir.y + wn.z * light_dir.z;
            if (ndl < 0.0f) ndl = 0.0f;
            float ndh = wn.x * hvec.x + wn.y * hvec.y + wn.z * hvec.z;
            if (ndh < 0.0f) ndh = 0.0f;
            float spec = powf(ndh, mat_id == 3u ? 12.0f : 48.0f) * (mat_id == 3u ? 0.12f : 0.45f);

            float diff_term = 0.18f + 0.85f * ndl;
            v128_t lit = wasm_f32x4_relaxed_madd(albedo, wasm_f32x4_splat(diff_term), wasm_f32x4_splat(spec));
            v128_t clamped = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(lit, wasm_f32x4_splat(0.0f)), wasm_f32x4_splat(1.0f));

            uint32_t qr = (uint32_t)(wasm_f32x4_extract_lane(clamped, 0) * 255.0f + 0.5f);
            uint32_t qg = (uint32_t)(wasm_f32x4_extract_lane(clamped, 1) * 255.0f + 0.5f);
            uint32_t qb = (uint32_t)(wasm_f32x4_extract_lane(clamped, 2) * 255.0f + 0.5f);
            uint32_t packed = (qr << 16) | (qg << 8) | qb;
            digest = glorp_fnv1a64_u64(digest, packed ^ ((uint64_t)m0 << 24));
        }
    }

    return digest;
}
