#include "vxgi.h"
#include "glorp_shim.h"
#include <string.h>

static const int32_t BASE_COUNT = VXGI_BASE_RES * VXGI_BASE_RES * VXGI_BASE_RES;
static const int32_t MIP1_COUNT = VXGI_MIP1_RES * VXGI_MIP1_RES * VXGI_MIP1_RES;
static const int32_t MIP2_COUNT = VXGI_MIP2_RES * VXGI_MIP2_RES * VXGI_MIP2_RES;
static const int32_t MIP3_COUNT = VXGI_MIP3_RES * VXGI_MIP3_RES * VXGI_MIP3_RES;

bool clipmap_alloc(VXGIClipmap *cm) {
    for (int32_t c = 0; c < VXGI_CLIP_LEVELS; c++) {
        ClipmapLevel *lv = &cm->levels[c];
        lv->base = (Vec4 *)glorp_malloc((size_t)BASE_COUNT * sizeof(Vec4));
        lv->base_weight = (float *)glorp_malloc((size_t)BASE_COUNT * sizeof(float));
        if (!lv->base || !lv->base_weight) return false;
        for (int32_t f = 0; f < VXGI_FACES; f++) {
            lv->mip1[f] = (Vec4 *)glorp_malloc((size_t)MIP1_COUNT * sizeof(Vec4));
            lv->mip2[f] = (Vec4 *)glorp_malloc((size_t)MIP2_COUNT * sizeof(Vec4));
            lv->mip3[f] = (Vec4 *)glorp_malloc((size_t)MIP3_COUNT * sizeof(Vec4));
            if (!lv->mip1[f] || !lv->mip2[f] || !lv->mip3[f]) return false;
        }
    }
    return true;
}

static void clipmap_clear_level(ClipmapLevel *lv) {
    memset(lv->base, 0, (size_t)BASE_COUNT * sizeof(Vec4));
    memset(lv->base_weight, 0, (size_t)BASE_COUNT * sizeof(float));
    for (int32_t f = 0; f < VXGI_FACES; f++) {
        memset(lv->mip1[f], 0, (size_t)MIP1_COUNT * sizeof(Vec4));
        memset(lv->mip2[f], 0, (size_t)MIP2_COUNT * sizeof(Vec4));
        memset(lv->mip3[f], 0, (size_t)MIP3_COUNT * sizeof(Vec4));
    }
}

/* Closest point on triangle to point p for conservative voxel intersection */
static Vec3 closest_pt_tri(Vec3 p, Vec3 a, Vec3 b, Vec3 c) {
    Vec3 ab = v3_sub(b, a);
    Vec3 ac = v3_sub(c, a);
    Vec3 ap = v3_sub(p, a);
    float d1 = v3_dot(ab, ap);
    float d2 = v3_dot(ac, ap);
    if (d1 <= 0.0f && d2 <= 0.0f) return a;

    Vec3 bp = v3_sub(p, b);
    float d3 = v3_dot(ab, bp);
    float d4 = v3_dot(ac, bp);
    if (d3 >= 0.0f && d4 <= d3) return b;

    float vc = d1 * d4 - d3 * d2;
    if (vc <= 0.0f && d1 >= 0.0f && d3 <= 0.0f) {
        float v = d1 / (d1 - d3);
        return v3_add(a, v3_scale(ab, v));
    }

    Vec3 cp = v3_sub(p, c);
    float d5 = v3_dot(ab, cp);
    float d6 = v3_dot(ac, cp);
    if (d6 >= 0.0f && d5 <= d6) return c;

    float vb = d5 * d2 - d1 * d6;
    if (vb <= 0.0f && d2 >= 0.0f && d6 <= 0.0f) {
        float w = d2 / (d2 - d6);
        return v3_add(a, v3_scale(ac, w));
    }

    float va = d3 * d6 - d5 * d4;
    if (va <= 0.0f && (d4 - d3) >= 0.0f && (d5 - d6) >= 0.0f) {
        float w = (d4 - d3) / ((d4 - d3) + (d5 - d6));
        return v3_add(b, v3_scale(v3_sub(c, b), w));
    }

    float denom = 1.0f / (va + vb + vc + 1e-8f);
    float v = vb * denom;
    float w = vc * denom;
    return v3_add(a, v3_add(v3_scale(ab, v), v3_scale(ac, w)));
}

