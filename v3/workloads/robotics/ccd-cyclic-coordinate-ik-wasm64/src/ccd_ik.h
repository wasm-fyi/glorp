#ifndef CCD_IK_H
#define CCD_IK_H

#include <stdint.h>
#include <stdbool.h>

#define CCD_MAX_JOINTS 12

typedef struct {
    double x, y, z;
} ccd_vec3_t;

typedef struct {
    double w, x, y, z;
} ccd_quat_t;

typedef struct {
    ccd_vec3_t local_offset;   /* Translation from parent joint to this joint */
    ccd_vec3_t local_axis;     /* Unit rotation axis in local joint frame */
    double min_angle;          /* Lower joint limit (rad) */
    double max_angle;          /* Upper joint limit (rad) */
    double damping;            /* Damping factor in (0, 1] */
    double max_step_rad;       /* Per-iteration angle clamp (rad) */
    double rest_angle;         /* Preferred comfort angle for regularization */
} ccd_joint_t;

typedef struct {
    uint32_t num_joints;
    ccd_joint_t joints[CCD_MAX_JOINTS];
    ccd_vec3_t ee_local_offset; /* End-effector offset from last joint */
} ccd_chain_t;

typedef struct {
    ccd_vec3_t target_pos;
    ccd_vec3_t target_dir;     /* Desired end-effector tool Z-axis (unit) */
    double pos_weight;
    double ori_weight;         /* 0.0 for position-only, >0 for pose alignment */
    double pos_tol;
    uint32_t max_iters;
} ccd_solve_opts_t;

typedef struct {
    uint32_t iters_used;
    double pos_err;
    double ori_err;
    bool converged;
    ccd_vec3_t ee_pos;
    ccd_vec3_t ee_dir;
} ccd_result_t;

void ccd_fk(
    const ccd_chain_t *chain,
    const double *angles,
    ccd_vec3_t *joint_world_pos,
    ccd_vec3_t *joint_world_axis,
    ccd_vec3_t *out_ee_pos,
    ccd_vec3_t *out_ee_dir
);

ccd_result_t ccd_solve(
    const ccd_chain_t *chain,
    double *angles,
    const ccd_solve_opts_t *opts
);

#endif
