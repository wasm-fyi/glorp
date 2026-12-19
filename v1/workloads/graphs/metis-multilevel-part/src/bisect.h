#ifndef METIS_BISECT_H
#define METIS_BISECT_H

#include "graph.h"

/* Boundary Fiduccia-Mattheyses 2-way refinement.
 * Improves `part[0..g->nvtxs-1]` (values 0/1) toward target weight `target_w0`
 * within relative imbalance tolerance `tol_milli` (e.g., 1020 => 2%).
 * Returns resulting edge cut. */
int64_t fm_2way_refine(const Graph *g, int32_t *part, int64_t target_w0, int32_t tol_milli, int32_t max_passes);

/* Multilevel HEM coarsening + GGGP initial bisection + boundary FM uncoarsening.
 * Writes 0/1 bisection into `part[0..g->nvtxs-1]` and accumulates hierarchy level count. */
int64_t multilevel_bisect(Graph *g, int32_t *part, int64_t target_w0, uint64_t seed, int32_t *out_levels);

#endif /* METIS_BISECT_H */