/* Conservative voxelization + direct radiance/emissive injection into base grid */
static void voxelize_level(ClipmapLevel *lv, const Scene *scene) {
    Vec3 origin = v3_sub(lv->center, v3(lv->half_extent, lv->half_extent, lv->half_extent));
    float inv_vs = 1.0f / lv->voxel_size;
    float half_vs = 0.5f * lv->voxel_size;
    float touch_r2 = (half_vs * 1.45f) * (half_vs * 1.45f);

    for (int32_t ti = 0; ti < scene->tri_count; ti++) {
        const Triangle *tri = &scene->tris[ti];
        const Material *mat = &scene->mats[tri->mat_id];

        int32_t x0 = (int32_t)floorf((tri->bounds.mn.x - origin.x) * inv_vs);
        int32_t y0 = (int32_t)floorf((tri->bounds.mn.y - origin.y) * inv_vs);
        int32_t z0 = (int32_t)floorf((tri->bounds.mn.z - origin.z) * inv_vs);
        int32_t x1 = (int32_t)floorf((tri->bounds.mx.x - origin.x) * inv_vs);
        int32_t y1 = (int32_t)floorf((tri->bounds.mx.y - origin.y) * inv_vs);
        int32_t z1 = (int32_t)floorf((tri->bounds.mx.z - origin.z) * inv_vs);

        if (x1 < 0 || y1 < 0 || z1 < 0 ||
            x0 >= VXGI_BASE_RES || y0 >= VXGI_BASE_RES || z0 >= VXGI_BASE_RES) {
            continue;
        }
        if (x0 < 0) x0 = 0;
        if (y0 < 0) y0 = 0;
        if (z0 < 0) z0 = 0;
        if (x1 >= VXGI_BASE_RES) x1 = VXGI_BASE_RES - 1;
        if (y1 >= VXGI_BASE_RES) y1 = VXGI_BASE_RES - 1;
        if (z1 >= VXGI_BASE_RES) z1 = VXGI_BASE_RES - 1;

        for (int32_t vz = z0; vz <= z1; vz++) {
            float cz = origin.z + ((float)vz + 0.5f) * lv->voxel_size;
            for (int32_t vy = y0; vy <= y1; vy++) {
                float cy = origin.y + ((float)vy + 0.5f) * lv->voxel_size;
                for (int32_t vx = x0; vx <= x1; vx++) {
                    float cx = origin.x + ((float)vx + 0.5f) * lv->voxel_size;
                    Vec3 vc = v3(cx, cy, cz);
                    Vec3 cp = closest_pt_tri(vc, tri->v0, tri->v1, tri->v2);
                    Vec3 d = v3_sub(cp, vc);
                    if (v3_dot(d, d) > touch_r2) continue;

                    /* Evaluate surface radiance at closest point on triangle */
                    Vec3 alb;
                    float rough;
                    scene_eval_material(mat, cp, &alb, &rough);
                    Vec3 direct = scene_direct_lighting(scene, cp, tri->normal, tri->normal,
                                                        alb, rough, mat->metallic);
                    Vec3 rad = v3_add(mat->emissive, direct);
                    /* Inject soft ambient bounce seed for secondary energy */
                    rad = v3_add(rad, v3_scale(alb, 0.04f));

                    int32_t idx = vidx3(vx, vy, vz, VXGI_BASE_RES);
                    v128_t prev = v4_load(&lv->base[idx]);
                    v128_t addv = wasm_f32x4_make(rad.x, rad.y, rad.z, 1.0f);
                    v4_store(&lv->base[idx], wasm_f32x4_add(prev, addv));
                    lv->base_weight[idx] += 1.0f;
                }
            }
        }
    }

    /* Normalize accumulated voxels with Relaxed-SIMD reciprocal scaling */
    v128_t vmax = wasm_f32x4_make(24.0f, 24.0f, 24.0f, 1.0f);
    v128_t vzero = wasm_f32x4_splat(0.0f);
    for (int32_t i = 0; i < BASE_COUNT; i++) {
        float w = lv->base_weight[i];
        if (w > 0.0f) {
            v128_t inv_w = wasm_f32x4_splat(1.0f / w);
            v128_t val = wasm_f32x4_mul(v4_load(&lv->base[i]), inv_w);
            val = wasm_f32x4_relaxed_max(val, vzero);
            val = wasm_f32x4_relaxed_min(val, vmax);
            v4_store(&lv->base[i], val);
        }
    }
}

