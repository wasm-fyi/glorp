#ifndef KOSARAJU_H
#define KOSARAJU_H

#include <stdint.h>

typedef struct {
    uint32_t u;
    uint32_t v;
} DirEdge;

typedef struct {
    uint32_t n;
    uint32_t m;
    uint32_t *fhead;
    uint32_t *fto;
    uint32_t *rhead;
    uint32_t *rto;
} DualCsrGraph;

typedef struct {
    uint32_t num_sccs;
    uint32_t cond_edges;
    uint32_t max_scc_size;
    uint32_t longest_dag_chain;
    uint64_t reach_checksum;
    uint64_t digest;
} KosarajuReport;

DualCsrGraph build_dual_csr(uint32_t n, const DirEdge *edges, uint32_t m);
KosarajuReport run_kosaraju_condense(const DualCsrGraph *g);

#endif
