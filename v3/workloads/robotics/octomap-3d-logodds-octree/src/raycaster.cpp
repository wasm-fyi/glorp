#include "octomap.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static float intersect_aabb(Vec3f ro, Vec3f inv_rd, Vec3f bmin, Vec3f bmax) {
    /* Relaxed-SIMD slab test */
    v128_t vro = wasm_f32x4_make(ro.x, ro.y, ro.z, 0.0f);
    v128_t vinv = wasm_f32x4_make(inv_rd.x, inv_rd.y, inv_rd.z, 1.0f);
    v128_t vlo = wasm_f32x4_make(bmin.x, bmin.y, bmin.z, 0.0f);
    v128_t vhi = wasm_f32x4_make(bmax.x, bmax.y, bmax.z, 0.0f);

    v128_t t1 = wasm_f32x4_mul(wasm_f32x4_sub(vlo, vro), vinv);
    v128_t t2 = wasm_f32x4_mul(wasm_f32x4_sub(vhi, vro), vinv);
    v128_t tmin_v = wasm_f32x4_relaxed_min(t1, t2);
    v128_t tmax_v = wasm_f32x4_relaxed_max(t1, t2);

    float tmin = wasm_f32x4_extract_lane(tmin_v, 0);
    float ty0  = wasm_f32x4_extract_lane(tmin_v, 1);
    float tz0  = wasm_f32x4_extract_lane(tmin_v, 2);
    if (ty0 > tmin) tmin = ty0;
    if (tz0 > tmin) tmin = tz0;

    float tmax = wasm_f32x4_extract_lane(tmax_v, 0);
    float ty1  = wasm_f32x4_extract_lane(tmax_v, 1);
    float tz1  = wasm_f32x4_extract_lane(tmax_v, 2);
    if (ty1 < tmax) tmax = ty1;
    if (tz1 < tmax) tmax = tz1;

    if (tmax >= tmin && tmax > 0.05f) {
        return (tmin > 0.05f) ? tmin : tmax;
    }
    return 1e9f;
}

static float intersect_scene(Vec3f ro, Vec3f rd) {
    Vec3f inv_rd = {
        (fabsf(rd.x) > 1e-6f) ? (1.0f / rd.x) : 1e6f,
        (fabsf(rd.y) > 1e-6f) ? (1.0f / rd.y) : 1e6f,
        (fabsf(rd.z) > 1e-6f) ? (1.0f / rd.z) : 1e6f
    };

    float best_t = 7.5f;

    /* 5 structured 3D obstacles inside [0, 8]^3 room: pillars, doorway partition, overhead beam, crate */
    static const Vec3f bmin[6] = {
        {0.0f, 0.0f, 0.0f},   /* floor */
        {2.2f, 2.0f, 0.0f},   /* pillar 1 */
        {5.0f, 4.6f, 0.0f},   /* pillar 2 */
        {3.7f, 0.2f, 0.0f},   /* doorway left wall */
        {3.7f, 4.8f, 0.0f},   /* doorway right wall */
        {1.4f, 5.2f, 0.0f}    /* equipment crate */
    };
    static const Vec3f bmax[6] = {
        {8.0f, 8.0f, 0.35f},
        {2.9f, 2.8f, 5.5f},
        {5.8f, 5.4f, 5.5f},
        {4.1f, 3.1f, 4.8f},
        {4.1f, 7.8f, 4.8f},
        {2.5f, 6.4f, 1.8f}
    };

    for (int i = 0; i < 6; i++) {
        float t = intersect_aabb(ro, inv_rd, bmin[i], bmax[i]);
        if (t < best_t) best_t = t;
    }

    /* Room outer boundary walls */
    if (rd.x > 1e-5f) { float t = (7.8f - ro.x) / rd.x; if (t > 0.05f && t < best_t) best_t = t; }
    if (rd.x < -1e-5f) { float t = (0.2f - ro.x) / rd.x; if (t > 0.05f && t < best_t) best_t = t; }
    if (rd.y > 1e-5f) { float t = (7.8f - ro.y) / rd.y; if (t > 0.05f && t < best_t) best_t = t; }
    if (rd.y < -1e-5f) { float t = (0.2f - ro.y) / rd.y; if (t > 0.05f && t < best_t) best_t = t; }
    if (rd.z > 1e-5f) { float t = (6.8f - ro.z) / rd.z; if (t > 0.05f && t < best_t) best_t = t; }

    return best_t;
}