/* Crassin Anisotropic 6-Face Mipmap Downsample:
 * Composites 2x2x2 child block front-to-back along each cardinal direction (+X,-X,+Y,-Y,+Z,-Z)
 * using Wasm 3.0 Relaxed-SIMD FMA over-operator, then averages the 4 parallel rays. */
static void filter_aniso_from_base(const Vec4 *src, int32_t src_res,
                                   Vec4 *dst[VXGI_FACES], int32_t dst_res) {
    v128_t quarter = wasm_f32x4_splat(0.25f);
    for (int32_t z = 0; z < dst_res; z++) {
        int32_t sz = z * 2;
        for (int32_t y = 0; y < dst_res; y++) {
            int32_t sy = y * 2;
            for (int32_t x = 0; x < dst_res; x++) {
                int32_t sx = x * 2;
                v128_t c000 = v4_load(&src[vidx3(sx,     sy,     sz,     src_res)]);
                v128_t c100 = v4_load(&src[vidx3(sx + 1, sy,     sz,     src_res)]);
                v128_t c010 = v4_load(&src[vidx3(sx,     sy + 1, sz,     src_res)]);
                v128_t c110 = v4_load(&src[vidx3(sx + 1, sy + 1, sz,     src_res)]);
                v128_t c001 = v4_load(&src[vidx3(sx,     sy,     sz + 1, src_res)]);
                v128_t c101 = v4_load(&src[vidx3(sx + 1, sy,     sz + 1, src_res)]);
                v128_t c011 = v4_load(&src[vidx3(sx,     sy + 1, sz + 1, src_res)]);
                v128_t c111 = v4_load(&src[vidx3(sx + 1, sy + 1, sz + 1, src_res)]);

                int32_t di = vidx3(x, y, z, dst_res);

                /* Face 0 (+X): ray travels +X, front = x0, back = x1 */
                v128_t px = wasm_f32x4_add(
                    wasm_f32x4_add(vxgi_over_relaxed(c000, c100), vxgi_over_relaxed(c010, c110)),
                    wasm_f32x4_add(vxgi_over_relaxed(c001, c101), vxgi_over_relaxed(c011, c111))
                );
                v4_store(&dst[0][di], wasm_f32x4_mul(px, quarter));

                /* Face 1 (-X): ray travels -X, front = x1, back = x0 */
                v128_t nx = wasm_f32x4_add(
                    wasm_f32x4_add(vxgi_over_relaxed(c100, c000), vxgi_over_relaxed(c110, c010)),
                    wasm_f32x4_add(vxgi_over_relaxed(c101, c001), vxgi_over_relaxed(c111, c011))
                );
                v4_store(&dst[1][di], wasm_f32x4_mul(nx, quarter));

                /* Face 2 (+Y): front = y0, back = y1 */
                v128_t py = wasm_f32x4_add(
                    wasm_f32x4_add(vxgi_over_relaxed(c000, c010), vxgi_over_relaxed(c100, c110)),
                    wasm_f32x4_add(vxgi_over_relaxed(c001, c011), vxgi_over_relaxed(c101, c111))
                );
                v4_store(&dst[2][di], wasm_f32x4_mul(py, quarter));

                /* Face 3 (-Y): front = y1, back = y0 */
                v128_t ny = wasm_f32x4_add(
                    wasm_f32x4_add(vxgi_over_relaxed(c010, c000), vxgi_over_relaxed(c110, c100)),
                    wasm_f32x4_add(vxgi_over_relaxed(c011, c001), vxgi_over_relaxed(c111, c101))
                );
                v4_store(&dst[3][di], wasm_f32x4_mul(ny, quarter));

                /* Face 4 (+Z): front = z0, back = z1 */
                v128_t pz = wasm_f32x4_add(
                    wasm_f32x4_add(vxgi_over_relaxed(c000, c001), vxgi_over_relaxed(c100, c101)),
                    wasm_f32x4_add(vxgi_over_relaxed(c010, c011), vxgi_over_relaxed(c110, c111))
                );
                v4_store(&dst[4][di], wasm_f32x4_mul(pz, quarter));

                /* Face 5 (-Z): front = z1, back = z0 */
                v128_t nz = wasm_f32x4_add(
                    wasm_f32x4_add(vxgi_over_relaxed(c001, c000), vxgi_over_relaxed(c101, c100)),
                    wasm_f32x4_add(vxgi_over_relaxed(c011, c010), vxgi_over_relaxed(c111, c110))
                );
                v4_store(&dst[5][di], wasm_f32x4_mul(nz, quarter));
            }
        }
    }
}

