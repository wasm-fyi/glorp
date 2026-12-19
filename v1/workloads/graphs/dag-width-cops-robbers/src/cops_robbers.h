#ifndef COPS_ROBBERS_H
#define COPS_ROBBERS_H

#include "cfg_graph.h"
#include <stdint.h>

typedef struct {
    int dag_width;
    int states_explored;
    int memo_hits;
    int strategy_nodes;
    uint64_t strategy_hash;
} DagWidthResult;

DagWidthResult solve_dag_width(const CfgDigraph *g, int max_k);

#endif /* COPS_ROBBERS_H */
