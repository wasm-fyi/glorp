#ifndef TARJAN_BA_H
#define TARJAN_BA_H

#include <stdint.h>
#include <stddef.h>

int32_t tarjan_guard_edge(int32_t u, int32_t v, int32_t n);

typedef struct {
    int32_t u;
    int32_t v;
} UEdge;

typedef struct {
    int32_t to;
    int32_t eid;
} AdjItem;

typedef struct {
    int32_t n;
    int32_t m;
    const UEdge *edges;
    int32_t *head;
    AdjItem *adj;
} UndirectedGraph;

typedef struct {
    int32_t num_bridges;
    int32_t num_articulations;
    int32_t num_ebcc;
    int32_t num_components;
    uint64_t digest;
} TarjanResult;

UndirectedGraph *build_undirected_graph(int32_t n, const UEdge *edges, int32_t m);
TarjanResult run_tarjan_bridges_art(const UndirectedGraph *g);

#endif
