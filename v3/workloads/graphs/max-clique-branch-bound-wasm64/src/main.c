#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "graph.h"

typedef struct {
    uint32_t kind;
    uint32_t p1;
    uint32_t p2;
    uint32_t p3;
    uint64_t seed;
} GraphSpec;

static const GraphSpec SUITE[] = {
    {0, 68, 700, 0, 0x1111222233334444ULL},
    {0, 80, 650, 0, 0x5555666677778888ULL},
    {1, 96, 14, 580, 0x9999AAAABBBBCCCCULL},
    {1, 112, 16, 540, 0xDDDDEEEEFFFF0001ULL},
    {2, 90, 9, 40, 0x2468ACE013579BDFULL},
    {2, 108, 12, 60, 0xCAFEBABEDEADBEEFULL},
    {3, 4, 18, 0, 0x0F1E2D3C4B5A6978ULL},
    {0, 60, 760, 0, 0x3141592653589793ULL},
};

uint64_t benchmark(void) {
    glorp_heap_reset();

    Graph *g = (Graph *)glorp_malloc(sizeof(Graph));
    CliqueResult res_mcq;
    CliqueResult res_mcsa;

    uint64_t acc_buf[8];
    uint64_t running = 0x9E3779B97F4A7C15ULL;

    const uint32_t num_cases = (uint32_t)(sizeof(SUITE) / sizeof(SUITE[0]));
    for (uint32_t i = 0; i < num_cases; i++) {
        const GraphSpec *sp = &SUITE[i];
        switch (sp->kind) {
            case 0:
                gen_erdos_renyi(g, sp->p1, sp->p2, sp->seed);
                break;
            case 1:
                gen_planted_deceptive(g, sp->p1, sp->p2, sp->p3, sp->seed);
                break;
            case 2:
                gen_turan_perturbed(g, sp->p1, sp->p2, sp->p3, sp->seed);
                break;
            default:
                gen_mycielski_boosted(g, sp->p1, sp->p2, sp->seed);
                break;
        }

        solve_max_clique(g, 0, &res_mcq);
        solve_max_clique(g, 1, &res_mcsa);

        bool ok1 = verify_clique(g, &res_mcq);
        bool ok2 = verify_clique(g, &res_mcsa);
        bool match = (res_mcq.best_size == res_mcsa.best_size);

        uint32_t sorted_sum = 0;
        for (uint32_t k = 0; k < res_mcsa.best_size; k++) {
            sorted_sum += (res_mcsa.best_clique[k] + 1u) * (k + 3u);
        }

        acc_buf[0] = ((uint64_t)res_mcq.best_size << 32) | (uint64_t)res_mcsa.best_size;
        acc_buf[1] = ((uint64_t)ok1 << 2) | ((uint64_t)ok2 << 1) | (uint64_t)match;
        acc_buf[2] = res_mcq.nodes_visited;
        acc_buf[3] = res_mcsa.nodes_visited;
        acc_buf[4] = res_mcq.color_prunes ^ res_mcsa.color_prunes;
        acc_buf[5] = res_mcsa.recolors;
        acc_buf[6] = res_mcsa.color_classes_total;
        acc_buf[7] = (uint64_t)sorted_sum ^ ((uint64_t)g->m << 16);

        running = XXH64(acc_buf, sizeof(acc_buf), running ^ (uint64_t)i);
    }

    glorp_free(g);
    return running;
}
