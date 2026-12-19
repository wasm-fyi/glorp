#ifndef FRONTIER_H
#define FRONTIER_H

#include <stdint.h>
#include <stddef.h>

#define GRID_W 64
#define GRID_H 48
#define GRID_CELLS (GRID_W * GRID_H)

#define CELL_UNKNOWN  0
#define CELL_FREE     1
#define CELL_OCCUPIED 2

typedef struct {
    uint8_t ground_truth[GRID_CELLS]; /* 0 = free, 1 = wall/obstacle */
    int16_t log_odds[GRID_CELLS];
    uint8_t state[GRID_CELLS];        /* CELL_UNKNOWN / CELL_FREE / CELL_OCCUPIED */
    int start_x;
    int start_y;
} ExplorationMap;

void build_floorplan(int map_id, ExplorationMap *em);
void raycast_lidar_scan(ExplorationMap *em, int rx, int ry);
int estimate_info_gain(const ExplorationMap *em, int cx, int cy);
uint64_t run_frontier_exploration(int map_id);

/* WasmGC WFD BFS queues and frontier cluster scorer bridge */
void gc_frontier_reset(int q_cap);
void gc_step_clear_clusters(void);
void gc_mapq_push(int cell, int dist);
int gc_mapq_pop(int *dist_out);
int gc_mapq_empty(void);
void gc_fq_push(int cell);
int gc_fq_pop(void);
int gc_fq_empty(void);
void gc_cluster_add(int cid, int size, int sum_dist, int info_gain, int rep_cell);
int gc_cluster_select_best(void);
uint64_t gc_frontier_digest(void);

#endif /* FRONTIER_H */
