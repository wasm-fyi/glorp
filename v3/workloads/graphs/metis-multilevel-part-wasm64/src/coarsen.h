#ifndef METIS_COARSEN_H
#define METIS_COARSEN_H

#include "graph.h"

#define MAX_COARSEN_LEVELS 20

typedef struct CoarsenLevel {
    Graph *graph;
    int32_t *cmap; /* length graph->nvtxs: maps fine vertex -> coarse vertex */
} CoarsenLevel;

typedef struct CoarsenHierarchy {
    CoarsenLevel levels[MAX_COARSEN_LEVELS];
    int32_t num_levels; /* levels[0] is input graph (not owned), levels[num_levels-1] is coarsest */
} CoarsenHierarchy;

/* Builds HEM/SHEM coarsening hierarchy until nvtxs <= coarsen_to or ratio stalls. */
void coarsen_build_hierarchy(Graph *root, int32_t coarsen_to, uint64_t seed, CoarsenHierarchy *h);

/* Frees all coarse graphs & cmap arrays (does NOT free levels[0].graph). */
void coarsen_free_hierarchy(CoarsenHierarchy *h);

#endif /* METIS_COARSEN_H */
