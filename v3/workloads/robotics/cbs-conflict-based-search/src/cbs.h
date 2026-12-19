#ifndef CBS_H
#define CBS_H

#include <stdint.h>
#include <stddef.h>

#define MAP_W 23
#define MAP_H 15
#define MAP_CELLS (MAP_W * MAP_H)
#define MAX_AGENTS 26
#define MAX_TIME 72
#define MAX_AGENT_CONSTRAINTS 96
#define MAX_CT_NODES 768

typedef struct {
    int width;
    int height;
    uint8_t blocked[MAP_CELLS];
    int num_agents;
    int starts[MAX_AGENTS];
    int goals[MAX_AGENTS];
    uint16_t h_dist[MAX_AGENTS][MAP_CELLS];
} WarehouseMap;

typedef struct {
    int len; /* number of steps (path[0] == start, path[len-1] == goal) */
    uint16_t cells[MAX_TIME];
} AgentPath;

typedef struct {
    int32_t kind; /* 0 = vertex (v at t), 1 = edge (u -> v ending at t) */
    int32_t u;
    int32_t v;
    int32_t t;
} CbsConstraint;

typedef struct {
    int valid;
    int a1;
    int a2;
    int kind; /* 0 = vertex, 1 = edge */
    int u;
    int v;
    int t;
} CbsConflict;

void warehouse_build_scenario(int scenario_id, WarehouseMap *map);

/* Space-Time A* planner for single agent given constraints and CAT other paths */
int spacetime_astar_plan(
    const WarehouseMap *map,
    int agent_id,
    const CbsConstraint *constraints,
    int num_constraints,
    const AgentPath *all_paths,
    int num_agents,
    AgentPath *out_path
);

uint64_t cbs_solve_scenario(int scenario_id);

/* WasmGC CT node / heap / constraint-chain bridge */
void gc_cbs_reset(int heap_cap, int max_nodes);
int gc_cbs_push_root(int node_id, int cost, int conflicts);
int gc_cbs_push_child(int parent_id, int child_id, int agent, int kind, int u, int v, int t, int cost, int conflicts);
int gc_cbs_pop(void);
int gc_cbs_heap_size(void);
int gc_cbs_extract_constraints(int node_id, int agent, int32_t *out_buf, int max_count);
uint64_t gc_cbs_digest(int best_node_id);

#endif /* CBS_H */
