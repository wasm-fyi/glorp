#ifndef MAX_CLIQUE_GRAPH_H
#define MAX_CLIQUE_GRAPH_H

#include <stdint.h>
#include <stdbool.h>
#include "bitset.h"

typedef struct {
    uint32_t n;
    uint32_t m;
    Bitset adj[MAX_VERTS];
    uint16_t deg[MAX_VERTS];
} Graph;

typedef struct {
    uint32_t best_size;
    uint32_t best_clique[MAX_VERTS]; /* original vertex IDs */
    uint64_t nodes_visited;
    uint64_t color_prunes;
    uint64_t recolors;
    uint64_t color_classes_total;
} CliqueResult;

void graph_init(Graph *g, uint32_t n);
void graph_add_edge(Graph *g, uint32_t u, uint32_t v);

/* Deterministic graph generators */
void gen_erdos_renyi(Graph *g, uint32_t n, uint32_t permille_p, uint64_t seed);
void gen_planted_deceptive(Graph *g, uint32_t n, uint32_t clique_sz, uint32_t bg_permille, uint64_t seed);
void gen_turan_perturbed(Graph *g, uint32_t n, uint32_t parts, uint32_t drop_permille, uint64_t seed);
void gen_mycielski_boosted(Graph *g, uint32_t order, uint32_t extra_cliques, uint64_t seed);

/* Solvers: mode=0 -> MCQ (Tomita 2003), mode=1 -> MCSa (Tomita 2010 with Re-NUMBER) */
void solve_max_clique(const Graph *g, int use_mcsa, CliqueResult *out);
bool verify_clique(const Graph *g, const CliqueResult *res);

#endif /* MAX_CLIQUE_GRAPH_H */
