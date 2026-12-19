#include "tracer_relaxed.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>
#include <string.h>

namespace bvh8 {

static inline float exp_byte_to_f32(uint8_t e) {
    uint32_t bits = (uint32_t)e << 23;
    float f;
    memcpy(&f, &bits, 4);
    return f;
}

// Convert 4 low uint8 lanes of a v128 to f32x4
static inline v128_t u8x4_lo_to_f32x4(v128_t v) {
    v128_t u16 = wasm_u16x8_extend_low_u8x16(v);
    v128_t u32 = wasm_u32x4_extend_low_u16x8(u16);
    return wasm_f32x4_convert_u32x4(u32);
}

// Convert bytes 4..7 (high half of low 8 bytes) of a v128 to f32x4
static inline v128_t u8x4_mid_to_f32x4(v128_t v) {
    v128_t u16 = wasm_u16x8_extend_low_u8x16(v);
    v128_t u32 = wasm_u32x4_extend_high_u16x8(u16);
    return wasm_f32x4_convert_u32x4(u32);
}

// Convert bytes 8..11 of a v128 to f32x4
static inline v128_t u8x4_hi0_to_f32x4(v128_t v) {
    v128_t u16 = wasm_u16x8_extend_high_u8x16(v);
    v128_t u32 = wasm_u32x4_extend_low_u16x8(u16);
    return wasm_f32x4_convert_u32x4(u32);
}

// Convert bytes 12..15 of a v128 to f32x4
static inline v128_t u8x4_hi1_to_f32x4(v128_t v) {
    v128_t u16 = wasm_u16x8_extend_high_u8x16(v);
    v128_t u32 = wasm_u32x4_extend_high_u16x8(u16);
    return wasm_f32x4_convert_u32x4(u32);
}

// Pack 8 lo bytes + 8 hi bytes into one v128_t
static inline v128_t load_axis_pair(const uint8_t lo8[8], const uint8_t hi8[8]) {
    uint64_t a, b;
    memcpy(&a, lo8, 8);
    memcpy(&b, hi8, 8);
    return wasm_i64x2_make((int64_t)a, (int64_t)b);
}

// Build relaxed-swizzle permutation vector that:
//  - reorders child slots by (s ^ octant) into near-to-far octant order
//  - selects lo (0..7) or hi (8..15) based on ray direction sign for this axis
static inline v128_t make_axis_swizzle(uint8_t octant, bool neg_dir) {
    uint8_t idx[16];
    uint8_t near_base = neg_dir ? 8u : 0u;
    uint8_t far_base  = neg_dir ? 0u : 8u;
    for (uint8_t s = 0; s < 8; ++s) {
        uint8_t slot = s ^ octant;
        idx[s]     = (uint8_t)(near_base + slot);
        idx[s + 8] = (uint8_t)(far_base  + slot);
    }
    return wasm_v128_load(idx);
}

// Test all 8 quantized child AABBs simultaneously in octant order using relaxed-SIMD.
// Returns 8-bit hit mask in octant-permuted order and writes near hit distances `t_out[8]`.
static inline uint32_t intersect_cwbvh8_node_relaxed(
    const CompressedBVH8Node& node,
    const Ray& ray,
    v128_t swiz_x, v128_t swiz_y, v128_t swiz_z,
    float t_out[8]
) {
    // Adjusted ray parameters in node's quantized grid space:
    // world_bound = p + q * 2^(e - 127)
    // t = (p - orig) * inv_dir + q * (2^(e - 127) * inv_dir)
    float sx = exp_byte_to_f32(node.ex) * ray.inv_dir.x;
    float sy = exp_byte_to_f32(node.ey) * ray.inv_dir.y;
    float sz = exp_byte_to_f32(node.ez) * ray.inv_dir.z;

    float ox = (node.px - ray.orig.x) * ray.inv_dir.x;
    float oy = (node.py - ray.orig.y) * ray.inv_dir.y;
    float oz = (node.pz - ray.orig.z) * ray.inv_dir.z;

    v128_t vsx = wasm_f32x4_splat(sx);
    v128_t vsy = wasm_f32x4_splat(sy);
    v128_t vsz = wasm_f32x4_splat(sz);
    v128_t vox = wasm_f32x4_splat(ox);
    v128_t voy = wasm_f32x4_splat(oy);
    v128_t voz = wasm_f32x4_splat(oz);

    // Load & permute all 8 children (near in bytes 0..7, far in bytes 8..15) via relaxed swizzle
    v128_t px = wasm_i8x16_relaxed_swizzle(load_axis_pair(node.qlox, node.qhix), swiz_x);
    v128_t py = wasm_i8x16_relaxed_swizzle(load_axis_pair(node.qloy, node.qhiy), swiz_y);
    v128_t pz = wasm_i8x16_relaxed_swizzle(load_axis_pair(node.qloz, node.qhiz), swiz_z);

    v128_t vtmin = wasm_f32x4_splat(ray.tmin);
    v128_t vtmax = wasm_f32x4_splat(ray.tmax);

    // Group 0: octant-ordered children 0..3
    v128_t tx0_0 = wasm_f32x4_relaxed_madd(u8x4_lo_to_f32x4(px), vsx, vox);
    v128_t tx1_0 = wasm_f32x4_relaxed_madd(u8x4_hi0_to_f32x4(px), vsx, vox);
    v128_t ty0_0 = wasm_f32x4_relaxed_madd(u8x4_lo_to_f32x4(py), vsy, voy);
    v128_t ty1_0 = wasm_f32x4_relaxed_madd(u8x4_hi0_to_f32x4(py), vsy, voy);
    v128_t tz0_0 = wasm_f32x4_relaxed_madd(u8x4_lo_to_f32x4(pz), vsz, voz);
    v128_t tz1_0 = wasm_f32x4_relaxed_madd(u8x4_hi0_to_f32x4(pz), vsz, voz);

    v128_t tnear_0 = wasm_f32x4_relaxed_max(vtmin,
        wasm_f32x4_relaxed_max(tx0_0, wasm_f32x4_relaxed_max(ty0_0, tz0_0)));
    v128_t tfar_0  = wasm_f32x4_relaxed_min(vtmax,
        wasm_f32x4_relaxed_min(tx1_0, wasm_f32x4_relaxed_min(ty1_0, tz1_0)));

    v128_t hit_0 = wasm_f32x4_le(tnear_0, tfar_0);

    // Group 1: octant-ordered children 4..7
    v128_t tx0_1 = wasm_f32x4_relaxed_madd(u8x4_mid_to_f32x4(px), vsx, vox);
    v128_t tx1_1 = wasm_f32x4_relaxed_madd(u8x4_hi1_to_f32x4(px), vsx, vox);
    v128_t ty0_1 = wasm_f32x4_relaxed_madd(u8x4_mid_to_f32x4(py), vsy, voy);
    v128_t ty1_1 = wasm_f32x4_relaxed_madd(u8x4_hi1_to_f32x4(py), vsy, voy);
    v128_t tz0_1 = wasm_f32x4_relaxed_madd(u8x4_mid_to_f32x4(pz), vsz, voz);
    v128_t tz1_1 = wasm_f32x4_relaxed_madd(u8x4_hi1_to_f32x4(pz), vsz, voz);

    v128_t tnear_1 = wasm_f32x4_relaxed_max(vtmin,
        wasm_f32x4_relaxed_max(tx0_1, wasm_f32x4_relaxed_max(ty0_1, tz0_1)));
    v128_t tfar_1  = wasm_f32x4_relaxed_min(vtmax,
        wasm_f32x4_relaxed_min(tx1_1, wasm_f32x4_relaxed_min(ty1_1, tz1_1)));

    v128_t hit_1 = wasm_f32x4_le(tnear_1, tfar_1);

    wasm_v128_store(&t_out[0], tnear_0);
    wasm_v128_store(&t_out[4], tnear_1);

    uint32_t m0 = (uint32_t)wasm_i32x4_bitmask(hit_0);
    uint32_t m1 = (uint32_t)wasm_i32x4_bitmask(hit_1);
    return m0 | (m1 << 4);
}

// 4-wide relaxed-SIMD Möller-Trumbore triangle packet intersection
static inline bool intersect_tri_packet4_relaxed(
    const TriPacket4& pkt,
    const Ray& ray,
    Hit* best_hit,
    bool any_hit
) {
    v128_t ox = wasm_f32x4_splat(ray.orig.x);
    v128_t oy = wasm_f32x4_splat(ray.orig.y);
    v128_t oz = wasm_f32x4_splat(ray.orig.z);

    v128_t dx = wasm_f32x4_splat(ray.dir.x);
    v128_t dy = wasm_f32x4_splat(ray.dir.y);
    v128_t dz = wasm_f32x4_splat(ray.dir.z);

    v128_t e1x = wasm_v128_load(pkt.e1x);
    v128_t e1y = wasm_v128_load(pkt.e1y);
    v128_t e1z = wasm_v128_load(pkt.e1z);

    v128_t e2x = wasm_v128_load(pkt.e2x);
    v128_t e2y = wasm_v128_load(pkt.e2y);
    v128_t e2z = wasm_v128_load(pkt.e2z);

    // pvec = cross(dir, e2) using relaxed FMA/NMADD
    v128_t px = wasm_f32x4_relaxed_nmadd(dz, e2y, wasm_f32x4_mul(dy, e2z));
    v128_t py = wasm_f32x4_relaxed_nmadd(dx, e2z, wasm_f32x4_mul(dz, e2x));
    v128_t pz = wasm_f32x4_relaxed_nmadd(dy, e2x, wasm_f32x4_mul(dx, e2y));

    // det = dot(e1, pvec)
    v128_t det = wasm_f32x4_relaxed_madd(e1z, pz,
                 wasm_f32x4_relaxed_madd(e1y, py, wasm_f32x4_mul(e1x, px)));

    v128_t eps = wasm_f32x4_splat(1e-8f);
    v128_t valid_det = wasm_f32x4_gt(wasm_f32x4_abs(det), eps);
    if (!wasm_v128_any_true(valid_det)) return false;

    // Safe reciprocal (substitute 1.0 for near-zero det lanes so no Inf/NaN enters relaxed ops)
    v128_t safe_det = wasm_i32x4_relaxed_laneselect(det, wasm_f32x4_splat(1.0f), valid_det);
    v128_t inv_det = wasm_f32x4_div(wasm_f32x4_splat(1.0f), safe_det);

    // tvec = orig - v0
    v128_t tx = wasm_f32x4_sub(ox, wasm_v128_load(pkt.v0x));
    v128_t ty = wasm_f32x4_sub(oy, wasm_v128_load(pkt.v0y));
    v128_t tz = wasm_f32x4_sub(oz, wasm_v128_load(pkt.v0z));

    // u = dot(tvec, pvec) * inv_det
    v128_t u = wasm_f32x4_mul(
        wasm_f32x4_relaxed_madd(tz, pz, wasm_f32x4_relaxed_madd(ty, py, wasm_f32x4_mul(tx, px))),
        inv_det);

    v128_t zero = wasm_f32x4_splat(0.0f);
    v128_t one  = wasm_f32x4_splat(1.0f);
    v128_t mask = wasm_v128_and(valid_det, wasm_v128_and(wasm_f32x4_ge(u, zero), wasm_f32x4_le(u, one)));
    if (!wasm_v128_any_true(mask)) return false;

    // qvec = cross(tvec, e1)
    v128_t qx = wasm_f32x4_relaxed_nmadd(tz, e1y, wasm_f32x4_mul(ty, e1z));
    v128_t qy = wasm_f32x4_relaxed_nmadd(tx, e1z, wasm_f32x4_mul(tz, e1x));
    v128_t qz = wasm_f32x4_relaxed_nmadd(ty, e1x, wasm_f32x4_mul(tx, e1y));

    // v = dot(dir, qvec) * inv_det
    v128_t v = wasm_f32x4_mul(
        wasm_f32x4_relaxed_madd(dz, qz, wasm_f32x4_relaxed_madd(dy, qy, wasm_f32x4_mul(dx, qx))),
        inv_det);

    mask = wasm_v128_and(mask, wasm_v128_and(wasm_f32x4_ge(v, zero), wasm_f32x4_le(wasm_f32x4_add(u, v), one)));
    if (!wasm_v128_any_true(mask)) return false;

    // t = dot(e2, qvec) * inv_det
    v128_t t = wasm_f32x4_mul(
        wasm_f32x4_relaxed_madd(e2z, qz, wasm_f32x4_relaxed_madd(e2y, qy, wasm_f32x4_mul(e2x, qx))),
        inv_det);

    v128_t cur_tmax = wasm_f32x4_splat(best_hit->t);
    mask = wasm_v128_and(mask, wasm_v128_and(wasm_f32x4_ge(t, wasm_f32x4_splat(ray.tmin)), wasm_f32x4_lt(t, cur_tmax)));

    uint32_t bits = (uint32_t)wasm_i32x4_bitmask(mask);
    if (!bits) return false;

    float ts[4], us[4], vs[4];
    wasm_v128_store(ts, t);
    wasm_v128_store(us, u);
    wasm_v128_store(vs, v);

    bool found = false;
    for (uint32_t lane = 0; lane < pkt.count; ++lane) {
        if ((bits & (1u << lane)) && ts[lane] < best_hit->t) {
            best_hit->t = ts[lane];
            best_hit->u = us[lane];
            best_hit->v = vs[lane];
            best_hit->tri_id = pkt.tri_id[lane];
            found = true;
            if (any_hit) return true;
        }
    }
    return found;
}

struct StackItem {
    uint32_t node_idx;
    float t_near;
};

static bool trace_cwbvh8(const CWBVH8& bvh, Ray ray, Hit* hit, bool any_hit, TraceTelemetry* tel) {
    tel->rays_cast++;
    hit->t = ray.tmax;
    hit->u = 0.0f;
    hit->v = 0.0f;
    hit->tri_id = 0xFFFFFFFFu;

    v128_t swiz_x = make_axis_swizzle(ray.octant, ray.dir.x < 0.0f);
    v128_t swiz_y = make_axis_swizzle(ray.octant, ray.dir.y < 0.0f);
    v128_t swiz_z = make_axis_swizzle(ray.octant, ray.dir.z < 0.0f);

    StackItem stack[64];
    int sp = 0;
    stack[sp++] = {0u, ray.tmin};

    bool hit_any = false;
    while (sp > 0) {
        StackItem item = stack[--sp];
        if (item.t_near > ray.tmax) continue;

        const CompressedBVH8Node& node = bvh.nodes[item.node_idx];
        tel->node_visits++;
        tel->box8_tests++;

        float t_near[8];
        uint32_t hit_mask = intersect_cwbvh8_node_relaxed(node, ray, swiz_x, swiz_y, swiz_z, t_near);
        if (!hit_mask) continue;

        // First test all hit leaf slots immediately (tightens ray.tmax before pushing internal children!)
        for (uint32_t perm_i = 0; perm_i < 8; ++perm_i) {
            if (!(hit_mask & (1u << perm_i))) continue;
            uint32_t slot = perm_i ^ ray.octant;
            uint8_t meta = node.meta[slot];
            if ((meta & 0xC0u) == 0x40u) {
                if (t_near[perm_i] <= ray.tmax) {
                    tel->tri_packet_tests++;
                    uint32_t pkt_idx = node.tri_base + (uint32_t)(meta & 0x3Fu);
                    if (intersect_tri_packet4_relaxed(bvh.packets[pkt_idx], ray, hit, any_hit)) {
                        hit_any = true;
                        ray.tmax = hit->t;
                        if (any_hit) return true;
                    }
                }
            }
        }

        // Push hit internal children in reverse octant order (so nearest octant is popped first!)
        for (int perm_i = 7; perm_i >= 0; --perm_i) {
            if (!(hit_mask & (1u << perm_i))) continue;
            uint32_t slot = (uint32_t)perm_i ^ ray.octant;
            uint8_t meta = node.meta[slot];
            if ((meta & 0x80u) != 0u && t_near[perm_i] <= ray.tmax) {
                if (sp < 64) {
                    stack[sp++] = {node.child_base + (uint32_t)(meta & 0x7Fu), t_near[perm_i]};
                }
            }
        }
    }
    return hit_any;
}

static Vec3 eval_sky(const Vec3& dir) {
    float t = clampf(dir.y * 0.5f + 0.5f, 0.0f, 1.0f);
    Vec3 horizon(0.76f, 0.82f, 0.90f);
    Vec3 zenith(0.14f, 0.28f, 0.54f);
    Vec3 sky = horizon * (1.0f - t) + zenith * t;
    Vec3 sun_dir = normalize(Vec3(0.55f, 0.72f, 0.42f));
    float s = fmax_safe(0.0f, dot(dir, sun_dir));
    float sun_glow = s * s * s * s * s * s * s * s;
    return sky * 0.65f + Vec3(1.8f, 1.5f, 1.1f) * sun_glow;
}

static Vec3 shade_ray(const Scene& scene, const CWBVH8& bvh, const Ray& primary_ray,
                      Rng& rng, TraceTelemetry* tel) {
    Vec3 throughput(1.0f, 1.0f, 1.0f);
    Vec3 radiance(0.0f, 0.0f, 0.0f);
    Ray ray = primary_ray;

    const Vec3 key_light_pos(1.4f, 3.65f, 0.8f);
    const Vec3 key_light_col(16.0f, 14.5f, 12.2f);
    const Vec3 fill_light_pos(-2.8f, 2.9f, 2.2f);
    const Vec3 fill_light_col(5.5f, 7.0f, 9.8f);

    for (int bounce = 0; bounce < 3; ++bounce) {
        Hit hit;
        if (!trace_cwbvh8(bvh, ray, &hit, false, tel)) {
            radiance += throughput * eval_sky(ray.dir);
            break;
        }
        if (bounce == 0) tel->primary_hits++;

        const Triangle& tri = scene.tris[hit.tri_id];
        const Material& mat = scene.materials[tri.mat_id];

        float w = 1.0f - hit.u - hit.v;
        Vec3 pos = ray.orig + ray.dir * hit.t;
        Vec3 n = normalize(tri.n0 * w + tri.n1 * hit.u + tri.n2 * hit.v);
        if (dot(n, ray.dir) > 0.0f) n = -n;

        if (mat.type == MAT_EMISSIVE) {
            radiance += throughput * mat.emission;
            break;
        }

        // Procedural subtle checkerboard modulation on floor
        Vec3 albedo = mat.albedo;
        if (tri.mat_id == 0) {
            int cx = (int)floorf(pos.x * 1.25f);
            int cz = (int)floorf(pos.z * 1.25f);
            if (((cx + cz) & 1) != 0) albedo *= 0.72f;
        }

        // Direct lighting with soft-jittered shadow rays (key + fill light)
        auto eval_direct = [&](const Vec3& lpos, const Vec3& lcol, float jitter_r) {
            Vec3 jitter((rng.next_f32() - 0.5f) * jitter_r, 0.0f, (rng.next_f32() - 0.5f) * jitter_r);
            Vec3 to_l = (lpos + jitter) - pos;
            float dist2 = dot(to_l, to_l);
            float dist = sqrtf(dist2);
            Vec3 ldir = to_l * (1.0f / dist);
            float ndotl = dot(n, ldir);
            if (ndotl <= 1e-4f) return Vec3(0.0f);

            Ray sray = make_ray(pos + n * 1e-3f, ldir, 1e-3f, dist - 2e-3f);
            Hit sh;
            if (trace_cwbvh8(bvh, sray, &sh, true, tel)) {
                tel->shadow_hits++;
                return Vec3(0.0f);
            }

            Vec3 vdir = -ray.dir;
            Vec3 h = normalize(ldir + vdir);
            float ndoth = fmax_safe(0.0f, dot(n, h));
            float spec_pow = (mat.type == MAT_METAL) ? 48.0f : (mat.type == MAT_COATED ? 32.0f : 8.0f);
            float spec = powf(ndoth, spec_pow) * (mat.type == MAT_DIFFUSE ? 0.08f : 0.45f);
            float atten = 1.0f / (1.0f + 0.14f * dist2);
            Vec3 brdf = albedo * (ndotl * 0.318309886f) + Vec3(spec);
            return brdf * lcol * atten;
        };

        radiance += throughput * eval_direct(key_light_pos, key_light_col, 0.55f);
        if (bounce == 0) {
            radiance += throughput * eval_direct(fill_light_pos, fill_light_col, 0.35f);
        }

        // Next bounce direction
        if (mat.type == MAT_METAL) {
            Vec3 refl = reflect(ray.dir, n);
            Vec3 rough_dir = normalize(refl + cosine_hemisphere(rng.next_f32(), rng.next_f32(), n) * mat.roughness);
            if (dot(rough_dir, n) <= 0.0f) rough_dir = refl;
            throughput = throughput * albedo * 0.88f;
            ray = make_ray(pos + n * 1e-3f, rough_dir);
        } else if (mat.type == MAT_COATED) {
            float cos_i = clampf(dot(-ray.dir, n), 0.0f, 1.0f);
            float f0 = 0.05f;
            float fresnel = f0 + (1.0f - f0) * powf(1.0f - cos_i, 5.0f);
            if (rng.next_f32() < fresnel + 0.18f) {
                Vec3 refl = normalize(reflect(ray.dir, n) +
                    cosine_hemisphere(rng.next_f32(), rng.next_f32(), n) * (mat.roughness * 0.4f));
                throughput = throughput * (0.35f + 0.65f * fresnel);
                ray = make_ray(pos + n * 1e-3f, refl);
            } else {
                Vec3 diff_dir = cosine_hemisphere(rng.next_f32(), rng.next_f32(), n);
                throughput = throughput * albedo * 0.82f;
                ray = make_ray(pos + n * 1e-3f, diff_dir);
            }
        } else {
            // Diffuse hemisphere bounce / AO
            Vec3 diff_dir = cosine_hemisphere(rng.next_f32(), rng.next_f32(), n);
            throughput = throughput * albedo * 0.78f;
            ray = make_ray(pos + n * 1e-3f, diff_dir);
        }
    }
    return radiance;
}

static inline uint8_t tonemap_u8(float x) {
    if (x < 0.0f) x = 0.0f;
    // ACES filmic approximation
    float num = x * (2.51f * x + 0.03f);
    float den = x * (2.43f * x + 0.59f) + 0.14f;
    float y = clampf(num / den, 0.0f, 1.0f);
    y = powf(y, 1.0f / 2.2f);
    int v = (int)(y * 255.0f + 0.5f);
    if (v < 0) v = 0;
    if (v > 255) v = 255;
    return (uint8_t)v;
}

void render_frame_cwbvh8(const Scene& scene, const CWBVH8& bvh,
                         uint32_t width, uint32_t height, RenderOutput* out) {
    memset(out, 0, sizeof(RenderOutput));
    out->width = width;
    out->height = height;
    out->rgba = (uint8_t*)glorp_malloc((size_t)width * height * 4);

    Vec3 cam_pos(0.35f, 1.35f, 5.45f);
    Vec3 cam_target(0.0f, 0.05f, -0.45f);
    Vec3 forward = normalize(cam_target - cam_pos);
    Vec3 right = normalize(cross(forward, Vec3(0.0f, 1.0f, 0.0f)));
    Vec3 up = cross(right, forward);

    float aspect = (float)width / (float)height;
    float half_h = (float)tan(0.5 * 46.0 * (3.14159265359 / 180.0));
    float half_w = half_h * aspect;

    // 2x2 stratified supersampling per pixel
    const int spp = 2;
    for (uint32_t y = 0; y < height; ++y) {
        for (uint32_t x = 0; x < width; ++x) {
            Rng rng(0x9E3779B97F4A7C15ULL ^ ((uint64_t)y * 1315423911ULL + (uint64_t)x * 2654435761ULL));
            Vec3 accum(0.0f, 0.0f, 0.0f);
            for (int sy = 0; sy < spp; ++sy) {
                for (int sx = 0; sx < spp; ++sx) {
                    float jx = ((float)sx + 0.25f + 0.5f * rng.next_f32()) / (float)spp;
                    float jy = ((float)sy + 0.25f + 0.5f * rng.next_f32()) / (float)spp;
                    float ndc_x = (((float)x + jx) / (float)width) * 2.0f - 1.0f;
                    float ndc_y = 1.0f - (((float)y + jy) / (float)height) * 2.0f;
                    Vec3 dir = normalize(forward + right * (ndc_x * half_w) + up * (ndc_y * half_h));
                    accum += shade_ray(scene, bvh, make_ray(cam_pos, dir), rng, &out->stats);
                }
            }
            accum *= (1.0f / (float)(spp * spp));
            size_t idx = ((size_t)y * width + x) * 4;
            out->rgba[idx + 0] = tonemap_u8(accum.x);
            out->rgba[idx + 1] = tonemap_u8(accum.y);
            out->rgba[idx + 2] = tonemap_u8(accum.z);
            out->rgba[idx + 3] = 255;
        }
    }
}

} // namespace bvh8
