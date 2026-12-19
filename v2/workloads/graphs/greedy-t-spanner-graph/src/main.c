#include "glorp_shim.h"
#include "spanner.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    // Case 1: Complete 64-vertex Euclidean graph with k=2 -> (2k-1)=3.0 spanner
    MetricGraph *g1 = gen_euclidean_graph(64, 0.0f, 0x123456789ABCDEF0ULL);
    SpannerResult r1 = build_greedy_t_spanner(g1, 3.0f);
    if (!verify_spanner_stretch(g1, &r1, 3.0f, &h)) return 0xDEAD0001ULL;

    // Case 2: Same 64-vertex graph with k=3 -> (2k-1)=5.0 spanner (sparser!)
    SpannerResult r2 = build_greedy_t_spanner(g1, 5.0f);
    if (!verify_spanner_stretch(g1, &r2, 5.0f, &h)) return 0xDEAD0002ULL;
    if (r2.spanner_m > r1.spanner_m) return 0xDEAD0003ULL;

    // Case 3: 80-vertex radius-bounded Euclidean graph with tight t=2.0 spanner
    MetricGraph *g3 = gen_euclidean_graph(80, 65.0f, 0xCAFEBABE00112233ULL);
    SpannerResult r3 = build_greedy_t_spanner(g3, 2.0f);
    if (!verify_spanner_stretch(g3, &r3, 2.0f, &h)) return 0xDEAD0004ULL;

    // Hash kept edge payload using vendored xxHash64
    uint64_t xh1 = XXH64(r1.kept_edges, (size_t)r1.spanner_m * sizeof(SpannerEdge), 0x9E3779B97F4A7C15ULL);
    uint64_t xh2 = XXH64(r2.kept_edges, (size_t)r2.spanner_m * sizeof(SpannerEdge), xh1);
    uint64_t xh3 = XXH64(r3.kept_edges, (size_t)r3.spanner_m * sizeof(SpannerEdge), xh2);

    return glorp_fnv1a64_u64(h, xh3);
}