static void filter_aniso_mip_to_mip(Vec4 *src[VXGI_FACES], int32_t src_res,
                                    Vec4 *dst[VXGI_FACES], int32_t dst_res) {
    v128_t quarter = wasm_f32x4_splat(0.25f);
    for (int32_t f = 0; f < VXGI_FACES; f++) {
        const Vec4 *sf = src[f];
        Vec4 *df = dst[f];
        for (int32_t z = 0; z < dst_res; z++) {
            int32_t sz = z * 2;
            for (int32_t y = 0; y < dst_res; y++) {
                int32_t sy = y * 2;
                for (int32_t x = 0; x < dst_res; x++) {
                    int32_t sx = x * 2;
                    v128_t c000 = v4_load(&sf[vidx3(sx,     sy,     sz,     src_res)]);
                    v128_t c100 = v4_load(&sf[vidx3(sx + 1, sy,     sz,     src_res)]);
                    v128_t c010 = v4_load(&sf[vidx3(sx,     sy + 1, sz,     src_res)]);
                    v128_t c110 = v4_load(&sf[vidx3(sx + 1, sy + 1, sz,     src_res)]);
                    v128_t c001 = v4_load(&sf[vidx3(sx,     sy,     sz + 1, src_res)]);
                    v128_t c101 = v4_load(&sf[vidx3(sx + 1, sy,     sz + 1, src_res)]);
                    v128_t c011 = v4_load(&sf[vidx3(sx,     sy + 1, sz + 1, src_res)]);
                    v128_t c111 = v4_load(&sf[vidx3(sx + 1, sy + 1, sz + 1, src_res)]);

                    v128_t sum;
                    switch (f) {
                        case 0:
                            sum = wasm_f32x4_add(
                                wasm_f32x4_add(vxgi_over_relaxed(c000, c100), vxgi_over_relaxed(c010, c110)),
                                wasm_f32x4_add(vxgi_over_relaxed(c001, c101), vxgi_over_relaxed(c011, c111)));
                            break;
                        case 1:
                            sum = wasm_f32x4_add(
                                wasm_f32x4_add(vxgi_over_relaxed(c100, c000), vxgi_over_relaxed(c110, c010)),
                                wasm_f32x4_add(vxgi_over_relaxed(c101, c001), vxgi_over_relaxed(c111, c011)));
                            break;
                        case 2:
                            sum = wasm_f32x4_add(
                                wasm_f32x4_add(vxgi_over_relaxed(c000, c010), vxgi_over_relaxed(c100, c110)),
                                wasm_f32x4_add(vxgi_over_relaxed(c001, c011), vxgi_over_relaxed(c101, c111)));
                            break;
                        case 3:
                            sum = wasm_f32x4_add(
                                wasm_f32x4_add(vxgi_over_relaxed(c010, c000), vxgi_over_relaxed(c110, c100)),
                                wasm_f32x4_add(vxgi_over_relaxed(c011, c001), vxgi_over_relaxed(c111, c101)));
                            break;
                        case 4:
                            sum = wasm_f32x4_add(
                                wasm_f32x4_add(vxgi_over_relaxed(c000, c001), vxgi_over_relaxed(c100, c101)),
                                wasm_f32x4_add(vxgi_over_relaxed(c010, c011), vxgi_over_relaxed(c110, c111)));
                            break;
                        default:
                            sum = wasm_f32x4_add(
                                wasm_f32x4_add(vxgi_over_relaxed(c001, c000), vxgi_over_relaxed(c101, c100)),
                                wasm_f32x4_add(vxgi_over_relaxed(c011, c010), vxgi_over_relaxed(c111, c110)));
                            break;
                    }
                    v4_store(&df[vidx3(x, y, z, dst_res)], wasm_f32x4_mul(sum, quarter));
                }
            }
        }
    }
}