int32_t raycast_synthetic_scan(Vec3f sensor_pos, float yaw, int32_t num_az, int32_t num_el,
                               RayHit *out_rays) {
    int32_t count = 0;
    const float fov_az = 2.4f;
    const float fov_el = 1.1f;

    for (int32_t e = 0; e < num_el; e++) {
        float el = -0.5f * fov_el + fov_el * (static_cast<float>(e) / static_cast<float>(num_el - 1));
        float ce = cosf(el), se = sinf(el);
        for (int32_t a = 0; a < num_az; a++) {
            float az = yaw - 0.5f * fov_az + fov_az * (static_cast<float>(a) / static_cast<float>(num_az - 1));
            Vec3f rd = {ce * cosf(az), ce * sinf(az), se};
            float t = intersect_scene(sensor_pos, rd);
            out_rays[count].origin = sensor_pos;
            out_rays[count].hit = {
                sensor_pos.x + t * rd.x,
                sensor_pos.y + t * rd.y,
                sensor_pos.z + t * rd.z
            };
            out_rays[count].valid_hit = (t < 7.4f) ? 1 : 0;
            count++;
        }
    }
    return count;
}

/* 3D Amanatides-Woo DDA voxel traversal */
static inline int32_t clamp_grid(int32_t v) {
    if (v < 0) return 0;
    if (v >= GRID_RES) return GRID_RES - 1;
    return v;
}

int32_t dda_rasterize_rays(const RayHit *rays, int32_t num_rays, VoxelUpdate *out_updates,
                           int32_t max_updates) {
    const float inv_vox = 1.0f / static_cast<float>(VOXEL_SIZE);
    int32_t count = 0;

    for (int32_t r = 0; r < num_rays && count < max_updates; r++) {
        Vec3f o = rays[r].origin;
        Vec3f h = rays[r].hit;
        float dx = h.x - o.x, dy = h.y - o.y, dz = h.z - o.z;
        float len = sqrtf(dx * dx + dy * dy + dz * dz);
        if (len < 1e-4f) continue;

        int32_t ix = clamp_grid(static_cast<int32_t>(floorf(o.x * inv_vox)));
        int32_t iy = clamp_grid(static_cast<int32_t>(floorf(o.y * inv_vox)));
        int32_t iz = clamp_grid(static_cast<int32_t>(floorf(o.z * inv_vox)));

        int32_t ex = clamp_grid(static_cast<int32_t>(floorf(h.x * inv_vox)));
        int32_t ey = clamp_grid(static_cast<int32_t>(floorf(h.y * inv_vox)));
        int32_t ez = clamp_grid(static_cast<int32_t>(floorf(h.z * inv_vox)));

        int32_t sx = (dx >= 0.0f) ? 1 : -1;
        int32_t sy = (dy >= 0.0f) ? 1 : -1;
        int32_t sz = (dz >= 0.0f) ? 1 : -1;

        float tdx = (fabsf(dx) > 1e-6f) ? (static_cast<float>(VOXEL_SIZE) / fabsf(dx)) : 1e9f;
        float tdy = (fabsf(dy) > 1e-6f) ? (static_cast<float>(VOXEL_SIZE) / fabsf(dy)) : 1e9f;
        float tdz = (fabsf(dz) > 1e-6f) ? (static_cast<float>(VOXEL_SIZE) / fabsf(dz)) : 1e9f;

        float nx_bound = static_cast<float>(ix + (sx > 0 ? 1 : 0)) * static_cast<float>(VOXEL_SIZE);
        float ny_bound = static_cast<float>(iy + (sy > 0 ? 1 : 0)) * static_cast<float>(VOXEL_SIZE);
        float nz_bound = static_cast<float>(iz + (sz > 0 ? 1 : 0)) * static_cast<float>(VOXEL_SIZE);

        float tmx = (fabsf(dx) > 1e-6f) ? ((nx_bound - o.x) / dx) : 1e9f;
        float tmy = (fabsf(dy) > 1e-6f) ? ((ny_bound - o.y) / dy) : 1e9f;
        float tmz = (fabsf(dz) > 1e-6f) ? ((nz_bound - o.z) / dz) : 1e9f;

        for (int32_t step = 0; step < 192 && count < max_updates; step++) {
            if (ix == ex && iy == ey && iz == ez) {
                if (rays[r].valid_hit) {
                    out_updates[count++] = {
                        static_cast<uint16_t>(ix),
                        static_cast<uint16_t>(iy),
                        static_cast<uint16_t>(iz),
                        1, 0
                    };
                }
                break;
            }
            out_updates[count++] = {
                static_cast<uint16_t>(ix),
                static_cast<uint16_t>(iy),
                static_cast<uint16_t>(iz),
                0, 0
            };

            if (tmx < tmy && tmx < tmz) {
                ix += sx;
                tmx += tdx;
            } else if (tmy < tmz) {
                iy += sy;
                tmy += tdy;
            } else {
                iz += sz;
                tmz += tdz;
            }
            if (ix < 0 || ix >= GRID_RES || iy < 0 || iy >= GRID_RES || iz < 0 || iz >= GRID_RES) {
                break;
            }
        }
    }
    return count;
}
