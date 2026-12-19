#ifndef TRAJOPT_TYPES_H
#define TRAJOPT_TYPES_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <wasm_simd128.h>

#define TRAJ_DOF            6
#define TRAJ_NUM_LINKS      6
#define TRAJ_STEPS          16
#define TRAJ_VARS           (TRAJ_STEPS * TRAJ_DOF)
#define TRAJ_MAX_VERTS      16
#define TRAJ_MAX_OBSTACLES  12
#define TRAJ_MAX_CONSTRAINTS 256

typedef struct {
    float x, y, z, pad;
} Vec3f;

typedef struct {
    Vec3f verts[TRAJ_MAX_VERTS];
    int32_t num_verts;
    Vec3f aabb_min;
    Vec3f aabb_max;
} ConvexPolytope;

typedef struct {
    double a[TRAJ_NUM_LINKS];       /* link length along X */
    double d[TRAJ_NUM_LINKS];       /* joint offset along Z */
    double alpha[TRAJ_NUM_LINKS];   /* link twist around X */
    double q_min[TRAJ_DOF];
    double q_max[TRAJ_DOF];
    ConvexPolytope local_hulls[TRAJ_NUM_LINKS];
} RobotArmModel;

typedef struct {
    double T[16];                   /* 4x4 homogeneous transform (row-major) */
    double origin[3];               /* Joint origin in world frame */
    double axis[3];                 /* Joint revolute Z-axis in world frame */
} LinkFrame;

typedef struct {
    LinkFrame frames[TRAJ_NUM_LINKS];
    ConvexPolytope world_hulls[TRAJ_NUM_LINKS];
} ArmState;

typedef struct {
    double signed_dist;             /* >0 separated, <=0 penetrating (EPA) */
    double normal[3];               /* Unit vector from obstacle toward link */
    double p_link[3];               /* Witness point on swept link hull */
    double p_obs[3];                /* Witness point on obstacle */
    double alpha;                   /* Continuous time blend in [0, 1] */
    bool penetrating;
} GjkSweptResult;

typedef struct {
    ConvexPolytope obstacles[TRAJ_MAX_OBSTACLES];
    int32_t num_obstacles;
    double q_start[TRAJ_DOF];
    double q_goal[TRAJ_DOF];
    double d_safe;
    double d_check;
} PlanningScenario;

typedef struct {
    double initial_smooth_cost;
    double final_smooth_cost;
    double initial_min_clearance;
    double final_min_clearance;
    double final_max_violation;
    int32_t total_sqp_iters;
    int32_t total_qp_iters;
    int32_t total_gjk_calls;
    int32_t total_epa_calls;
} PlanStats;

static inline float vec3_dot_relaxed(const Vec3f *a, const Vec3f *b) {
    v128_t va = wasm_v128_load(a);
    v128_t vb = wasm_v128_load(b);
    v128_t p = wasm_f32x4_relaxed_madd(va, vb, wasm_f32x4_splat(0.0f));
    return wasm_f32x4_extract_lane(p, 0)
         + wasm_f32x4_extract_lane(p, 1)
         + wasm_f32x4_extract_lane(p, 2);
}

#endif /* TRAJOPT_TYPES_H */
