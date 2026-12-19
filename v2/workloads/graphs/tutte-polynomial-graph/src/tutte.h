#ifndef TUTTE_GRAPH_H
#define TUTTE_GRAPH_H

#include <stdint.h>
#include <stdbool.h>
#include "poly.h"

#define MAX_TUTTE_N 16

/* Undirected multigraph stored as compact symmetric multiplicity matrix */
typedef struct {
    uint8_t n;
    uint8_t loops;
    uint16_t total_edges;
    uint8_t adj[MAX_TUTTE_N][MAX_TUTTE_N];
} MultiGraph;

typedef struct {
    uint8_t n;
    uint8_t len;
    uint8_t packed[120]; /* upper triangular multiplicities for n <= 16: n*(n-1)/2 <= 120 */
    uint64_t hash;
} CanonKey;

typedef struct {
    uint64_t cache_hits;
    uint64_t cache_misses;
    uint64_t recursive_calls;
    uint64_t bridges_peeled;
    uint64_t loops_peeled;
    uint64_t components_split;
    uint64_t parallel_bundles;
} TutteStats;

void mg_init(MultiGraph *g, uint8_t n);
void mg_add_edge(MultiGraph *g, uint8_t u, uint8_t v);

/* Canonical labeling for connected multigraphs (n <= MAX_TUTTE_N) */
void mg_canonicalize(const MultiGraph *g, CanonKey *out_key);

/* Solver entry point */
void tutte_solve(const MultiGraph *g, TuttePoly *out_poly, TutteStats *out_stats);

/* Test suite graphs */
typedef struct {
    const char *name;
    MultiGraph g;
    int64_t expected_spanning_trees; /* T(1,1), or -1 if not pre-tabulated */
} TutteCase;

uint32_t build_tutte_suite(TutteCase *cases, uint32_t max_cases);

#endif /* TUTTE_GRAPH_H */
