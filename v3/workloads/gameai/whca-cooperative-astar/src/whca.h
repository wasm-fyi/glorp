#ifndef WHCA_H
#define WHCA_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#define MAP_W 24
#define MAP_H 24
#define MAP_CELLS (MAP_W * MAP_H)
#define NUM_AGENTS 14
#define WINDOW_W 8
#define MAX_TICKS 56

/* Power-of-two spacetime reservation hash table size */
#define ST_TABLE_CAP 8192
#define ST_TABLE_MASK (ST_TABLE_CAP - 1)

/* Max nodes expanded per windowed spacetime A* call */
#define ST_ASTAR_CAP 2048

typedef struct {
    uint8_t walls[MAP_CELLS];
    int16_t start_x[NUM_AGENTS];
    int16_t start_y[NUM_AGENTS];
    int16_t goal_x[NUM_AGENTS];
    int16_t goal_y[NUM_AGENTS];
} WhcaMap;

typedef struct {
    int32_t f_score;
    uint16_t cell;
} RraHeapNode;

typedef struct {
    int32_t g_rev[MAP_CELLS];
    uint8_t closed[MAP_CELLS];
    uint8_t in_open[MAP_CELLS];
    RraHeapNode heap[MAP_CELLS * 2];
    int32_t heap_len;
    int16_t goal_x;
    int16_t goal_y;
    uint32_t expansions;
} RraState;

typedef struct {
    uint64_t key;
    uint32_t gen;
    int16_t agent_id;
} StEntry;

typedef struct {
    StEntry table[ST_TABLE_CAP];
    uint32_t current_gen;
    uint64_t probes;
    uint64_t insertions;
} SpacetimeTable;

typedef struct {
    int16_t x;
    int16_t y;
    int16_t t;
    int16_t parent_idx;
    int32_t g;
    int32_t f;
} StNode;

typedef struct {
    const WhcaMap *map;
    RraState rra[NUM_AGENTS];
    SpacetimeTable st;
    int16_t cur_x[NUM_AGENTS];
    int16_t cur_y[NUM_AGENTS];
    int16_t plan_x[NUM_AGENTS][WINDOW_W + 1];
    int16_t plan_y[NUM_AGENTS][WINDOW_W + 1];
    uint8_t reached[NUM_AGENTS];
    uint32_t total_steps;
    uint32_t blocked_events;
    uint32_t simd_evals;
} WhcaContext;

extern WhcaContext *g_whca_ctx;

/* Map & RRA* */
void whca_build_map(WhcaMap *map, int32_t scenario_id);
void rra_init(RraState *rra, int16_t gx, int16_t gy);
int32_t rra_heuristic(const WhcaMap *map, RraState *rra, int16_t x, int16_t y);

/* Spacetime Reservation Hash Table */
void st_reset(SpacetimeTable *st);
void st_reserve_vertex(SpacetimeTable *st, int16_t x, int16_t y, int16_t t, int16_t agent);
void st_reserve_edge(SpacetimeTable *st, int16_t x0, int16_t y0, int16_t x1, int16_t y1, int16_t t, int16_t agent);
bool st_is_vertex_reserved(SpacetimeTable *st, int16_t x, int16_t y, int16_t t, int16_t self_agent);
bool st_is_edge_reserved(SpacetimeTable *st, int16_t x0, int16_t y0, int16_t x1, int16_t y1, int16_t t, int16_t self_agent);
void st_eval_4dirs_simd(const int32_t h_vals[4], const int32_t blocked[4], int32_t base_g, int32_t out_f[4]);

/* Wasm 3.0 Exception Runtime (src/whca_exn.wat) */
extern void whca_throw_blocked(int32_t agent, int32_t tick);
extern int32_t whca_try_plan_agent(int32_t agent, int32_t base_t);

/* WHCA* Planner */
int32_t whca_plan_agent_inner(int32_t agent, int32_t base_t);
void whca_run_scenario(WhcaContext *ctx, const WhcaMap *map, uint32_t *out_reached, uint32_t *out_collisions);

#endif
