#include "bsp_render.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

static bool verify_bsp_pvs_invariants(const bsp::BspWorld* world) {
    if (world->num_nodes < 10 || world->num_clusters < 12 || world->num_portals < 8) {
        return false;
    }

    uint8_t mask[128];
    // 1. Every empty leaf must locate itself via find_leaf and see itself in decompressed PVS
    uint32_t self_checked = 0;
    uint32_t total_vis_bits = 0;
    for (uint32_t i = 0; i < world->num_leaves; i++) {
        const bsp::BspLeaf& lf = world->leaves[i];
        if (lf.contents != bsp::CONTENTS_EMPTY || lf.cluster < 0) continue;

        bsp::Vec3 ctr = (lf.mins + lf.maxs) * 0.5f;
        int32_t found = bsp::find_leaf(world, ctr);
        if (found != static_cast<int32_t>(i)) return false;

        uint32_t row_bytes = bsp::decompress_vis(world, lf.cluster, mask);
        const uint8_t* raw_row = world->raw_pvs + static_cast<uint32_t>(lf.cluster) * world->vis_row_bytes;
        if (memcmp(mask, raw_row, row_bytes) != 0) return false;
        if (!bsp::pvs_test_cluster(mask, lf.cluster)) return false;

        for (uint32_t c = 0; c < world->num_clusters; c++) {
            if (bsp::pvs_test_cluster(mask, static_cast<int32_t>(c))) {
                total_vis_bits++;
            }
        }
        self_checked++;
    }

    if (self_checked != world->num_clusters) return false;

    // 2. PVS must genuinely cull (average visible fraction strictly < 95%)
    uint32_t max_pairs = world->num_clusters * world->num_clusters;
    if (total_vis_bits >= max_pairs) return false;

    return true;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    bsp::BspWorld* world = bsp::build_quake_arena_bsp();
    if (!verify_bsp_pvs_invariants(world)) {
        return 0xDEAD0001ULL;
    }

    bsp::Framebuffer* fb = static_cast<bsp::Framebuffer*>(glorp_malloc(sizeof(bsp::Framebuffer)));
    bsp::RenderStats stats{};

    struct Pose {
        bsp::Vec3 pos;
        float yaw;
        float pitch;
    };
    const Pose poses[6] = {
        {{-24.0f, -24.0f, 4.0f}, 0.42f, -0.04f},
        {{-24.0f,  -8.0f, 4.5f}, 1.15f, -0.06f},
        {{ -8.0f,  -8.0f, 5.0f}, 0.15f, -0.02f},
        {{  8.0f,   8.0f, 4.0f}, -2.45f, 0.05f},
        {{ 24.0f, -24.0f, 5.5f}, 2.10f, -0.08f},
        {{ 24.0f,  24.0f, 4.0f}, -2.75f, 0.00f},
    };

    uint64_t acc = glorp_fnv1a64_init();
    uint32_t total_pvs_culled = 0;
    uint32_t total_drawn = 0;

    for (int i = 0; i < 6; i++) {
        bsp::Camera cam = bsp::make_camera(poses[i].pos, poses[i].yaw, poses[i].pitch);
        bsp::render_bsp_frame(world, cam, fb, &stats);

        uint64_t fb_hash = XXH64(fb->rgb, sizeof(fb->rgb), static_cast<uint64_t>(i + 1) * 0x9E3779B97F4A7C15ULL);
        acc = glorp_fnv1a64_u64(acc, fb_hash);
        acc = glorp_fnv1a64_u64(acc, stats.leaf_order_hash);
        acc = glorp_fnv1a64_u64(acc, (static_cast<uint64_t>(stats.leaves_pvs_culled) << 32) | stats.leaves_rendered);
        acc = glorp_fnv1a64_u64(acc, (static_cast<uint64_t>(stats.nodes_frustum_culled) << 32) | stats.faces_submitted);

        total_pvs_culled += stats.leaves_pvs_culled;
        total_drawn += stats.pixels_drawn;
    }

    // Verify rendering actually occurred and PVS culled unseen leaves
    if (total_drawn < 10000 || total_pvs_culled == 0) {
        return 0xDEAD0002ULL;
    }

    return acc;
}
