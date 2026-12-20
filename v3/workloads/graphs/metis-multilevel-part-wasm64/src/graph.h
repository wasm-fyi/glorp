#ifndef METIS_GRAPH_H
#define METIS_GRAPH_H

#include <stdint.h>
#include <stddef.h>

typedef struct Graph {
    int32_t nvtxs;
    int32_t nedges;  /* number of directed half-edges (2 * |E|) */
    int64_t tvwgt;   /* sum of vwgt[0..nvtxs-1] */
    int32_t *xadj;   /* length nvtxs + 1 */
    int32_t *adjncy; /* length nedges */
    int32_t *adjwgt; /* length nedges */
    int32_t *vwgt;   /* length nvtxs */
} Graph;

typedef struct PartStats {
    int64_t edge_cut;
    int64_t comm_vol;
    int64_t min_pwgt;
    int64_t max_pwgt;
    int32_t imbalance_milli; /* (max_pwgt * k * 1000) / tvwgt */
    int32_t valid;
} PartStats;

Graph *graph_alloc(int32_t nvtxs, int32_t nedges);
void graph_free(Graph *g);

/* Builds a 16,384-node (128x128) anisotropic finite-element triangular/quad mesh
 * with multi-material stiffness zones, fault bands, and structural rib chords. */
Graph *graph_build_fem_mesh_16k(uint64_t seed);

/* Extracts induced subgraph for vertices where part[v] == target_part.
 * Writes original vertex indices into out_orig_idx[0..sub->nvtxs-1]. */
Graph *graph_extract_subgraph(const Graph *g, const int32_t *part, int32_t target_part, int32_t **out_orig_idx);

/* Exact edge-cut & partition balance/validity verifier. */
int64_t graph_compute_edge_cut(const Graph *g, const int32_t *part);
PartStats graph_evaluate_partition(const Graph *g, const int32_t *part, int32_t nparts);

#endif /* METIS_GRAPH_H */
