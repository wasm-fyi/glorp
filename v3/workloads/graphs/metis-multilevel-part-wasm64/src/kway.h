#ifndef METIS_KWAY_H
#define METIS_KWAY_H

#include "graph.h"

/* Recursive multilevel bisection into `nparts` balanced partitions.
 * Writes part IDs in [0, nparts) into `part[0..g->nvtxs-1]`. */
void recursive_kway_partition(Graph *g, int32_t nparts, int32_t *part, uint64_t seed, int32_t *out_total_levels);

/* Direct k-way boundary greedy refinement pass across all `nparts` partitions.
 * Returns final global k-way edge cut. */
int64_t kway_boundary_refine(const Graph *g, int32_t nparts, int32_t *part, int32_t tol_milli, int32_t max_passes);

#endif /* METIS_KWAY_H */
