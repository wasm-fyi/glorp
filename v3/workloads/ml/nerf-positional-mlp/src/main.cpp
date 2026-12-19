#include "nerf.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

extern "C" {

uint64_t benchmark(void) {
    glorp_heap_reset();

    NerfMlp *mlp = (NerfMlp *)glorp_malloc(sizeof(NerfMlp));
    nerf_init_mlp(mlp, 0x4E65524620260001ULL);

    NerfRay *rays = (NerfRay *)glorp_malloc((size_t)NERF_NUM_RAYS * sizeof(NerfRay));
    float *image = (float *)glorp_malloc((size_t)NERF_NUM_RAYS * 4 * sizeof(float));

    const int32_t grid = 8;
    for (int32_t y = 0; y < grid; y++) {
        for (int32_t x = 0; x < grid; x++) {
            int32_t idx = y * grid + x;
            float u = ((float)x + 0.5f) / (float)grid * 2.0f - 1.0f;
            float v = ((float)y + 0.5f) / (float)grid * 2.0f - 1.0f;
            rays[idx].ox = 0.0f;
            rays[idx].oy = 0.15f;
            rays[idx].oz = -2.4f;
            rays[idx].dx = u * 0.72f;
            rays[idx].dy = v * 0.72f;
            rays[idx].dz = 1.0f;
            rays[idx].t_near = 0.9f;
            rays[idx].t_far = 3.9f;
        }
    }

    // Inject one degenerate ray to exercise Wasm 3.0 try_table/throw recovery
    rays[19].dx = 0.0f;
    rays[19].dy = 0.0f;
    rays[19].dz = 0.0f;

    uint64_t digest = glorp_fnv1a64_init();
    int32_t caught_count = 0;

    for (int32_t r = 0; r < NERF_NUM_RAYS; r++) {
        int32_t rc = nerf_run_checked_ray(r, mlp, &rays[r], &image[r * 4]);
        if (rc < 0) caught_count++;
        digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)rc);
    }
    digest = glorp_fnv1a64_u64(digest, (uint64_t)caught_count);

    int32_t *q_img = (int32_t *)glorp_malloc((size_t)NERF_NUM_RAYS * 4 * sizeof(int32_t));
    for (int32_t i = 0; i < NERF_NUM_RAYS * 4; i++) {
        q_img[i] = (int32_t)floorf(image[i] * 10000.0f + 0.5f);
    }
    digest = glorp_fnv1a64_u64(digest, XXH64(q_img, (size_t)NERF_NUM_RAYS * 4 * sizeof(int32_t), 0x88776655ULL));
    return digest;
}

} // extern "C"
