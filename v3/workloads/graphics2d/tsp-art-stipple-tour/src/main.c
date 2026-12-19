#include "tsp_art.h"
#include "xxhash.h"

typedef struct {
    uint64_t order_hash;
    uint64_t coords_hash;
    uint64_t total_len_micros;
    uint32_t count;
    uint32_t crossings_remaining;
    uint32_t swap_count;
    uint32_t pass_count;
} TourDigest;

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    DensityField df;
    density_synthesize_portrait(&df);

    StippleSet ss;
    density_sample_stipples(&df, &ss, TSP_NUM_STIPPLES, 0x5453504152543031ULL);

    voronoi_relax(&df, &ss, TSP_VORONOI_ITERS);

    KDTree tree;
    kdtree_build(&tree, &ss);

    Tour tour;
    kdtree_nn_tour(&tree, &ss, &tour);

    tsp2opt_optimize(&tree, &ss, &tour);

    /* Pack coordinates in final tour order for hashing */
    float *ordered_xy = (float *)glorp_malloc((size_t)tour.count * 2u * sizeof(float));
    for (uint32_t i = 0u; i < tour.count; i++) {
        uint32_t pid = tour.order[i];
        ordered_xy[2u * i]      = ss.px[pid];
        ordered_xy[2u * i + 1u] = ss.py[pid];
    }

    TourDigest digest;
    digest.order_hash         = XXH64(tour.order, (size_t)tour.count * sizeof(uint32_t), 0x544F5552ULL);
    digest.coords_hash        = XXH64(ordered_xy, (size_t)tour.count * 2u * sizeof(float), 0x434F5244ULL);
    digest.total_len_micros   = (uint64_t)(tour.total_len * 1000000.0 + 0.5);
    digest.count              = tour.count;
    digest.crossings_remaining = tour.crossings_remaining;
    digest.swap_count         = tour.swap_count;
    digest.pass_count         = tour.pass_count;

    return XXH64(&digest, sizeof(digest), 0x545350415254ULL);
}
