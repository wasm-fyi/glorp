#include "chiba.h"
#include "xxhash.h"

static uint64_t fold_metrics(uint64_t h, const ChibaGraph *g, const ChibaMetrics *m) {
    uint64_t buf[7];
    buf[0] = (uint64_t)g->n;
    buf[1] = (uint64_t)g->m;
    buf[2] = m->total_triangles;
    buf[3] = m->total_wedges;
    buf[4] = (uint64_t)(int64_t)(m->transitivity * 1000000.0f + 0.5f);
    buf[5] = m->tri_hash;
    buf[6] = m->clust_hash;
    return XXH64(buf, sizeof(buf), h);
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = 0x9E3779B97F4A7C15ULL;

    ChibaGraph *g1 = gen_barabasi_albert(160, 4, 0xC41B0001ULL);
    ChibaMetrics m1 = chiba_count_and_cluster(g1);
    h = fold_metrics(h, g1, &m1);

    ChibaGraph *g2 = gen_watts_strogatz(180, 4, 0xC41B0002ULL);
    ChibaMetrics m2 = chiba_count_and_cluster(g2);
    h = fold_metrics(h, g2, &m2);

    ChibaGraph *g3 = gen_planted_cliques(15, 8, 0xC41B0003ULL);
    ChibaMetrics m3 = chiba_count_and_cluster(g3);
    h = fold_metrics(h, g3, &m3);

    ChibaGraph *g4 = gen_tri_grid(12, 12);
    ChibaMetrics m4 = chiba_count_and_cluster(g4);
    h = fold_metrics(h, g4, &m4);

    ChibaGraph *g5 = gen_erdos_renyi(140, 9u, 0xC41B0005ULL);
    ChibaMetrics m5 = chiba_count_and_cluster(g5);
    h = fold_metrics(h, g5, &m5);

    return h;
}
