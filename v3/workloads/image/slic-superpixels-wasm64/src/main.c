#include "slic.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    SlicImage img;
    img.width = 128;
    img.height = 96;
    synth_generate_scene(&img, 42);

    SlicResult r1 = slic_segment(&img, 10, 12.0f, 6);
    SlicResult r2 = slic_segment(&img, 16, 20.0f, 5);

    uint64_t acc = glorp_fnv1a64_init();
    acc = glorp_fnv1a64_u64(acc, r1.digest);
    acc = glorp_fnv1a64_u64(acc, r2.digest);
    acc = glorp_fnv1a64_u64(acc, (uint64_t)r1.num_clusters * 1315423911ULL + (uint64_t)r2.num_final_labels);
    acc = glorp_fnv1a64_u64(acc, (uint64_t)(r1.mean_lab_err * 1000.0f));
    return acc;
}
