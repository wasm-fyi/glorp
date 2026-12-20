#ifndef LPA_H
#define LPA_H

#include "graph.h"
#include <stdint.h>

typedef struct {
    uint32_t *labels;
    uint32_t num_communities;
    uint32_t iterations;
    uint32_t total_updates;
    double modularity;
} LpaResult;

LpaResult run_cordasco_gargano_lpa(const WeightedGraph *g, uint32_t max_iters, uint64_t seed);

#endif
