#ifndef ORCA_H
#define ORCA_H

#include <stdint.h>

#define ORCA_EPSILON 1e-5f
#define MAX_AGENTS 128
#define MAX_PILLARS 6
#define MAX_ORCA_LINES 64

typedef struct {
    float x;
    float y;
} Vec2;

typedef struct {
    Vec2 point;
    Vec2 direction; /* Unit vector; feasible half-plane is to the LEFT of direction */
} OrcaLine;

typedef struct {
    Vec2 pos;
    Vec2 vel;
    Vec2 pref_vel;
    Vec2 new_vel;
    Vec2 goal;
    float radius;
    float max_speed;
    float neighbor_dist;
    float time_horizon;
} Agent;

typedef struct {
    Vec2 center;
    float radius;
} PillarObstacle;

typedef struct {
    Agent agents[MAX_AGENTS];
    PillarObstacle pillars[MAX_PILLARS];
    /* SoA position arrays for SIMD128 4-wide neighbor distance filtering */
    float pos_x[MAX_AGENTS];
    float pos_y[MAX_AGENTS];
    int num_agents;
    int num_pillars;
    float min_pair_clearance;
} OrcaWorld;

static inline Vec2 v2_add(Vec2 a, Vec2 b) { return (Vec2){a.x + b.x, a.y + b.y}; }
static inline Vec2 v2_sub(Vec2 a, Vec2 b) { return (Vec2){a.x - b.x, a.y - b.y}; }
static inline Vec2 v2_scale(Vec2 a, float s) { return (Vec2){a.x * s, a.y * s}; }
static inline float v2_dot(Vec2 a, Vec2 b) { return a.x * b.x + a.y * b.y; }
static inline float v2_det(Vec2 a, Vec2 b) { return a.x * b.y - a.y * b.x; }
static inline float v2_abs_sq(Vec2 a) { return a.x * a.x + a.y * a.y; }

int orca_solve_lp2(const OrcaLine *lines, int num_lines, float radius,
                   Vec2 opt_velocity, int direction_opt, Vec2 *result);
void orca_solve_lp3(const OrcaLine *lines, int num_lines, int num_obst_lines,
                    int begin_line, float radius, Vec2 *result);

void orca_world_init(OrcaWorld *w);
void orca_world_step(OrcaWorld *w, float dt);

#endif /* ORCA_H */
