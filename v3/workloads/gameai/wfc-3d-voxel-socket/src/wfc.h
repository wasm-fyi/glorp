#ifndef WFC_H
#define WFC_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#define WFC_MAX_PROTOS 16
#define WFC_MAX_STATES 56
#define WFC_GRID_X 8
#define WFC_GRID_Y 5
#define WFC_GRID_Z 8
#define WFC_CELLS (WFC_GRID_X * WFC_GRID_Y * WFC_GRID_Z)
#define WFC_TRAIL_CAP (WFC_CELLS * 24)
#define WFC_STACK_CAP 64

/* Faces: 0:+X, 1:-X, 2:+Z, 3:-Z, 4:+Y, 5:-Y */
enum {
    FACE_PX = 0,
    FACE_NX = 1,
    FACE_PZ = 2,
    FACE_NZ = 3,
    FACE_PY = 4,
    FACE_NY = 5
};

typedef struct {
    char name[24];
    float weight;
    bool rotatable;
    char sockets[6][16];
} WfcProto;

typedef struct {
    uint16_t proto_id;
    uint8_t rot_y;       /* 0, 1, 2, 3 (90-deg CW steps around Y) */
    uint8_t flags;       /* bit0: solid, bit1: structural, bit2: air */
    float weight;
    float w_log_w;
    char sockets[6][16];
} WfcState;

typedef struct {
    int32_t num_protos;
    int32_t num_states;
    uint64_t all_mask;
    WfcProto protos[WFC_MAX_PROTOS];
    WfcState states[WFC_MAX_STATES];
    uint64_t compat[WFC_MAX_STATES][6];
    float weights[64];
    float w_log_w[64];
} WfcRuleset;

typedef struct {
    uint16_t cell;
    uint64_t prev_mask;
} WfcTrailItem;

typedef struct {
    uint16_t chosen_cell;
    uint8_t tried_state;
    uint64_t remaining_mask;
    int32_t trail_mark;
} WfcChoiceFrame;

typedef struct {
    const WfcRuleset *rules;
    uint64_t domains[WFC_CELLS];
    uint8_t collapsed[WFC_CELLS];
    uint16_t queue[WFC_CELLS * 8];
    uint8_t in_queue[WFC_CELLS];
    WfcTrailItem trail[WFC_TRAIL_CAP];
    int32_t trail_len;
    WfcChoiceFrame stack[WFC_STACK_CAP];
    int32_t stack_top;
    uint64_t rng;
    uint32_t contradictions;
    uint32_t backtracks;
    uint32_t propagations;
    int32_t last_exn_info;
} WfcGrid;

/* Catalog & Socket Builder */
int32_t wfc_load_catalog_json(WfcRuleset *rules);
void wfc_build_states_and_compat(WfcRuleset *rules);

/* Wasm 3.0 Exception Runtime (src/wfc_exn.wat) */
extern void wfc_throw_contradiction(int32_t cell, int32_t dir);
extern int32_t wfc_try_propagate(int32_t seed_cell, int32_t *out_info_ptr);

/* Propagator & Entropy / Solver */
extern WfcGrid *g_active_grid;
int32_t wfc_propagate_inner(int32_t seed_cell);
float wfc_cell_entropy_simd(const WfcRuleset *rules, uint64_t mask);
void wfc_grid_init(WfcGrid *g, const WfcRuleset *rules, uint64_t seed, int32_t biome_mode);
int32_t wfc_solve(WfcGrid *g, int32_t max_steps);
uint32_t wfc_validate_and_stats(const WfcGrid *g, uint32_t *out_solid, uint32_t *out_struct);

#endif
