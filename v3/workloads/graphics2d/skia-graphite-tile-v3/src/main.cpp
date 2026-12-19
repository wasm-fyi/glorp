#include "graphite.hpp"

extern "C" {

/// Pure, idempotent Wasm 3.0 Skia-Graphite tile-deferred multi-memory renderer benchmark.
__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    slab_reset();

    uint64_t acc = glorp_fnv1a64_init();

    // Allocate renderer on resettable heap so repeated calls never leak
    graphite::DeferredRenderer *renderer =
        (graphite::DeferredRenderer *)glorp_malloc(sizeof(graphite::DeferredRenderer));
    if (!renderer) return 0;

    // Render 2 frames retaining the multi-memory Path Atlas Cache across frames
    // to exercise both cold atlas packing/rasterization and warm cross-frame cache hits!
    renderer->init();

    for (uint32_t frame = 0; frame < 2; ++frame) {
        renderer->op_count = 0;
        for (int t = 0; t < graphite::NUM_TILES; ++t) {
            renderer->tile_counts[t] = 0;
        }

        graphite::emit_graphite_scene(*renderer, frame);
        uint64_t frame_hash = renderer->render_all_tiles(frame);

        acc = glorp_fnv1a64_u64(acc, frame_hash);
        acc = glorp_fnv1a64_u64(acc, renderer->op_count);
        acc = glorp_fnv1a64_u64(acc, ((uint64_t)renderer->atlas.stats.mask_hits << 32) |
                                         renderer->atlas.stats.mask_misses);
        acc = glorp_fnv1a64_u64(acc, ((uint64_t)renderer->atlas.stats.sdf_hits << 32) |
                                         renderer->atlas.stats.sdf_misses);
        acc = glorp_fnv1a64_u64(acc, ((uint64_t)renderer->atlas.stats.packed_mask_area << 32) |
                                         renderer->atlas.stats.packed_sdf_area);
    }

    // Fold direct multi-memory slab digest (Memory 1 mask atlas + Memory 2 SDF & framebuffer)
    acc = glorp_fnv1a64_u64(acc, slabs_digest());
    return acc;
}

} // extern "C"
