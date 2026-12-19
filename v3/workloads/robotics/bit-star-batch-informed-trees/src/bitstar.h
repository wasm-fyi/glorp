#ifndef BITSTAR_H
#define BITSTAR_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <wasm_simd128.h>

/* -------------------------------------------------------------------------
 * BIT* (Batch Informed Trees) 6-DOF Manipulator Anytime Motion Planner
 * ------------------------------------------------------------------------- */

#define BIT_DOF          6
#define BIT_MAX_STATES   768
#define BIT_MAX_OBST     24
#define BIT_MAX_BATCHES  12
#define BIT_BATCH_SIZE   44
#define BIT_VQUEUE_CAP   2048
#define BIT_EQUEUE_CAP   16384
#define BIT_INF          1e29

typedef struct {
    double q[BIT_DOF];
} Config6;

typedef struct {
    float x, y, z;
} Vec3f;

typedef struct {
    float cx, cy, cz;
    float hx, hy, hz;
    float pad0, pad1;
} BoxObstacle;

typedef struct {
    BoxObstacle boxes[BIT_MAX_OBST];
    int32_t box_count;
    float link_lengths[BIT_DOF];
    float link_radius;
    double q_min[BIT_DOF];
    double q_max[BIT_DOF];
} RobotEnv;

typedef struct {
    Config6 cfg;
    double g_t;
    double h_hat;
    int32_t parent;
    int32_t batch_id;
    uint8_t in_tree;
    uint8_t expanded;
    uint8_t pruned;
    uint8_t is_goal;
    int32_t first_child;
    int32_t next_sibling;
} RGGState;

typedef struct {
    Config6 start;
    Config6 goal;
    Config6 center;
    double c_min;
    double rot[BIT_DOF][BIT_DOF]; /* Householder orthogonal rotation aligning e0 with (goal-start) */
    uint64_t rng;
} PHSSampler;

typedef struct {
    const RobotEnv *env;
    PHSSampler sampler;
    RGGState *states;
    int32_t state_count;
    int32_t start_id;
    int32_t goal_id;
    double c_best;
    double r_rgg;
    int32_t total_ccd_checks;
    int32_t total_rewires;
    int32_t total_pruned;
    double batch_costs[BIT_MAX_BATCHES];
} BITStarPlanner;

/* Wasm 3.0 GC + Typed-Function-References + Tail-Call Queue Bridge (bitstar_gc.wat) */
extern void gc_bitstar_reset(int32_t cap_v, int32_t cap_e);
extern void gc_vqueue_push(int32_t vid, double g_t, double h_hat, int32_t batch);
extern double gc_vqueue_peek_key(void);
extern int32_t gc_vqueue_pop(void);
extern int32_t gc_vqueue_size(void);
extern void gc_equeue_push(int32_t src, int32_t dst, double k0, double k1, double k2, int32_t batch);
extern double gc_equeue_peek_k0(void);
extern int32_t gc_equeue_pop(int32_t *out_pair);
extern int32_t gc_equeue_size(void);
extern void gc_record_batch(int32_t bid, int32_t nsamp, double radius, double c_best);
extern int32_t gc_prune_queues(double c_best);
extern uint64_t gc_bitstar_digest(void);

static inline double cfg_dist(const Config6 *a, const Config6 *b) {
    double s = 0.0;
    for (int i = 0; i < BIT_DOF; i++) {
        double d = a->q[i] - b->q[i];
        s += d * d;
    }
    return sqrt(s);
}

static inline Config6 cfg_lerp(const Config6 *a, const Config6 *b, double t) {
    Config6 out;
    for (int i = 0; i < BIT_DOF; i++) {
        out.q[i] = a->q[i] + t * (b->q[i] - a->q[i]);
    }
    return out;
}

/* Kinematics & Continuous Collision Detection (src/kinematics.c) */
void env_build_scenario(RobotEnv *env, int32_t scenario_id, Config6 *out_start, Config6 *out_goal);
bool robot_state_valid(const RobotEnv *env, const Config6 *cfg);
bool robot_edge_valid(const RobotEnv *env, const Config6 *a, const Config6 *b, int32_t *ccd_counter);

/* Prolate Hyperspheroid Informed Sampler (src/phs_sampler.c) */
void phs_init(PHSSampler *s, const Config6 *start, const Config6 *goal, uint64_t seed);
bool phs_sample(PHSSampler *s, const RobotEnv *env, double c_best, Config6 *out_cfg);
double phs_measure(double c_best, double c_min);

/* BIT* Planner (src/planner.c) */
uint64_t bitstar_solve_scenario(int32_t scenario_id);

#endif /* BITSTAR_H */