void clipmap_voxelize_and_filter(VXGIClipmap *cm, const Scene *scene, Vec3 focus_center) {
    /* 3 nested clipmap cascades: half-extents 2.4m (fine), 4.8m (room), 9.6m (coarse) */
    const float extents[VXGI_CLIP_LEVELS] = { 2.4f, 4.8f, 9.6f };
    for (int32_t c = 0; c < VXGI_CLIP_LEVELS; c++) {
        ClipmapLevel *lv = &cm->levels[c];
        lv->center = focus_center;
        lv->half_extent = extents[c];
        lv->voxel_size = (2.0f * extents[c]) / (float)VXGI_BASE_RES;
        clipmap_clear_level(lv);
        voxelize_level(lv, scene);
        filter_aniso_from_base(lv->base, VXGI_BASE_RES, lv->mip1, VXGI_MIP1_RES);
        filter_aniso_mip_to_mip(lv->mip1, VXGI_MIP1_RES, lv->mip2, VXGI_MIP2_RES);
        filter_aniso_mip_to_mip(lv->mip2, VXGI_MIP2_RES, lv->mip3, VXGI_MIP3_RES);
    }
}

uint64_t clipmap_energy_digest(const VXGIClipmap *cm) {
    uint64_t h = glorp_fnv1a64_init();
    for (int32_t c = 0; c < VXGI_CLIP_LEVELS; c++) {
        const ClipmapLevel *lv = &cm->levels[c];
        for (int32_t f = 0; f < VXGI_FACES; f++) {
            for (int32_t i = 0; i < MIP3_COUNT; i++) {
                Vec4 v = lv->mip3[f][i];
                int32_t qr = (int32_t)floorf(v.r * 256.0f + 0.5f);
                int32_t qg = (int32_t)floorf(v.g * 256.0f + 0.5f);
                int32_t qb = (int32_t)floorf(v.b * 256.0f + 0.5f);
                int32_t qa = (int32_t)floorf(v.a * 256.0f + 0.5f);
                uint64_t packed = ((uint64_t)(uint16_t)qr)
                                | ((uint64_t)(uint16_t)qg << 16)
                                | ((uint64_t)(uint16_t)qb << 32)
                                | ((uint64_t)(uint16_t)qa << 48);
                h = glorp_fnv1a64_u64(h, packed);
            }
        }
    }
    return h;
}
