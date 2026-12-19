#include "cluster_grid.hpp"
#include "glorp_shim.h"

namespace {

static inline Vec3 view_ray_at_z(float ndc_x, float ndc_y, float tan_half_fov, float aspect, float depth_pos) {
    // depth_pos > 0; view-space z = -depth_pos
    float vx = ndc_x * aspect * tan_half_fov * depth_pos;
    float vy = ndc_y * tan_half_fov * depth_pos;
    return Vec3(vx, vy, -depth_pos);
}

static inline bool spot_intersects_aabb(const Light& l, const Vec3& bmin, const Vec3& bmax) {
    // Bounding-sphere of spot cone test (Bartczak / Lengyel fast spot-sphere vs AABB test)
    // Cone tip = l.view_pos, axis = l.view_dir, length = l.radius, half-angle = acos(cos_outer)
    float sin_outer = sqrtf(fmaxf_safe(0.0f, 1.0f - l.cos_outer * l.cos_outer));
    Vec3 center = (bmin + bmax) * 0.5f;
    Vec3 half = (bmax - bmin) * 0.5f;
    float aabb_r = sqrtf(dot(half, half));

    Vec3 v = center - l.view_pos;
    float vlen2 = dot(v, v);
    float v1 = dot(v, l.view_dir);
    float dist_closest_cone = l.cos_outer * sqrtf(fmaxf_safe(0.0f, vlen2 - v1 * v1)) - v1 * sin_outer;

    bool angle_reject = dist_closest_cone > aabb_r;
    bool back_reject = v1 < -aabb_r;
    bool front_reject = v1 > l.radius + aabb_r;
    return !(angle_reject || back_reject || front_reject);
}

} // namespace

Light* generate_scene_lights(const Camera& cam, uint32_t& out_count) {
    out_count = MAX_LIGHTS;
    Light* lights = (Light*)glorp_malloc(sizeof(Light) * MAX_LIGHTS);

    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    auto randf = [&]() -> float {
        uint64_t z = glorp_splitmix64(&rng);
        return (float)(z & 0xFFFFFFu) / (float)0x1000000u;
    };

    for (uint32_t i = 0; i < MAX_LIGHTS; i++) {
        // Place lights across a 32x12x60m hall + foreground clusters + distant outliers
        float lane = (i % 3 == 0) ? -4.5f : ((i % 3 == 1) ? 0.0f : 4.5f);
        float wx = lane + (randf() - 0.5f) * 7.5f;
        float wy = 0.4f + randf() * 6.5f;
        float wz = 2.0f - randf() * 64.0f;

        Vec3 wpos(wx, wy, wz);
        bool is_spot = (i % 4) == 0;
        float rad = is_spot ? (4.5f + randf() * 4.5f) : (2.2f + randf() * 3.8f);

        Vec3 target(wx + (randf() - 0.5f) * 2.5f, 0.0f, wz + (randf() - 0.5f) * 2.5f);
        Vec3 wdir = normalize(target - wpos);

        // Warm, cool, amber, cyan, magenta palette
        float hue = randf();
        Vec3 col;
        if (hue < 0.25f) col = Vec3(3.2f, 1.9f, 0.9f);
        else if (hue < 0.50f) col = Vec3(0.9f, 2.2f, 3.4f);
        else if (hue < 0.75f) col = Vec3(2.8f, 0.9f, 1.6f);
        else col = Vec3(1.4f, 3.0f, 1.8f);

        lights[i].view_pos = cam.world_to_view(wpos);
        lights[i].radius = rad;
        lights[i].view_dir = cam.dir_world_to_view(wdir);
        lights[i].cos_outer = is_spot ? 0.78f : -1.0f;
        lights[i].cos_inner = is_spot ? 0.90f : -1.0f;
        lights[i].color = col * (0.7f + 0.6f * randf());
        lights[i].type = is_spot ? LIGHT_SPOT : LIGHT_POINT;
    }

    return lights;
}

