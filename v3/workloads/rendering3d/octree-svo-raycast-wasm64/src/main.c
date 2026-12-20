#include "svo.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

uint64_t benchmark(void) {
    glorp_heap_reset();

    SvoTree tree = {0};
    svo_build_scene(&tree);

    enum { FB_W = 128, FB_H = 128 };
    uint32_t *fb = (uint32_t *)glorp_malloc((size_t)(FB_W * FB_H) * sizeof(uint32_t));

    uint64_t h = ((uint64_t)tree.node_count << 32) | (uint64_t)tree.leaf_voxels;
    uint32_t steps0 = 0, steps1 = 0;

    svo_render_view(&tree, fb, FB_W, FB_H, -0.45f, 0.82f, -0.42f, &steps0);
    h = XXH64(fb, (size_t)(FB_W * FB_H) * sizeof(uint32_t), h ^ (uint64_t)steps0);

    svo_render_view(&tree, fb, FB_W, FB_H, 1.38f, 0.65f, 1.32f, &steps1);
    h = XXH64(fb, (size_t)(FB_W * FB_H) * sizeof(uint32_t), h ^ (uint64_t)steps1);

    return h;
}
