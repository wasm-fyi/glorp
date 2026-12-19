#include "visbuf.hpp"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    SceneData *sc = (SceneData *)glorp_malloc(sizeof(SceneData));
    build_scene_and_meshlets(sc);

    const int W = 160;
    const int H = 120;
    uint32_t *vis_buf = (uint32_t *)glorp_malloc(sizeof(uint32_t) * (size_t)(W * H));
    float *depth_buf = (float *)glorp_malloc(sizeof(float) * (size_t)(W * H));

    uint64_t tris_drawn = 0, pixels_covered = 0;
    rasterize_visbuffer(sc, vis_buf, depth_buf, W, H, tris_drawn, pixels_covered);

    uint64_t vis_xxh = XXH64(vis_buf, sizeof(uint32_t) * (size_t)(W * H), 0x123456789ABCDEF0ULL);

    uint64_t shaded_pixels = 0, mip_accum = 0;
    uint64_t shade_digest = shade_visbuffer_analytical(sc, vis_buf, W, H, shaded_pixels, mip_accum);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, sc->vertex_count);
    h = glorp_fnv1a64_u64(h, sc->index_count);
    h = glorp_fnv1a64_u64(h, sc->meshlet_count);
    h = glorp_fnv1a64_u64(h, tris_drawn);
    h = glorp_fnv1a64_u64(h, pixels_covered);
    h = glorp_fnv1a64_u64(h, vis_xxh);
    h = glorp_fnv1a64_u64(h, shaded_pixels);
    h = glorp_fnv1a64_u64(h, mip_accum);
    h = glorp_fnv1a64_u64(h, shade_digest);
    return h;
}