ClusterGrid build_and_cull_clusters(const Camera& cam, const Light* lights, uint32_t light_count) {
    ClusterSOA4* soa4 = (ClusterSOA4*)glorp_malloc(sizeof(ClusterSOA4) * NUM_SOA4);
    ClusterSpan* spans = (ClusterSpan*)glorp_malloc(sizeof(ClusterSpan) * NUM_CLUSTERS);
    uint32_t* bitsets = (uint32_t*)glorp_calloc(NUM_CLUSTERS * BITSET_WORDS, sizeof(uint32_t));
    uint16_t* counts = (uint16_t*)glorp_calloc(NUM_CLUSTERS, sizeof(uint16_t));

    float ratio = cam.far_z / cam.near_z;
    float log_ratio = (float)log((double)ratio);
    float slice_scale = (float)CLUSTER_Z / log_ratio;
    float slice_bias = -(float)CLUSTER_Z * (float)log((double)cam.near_z) / log_ratio;

    // Precompute exponential Z-slice depths
    float z_slices[CLUSTER_Z + 1];
    for (uint32_t cz = 0; cz <= CLUSTER_Z; cz++) {
        z_slices[cz] = cam.near_z * (float)pow((double)ratio, (double)cz / (double)CLUSTER_Z);
    }

    // Build 3072 froxel AABBs packed into 768 ClusterSOA4 structs
    for (uint32_t cz = 0; cz < CLUSTER_Z; cz++) {
        float zn = z_slices[cz];
        float zf = z_slices[cz + 1];
        for (uint32_t cy = 0; cy < CLUSTER_Y; cy++) {
            float y0 = -1.0f + 2.0f * (float)cy / (float)CLUSTER_Y;
            float y1 = -1.0f + 2.0f * (float)(cy + 1) / (float)CLUSTER_Y;
            for (uint32_t cx = 0; cx < CLUSTER_X; cx++) {
                float x0 = -1.0f + 2.0f * (float)cx / (float)CLUSTER_X;
                float x1 = -1.0f + 2.0f * (float)(cx + 1) / (float)CLUSTER_X;

                Vec3 corners[8] = {
                    view_ray_at_z(x0, y0, cam.tan_half_fov, cam.aspect, zn),
                    view_ray_at_z(x1, y0, cam.tan_half_fov, cam.aspect, zn),
                    view_ray_at_z(x0, y1, cam.tan_half_fov, cam.aspect, zn),
                    view_ray_at_z(x1, y1, cam.tan_half_fov, cam.aspect, zn),
                    view_ray_at_z(x0, y0, cam.tan_half_fov, cam.aspect, zf),
                    view_ray_at_z(x1, y0, cam.tan_half_fov, cam.aspect, zf),
                    view_ray_at_z(x0, y1, cam.tan_half_fov, cam.aspect, zf),
                    view_ray_at_z(x1, y1, cam.tan_half_fov, cam.aspect, zf),
                };
                Vec3 bmin = corners[0], bmax = corners[0];
                for (int k = 1; k < 8; k++) {
                    bmin.x = fminf_safe(bmin.x, corners[k].x);
                    bmin.y = fminf_safe(bmin.y, corners[k].y);
                    bmin.z = fminf_safe(bmin.z, corners[k].z);
                    bmax.x = fmaxf_safe(bmax.x, corners[k].x);
                    bmax.y = fmaxf_safe(bmax.y, corners[k].y);
                    bmax.z = fmaxf_safe(bmax.z, corners[k].z);
                }

                uint32_t cid = (cz * CLUSTER_Y + cy) * CLUSTER_X + cx;
                uint32_t pkt = cid >> 2;
                uint32_t lane = cid & 3u;
                soa4[pkt].minx[lane] = bmin.x;
                soa4[pkt].miny[lane] = bmin.y;
                soa4[pkt].minz[lane] = bmin.z;
                soa4[pkt].maxx[lane] = bmax.x;
                soa4[pkt].maxy[lane] = bmax.y;
                soa4[pkt].maxz[lane] = bmax.z;
            }
        }
    }

    // SIMD128 culling: test each light against 4 cluster froxels simultaneously
    for (uint32_t li = 0; li < light_count; li++) {
        const Light& l = lights[li];
        v128_t lpx = wasm_f32x4_splat(l.view_pos.x);
        v128_t lpy = wasm_f32x4_splat(l.view_pos.y);
        v128_t lpz = wasm_f32x4_splat(l.view_pos.z);
        v128_t lr2 = wasm_f32x4_splat(l.radius * l.radius);

        uint32_t word = li >> 5;
        uint32_t bit = 1u << (li & 31u);

        for (uint32_t pkt = 0; pkt < NUM_SOA4; pkt++) {
            const ClusterSOA4& c = soa4[pkt];

            v128_t minx = wasm_v128_load(c.minx);
            v128_t maxx = wasm_v128_load(c.maxx);
            v128_t cx = wasm_f32x4_min(wasm_f32x4_max(lpx, minx), maxx);
            v128_t dx = wasm_f32x4_sub(lpx, cx);

            v128_t miny = wasm_v128_load(c.miny);
            v128_t maxy = wasm_v128_load(c.maxy);
            v128_t cy = wasm_f32x4_min(wasm_f32x4_max(lpy, miny), maxy);
            v128_t dy = wasm_f32x4_sub(lpy, cy);

            v128_t minz = wasm_v128_load(c.minz);
            v128_t maxz = wasm_v128_load(c.maxz);
            v128_t cz = wasm_f32x4_min(wasm_f32x4_max(lpz, minz), maxz);
            v128_t dz = wasm_f32x4_sub(lpz, cz);

            v128_t d2 = wasm_f32x4_add(
                wasm_f32x4_mul(dx, dx),
                wasm_f32x4_add(wasm_f32x4_mul(dy, dy), wasm_f32x4_mul(dz, dz))
            );
            int mask = wasm_i32x4_bitmask(wasm_f32x4_le(d2, lr2)) & 0xF;
            if (mask == 0) continue;

            for (uint32_t lane = 0; lane < 4; lane++) {
                if ((mask & (1u << lane)) == 0) continue;
                if (l.type == LIGHT_SPOT) {
                    Vec3 bmin(c.minx[lane], c.miny[lane], c.minz[lane]);
                    Vec3 bmax(c.maxx[lane], c.maxy[lane], c.maxz[lane]);
                    if (!spot_intersects_aabb(l, bmin, bmax)) continue;
                }
                uint32_t cid = (pkt << 2) | lane;
                bitsets[cid * BITSET_WORDS + word] |= bit;
                counts[cid]++;
            }
        }
    }

    // Prefix sum & compact into dense light index list
    uint32_t total_refs = 0;
    uint32_t non_empty = 0;
    uint32_t max_cnt = 0;
    for (uint32_t cid = 0; cid < NUM_CLUSTERS; cid++) {
        uint32_t cnt = counts[cid];
        spans[cid] = ClusterSpan{total_refs, cnt};
        total_refs += cnt;
        if (cnt > 0) non_empty++;
        if (cnt > max_cnt) max_cnt = cnt;
    }

    uint16_t* light_indices = (uint16_t*)glorp_malloc(sizeof(uint16_t) * (total_refs > 0 ? total_refs : 1));
    for (uint32_t cid = 0; cid < NUM_CLUSTERS; cid++) {
        if (counts[cid] == 0) continue;
        uint32_t write_pos = spans[cid].offset;
        const uint32_t* bs = &bitsets[cid * BITSET_WORDS];
        for (uint32_t w = 0; w < BITSET_WORDS; w++) {
            uint32_t bits = bs[w];
            while (bits != 0) {
                uint32_t tz = (uint32_t)__builtin_ctz(bits);
                light_indices[write_pos++] = (uint16_t)(w * 32u + tz);
                bits &= bits - 1u;
            }
        }
    }

    glorp_free(bitsets);
    glorp_free(counts);

    return ClusterGrid{
        soa4, spans, light_indices, total_refs, non_empty, max_cnt,
        cam.near_z, cam.far_z, slice_scale, slice_bias
    };
}
