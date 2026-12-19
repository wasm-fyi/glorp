#ifndef RRT_CONNECT_H
#define RRT_CONNECT_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <wasm_simd128.h>

#define RRT_DOF          7
#define RRT_NUM_LINKS    7
#define RRT_NUM_OBS      9
#define RRT_MAX_NODES    640
#define RRT_MAX_ITERS    900

typedef struct {
    float x, y, z;
} Vec3;

typedef struct {
    Vec3 a, b;
    float r;
} Capsule;

typedef struct {
    Vec3 lo, hi;
} AABB;

typedef struct {
    float q[8]; /* 7 joints + 1 zero pad for 128-bit SIMD */
} Config7;

typedef enum {
    RRT_TRAPPED = 0,
    RRT_ADVANCED = 1,
    RRT_REACHED = 2
} ExtendStatus;

typedef struct {
    Config7 q;
    int32_t parent;
    float cost;
} RrtNode;

typedef struct {
    RrtNode nodes[RRT_MAX_NODES];
    int32_t count;
} RrtTree;

typedef struct {
    float link_len[RRT_NUM_LINKS];
    float link_rad[RRT_NUM_LINKS];
    float q_min[RRT_DOF];
    float q_max[RRT_DOF];
    float weights[8];
    AABB obs[RRT_NUM_OBS];
} Manipulator7;

typedef struct {
    bool solved;
    int32_t iters;
    int32_t nodes_a;
    int32_t nodes_b;
    int32_t path_len;
    float raw_length;
    float smooth_length;
    Config7 path[128];
} PlanResult;

void manip_init_narrow_cell(Manipulator7 *m);
void manip_fk_capsules(const Manipulator7 *m, const Config7 *c, Capsule out[RRT_NUM_LINKS]);
bool manip_is_valid(const Manipulator7 *m, const Config7 *c);
bool manip_segment_valid(const Manipulator7 *m, const Config7 *a, const Config7 *b, float res);
float manip_dist(const Manipulator7 *m, const Config7 *a, const Config7 *b);

PlanResult solve_rrt_connect(const Manipulator7 *m, const Config7 *q_start, const Config7 *q_goal, uint64_t seed);

/* Wasm 3.0 GC Dual-Tree Bridge (src/gc_dual_trees.wat) */
extern void gc_rrt_reset(void);
extern void gc_rrt_load_tree(int32_t tree_id, const RrtNode *nodes, int32_t count);
extern uint64_t gc_rrt_trace_and_verify(int32_t conn_a, int32_t conn_b, const float *weights);

#endif
