#include "cfg_graph.h"
#include "cops_robbers.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

typedef struct {
    int n;
    int extra_back;
    int max_k;
    uint64_t seed;
} CfgSpec;

uint64_t benchmark(void) {
    glorp_heap_reset();

    static const CfgSpec specs[10] = {
        { 14,  4, 5, 0x1029384756abcdefULL },
        { 16,  6, 5, 0x2132435465768798ULL },
        { 18,  8, 6, 0x32435465768798a9ULL },
        { 20,  9, 6, 0x435465768798a9baULL },
        { 22, 11, 6, 0x5465768798a9bacbULL },
        { 24, 12, 6, 0x65768798a9bacbdcULL },
        { 26, 10, 6, 0x768798a9bacbdcedULL },
        { 28, 12, 6, 0x8798a9bacbdcedfeULL },
        { 30, 14, 6, 0x98a9bacbdcedfe0fULL },
        { 32, 14, 6, 0xa9bacbdcedfe0f10ULL }
    };

    uint64_t acc = 14695981039346656037ULL;
    for (int i = 0; i < 10; i++) {
        CfgDigraph g;
        cfg_generate_sparse(&g, specs[i].n, specs[i].extra_back, specs[i].seed);
        DagWidthResult r = solve_dag_width(&g, specs[i].max_k);
        uint64_t summary[5] = {
            (uint64_t)r.dag_width,
            (uint64_t)r.states_explored,
            (uint64_t)r.memo_hits,
            (uint64_t)r.strategy_nodes,
            r.strategy_hash
        };
        acc = XXH64(summary, sizeof(summary), acc ^ (uint64_t)g.m);
    }
    return acc;
}
