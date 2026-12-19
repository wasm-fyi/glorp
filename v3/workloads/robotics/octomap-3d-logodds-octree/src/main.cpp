#include "octomap.hpp"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

extern "C" __attribute__((used))
__uint128_t __multi3(__uint128_t a, __uint128_t b) {
    uint64_t a_lo = static_cast<uint64_t>(a), a_hi = static_cast<uint64_t>(a >> 64);
    uint64_t b_lo = static_cast<uint64_t>(b), b_hi = static_cast<uint64_t>(b >> 64);
    uint64_t a0 = static_cast<uint32_t>(a_lo), a1 = a_lo >> 32;
    uint64_t b0 = static_cast<uint32_t>(b_lo), b1 = b_lo >> 32;
    uint64_t p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0, p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + static_cast<uint32_t>(p01) + static_cast<uint32_t>(p10);
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32) + a_lo * b_hi + a_hi * b_lo;
    return (static_cast<__uint128_t>(hi) << 64) | lo;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    gc_octo_init(OCTREE_DEPTH, -2.0f, 3.5f, 0.85f, -0.40f);

    /* Allocate memory64 ray pool & voxel-update pool */
    constexpr int32_t NUM_SCANS = 10;
    constexpr int32_t NUM_AZ = 18;
    constexpr int32_t NUM_EL = 10;
    constexpr int32_t RAYS_PER_SCAN = NUM_AZ * NUM_EL;
    constexpr int32_t MAX_UPDATES_PER_SCAN = 12000;

    RayHit *ray_pool = static_cast<RayHit *>(
        glorp_malloc(static_cast<size_t>(NUM_SCANS * RAYS_PER_SCAN) * sizeof(RayHit)));
    VoxelUpdate *upd_pool = static_cast<VoxelUpdate *>(
        glorp_malloc(static_cast<size_t>(MAX_UPDATES_PER_SCAN) * sizeof(VoxelUpdate)));

    int64_t total_rays = 0;
    int64_t total_updates = 0;
    int64_t total_pruned_extra = 0;

    /* Drone flight loop scanning the structured 3D room */
    for (int32_t s = 0; s < NUM_SCANS; s++) {
        float t = static_cast<float>(s) / static_cast<float>(NUM_SCANS);
        Vec3f pos = {
            1.2f + 5.2f * t,
            3.8f + 1.1f * sinf(6.28318f * t),
            1.8f + 0.6f * cosf(3.14159f * t)
        };
        float yaw = -0.7f + 1.5f * t;

        RayHit *scan_rays = &ray_pool[s * RAYS_PER_SCAN];
        int32_t nr = raycast_synthetic_scan(pos, yaw, NUM_AZ, NUM_EL, scan_rays);
        total_rays += nr;

        int32_t nu = dda_rasterize_rays(scan_rays, nr, upd_pool, MAX_UPDATES_PER_SCAN);
        total_updates += nu;

        gc_octo_insert_batch(upd_pool, nu);
        if ((s % 3) == 2) {
            total_pruned_extra += gc_octo_prune_pass();
        }
    }

    total_pruned_extra += gc_octo_prune_pass();

    int32_t nodes = 0, occ = 0, free_l = 0;
    uint64_t tree_hash = gc_octo_stats_and_hash(&nodes, &occ, &free_l);

    /* Sample occupancy probes across pillars, doorway, and open flight corridor */
    uint32_t probe_mask = 0;
    float lo_sum = 0.0f;
    for (int32_t p = 0; p < 24; p++) {
        int32_t qx = (p * 11 + 7) & (GRID_RES - 1);
        int32_t qy = (p * 17 + 13) & (GRID_RES - 1);
        int32_t qz = (p * 5 + 4) & (GRID_RES - 1);
        float lo = 0.0f;
        int32_t is_occ = gc_octo_query_voxel(qx, qy, qz, &lo);
        if (is_occ) probe_mask |= (1u << (p & 31));
        lo_sum += lo;
    }

    uint64_t ray_hash = XXH64(ray_pool, static_cast<size_t>(total_rays) * sizeof(RayHit), 0x4F435401ULL);
    uint64_t rec[8] = {
        tree_hash,
        ray_hash,
        static_cast<uint64_t>(nodes),
        static_cast<uint64_t>(occ),
        static_cast<uint64_t>(free_l),
        static_cast<uint64_t>(total_pruned_extra),
        static_cast<uint64_t>(total_updates),
        (static_cast<uint64_t>(probe_mask) << 32) ^ static_cast<uint64_t>(static_cast<int64_t>(floorf(lo_sum * 1e4f + 0.5f)))
    };

    glorp_free(upd_pool);
    glorp_free(ray_pool);
    return XXH64(rec, sizeof(rec), 0x4F43544F4D4150ULL);
}
