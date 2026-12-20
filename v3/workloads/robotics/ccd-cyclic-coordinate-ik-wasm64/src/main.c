#include "ccd_ik.h"
#include "glorp_shim.h"
#include <math.h>

static inline uint64_t quantize_d(double v, double scale) {
    return (uint64_t)(int64_t)(v * scale);
}

static ccd_chain_t build_6dof_arm(void) {
    ccd_chain_t c;
    c.num_joints = 6;
    c.ee_local_offset = (ccd_vec3_t){0.0, 0.0, 0.14};

    /* 0: Base yaw */
    c.joints[0] = (ccd_joint_t){{0.0, 0.0, 0.18}, {0.0, 0.0, 1.0}, -2.8, 2.8, 0.75, 0.35, 0.0};
    /* 1: Shoulder pitch */
    c.joints[1] = (ccd_joint_t){{0.0, 0.0, 0.12}, {0.0, 1.0, 0.0}, -1.9, 1.9, 0.80, 0.30, 0.4};
    /* 2: Upper arm -> Elbow pitch */
    c.joints[2] = (ccd_joint_t){{0.0, 0.0, 0.42}, {0.0, 1.0, 0.0}, -2.4, 2.4, 0.85, 0.35, 0.8};
    /* 3: Forearm roll */
    c.joints[3] = (ccd_joint_t){{0.0, 0.0, 0.20}, {0.0, 0.0, 1.0}, -2.9, 2.9, 0.70, 0.40, 0.0};
    /* 4: Wrist pitch */
    c.joints[4] = (ccd_joint_t){{0.0, 0.0, 0.18}, {0.0, 1.0, 0.0}, -2.0, 2.0, 0.85, 0.40, 0.3};
    /* 5: Wrist roll */
    c.joints[5] = (ccd_joint_t){{0.0, 0.0, 0.08}, {1.0, 0.0, 0.0}, -3.0, 3.0, 0.75, 0.45, 0.0};
    return c;
}

static ccd_chain_t build_7dof_arm(void) {
    ccd_chain_t c;
    c.num_joints = 7;
    c.ee_local_offset = (ccd_vec3_t){0.0, 0.0, 0.12};

    c.joints[0] = (ccd_joint_t){{0.0, 0.0, 0.20}, {0.0, 0.0, 1.0}, -2.9, 2.9, 0.75, 0.35, 0.0};
    c.joints[1] = (ccd_joint_t){{0.0, 0.0, 0.10}, {0.0, 1.0, 0.0}, -2.0, 2.0, 0.80, 0.30, 0.3};
    c.joints[2] = (ccd_joint_t){{0.0, 0.0, 0.22}, {0.0, 0.0, 1.0}, -2.8, 2.8, 0.70, 0.35, 0.0};
    c.joints[3] = (ccd_joint_t){{0.0, 0.0, 0.20}, {0.0, 1.0, 0.0}, -2.1, 2.1, 0.85, 0.35, 0.9};
    c.joints[4] = (ccd_joint_t){{0.0, 0.0, 0.20}, {0.0, 0.0, 1.0}, -2.9, 2.9, 0.70, 0.40, 0.0};
    c.joints[5] = (ccd_joint_t){{0.0, 0.0, 0.18}, {0.0, 1.0, 0.0}, -2.0, 2.0, 0.85, 0.40, 0.2};
    c.joints[6] = (ccd_joint_t){{0.0, 0.0, 0.08}, {0.0, 0.0, 1.0}, -3.0, 3.0, 0.75, 0.45, 0.0};
    return c;
}

static uint32_t verify_kats(uint64_t *checksum) {
    ccd_chain_t arm6 = build_6dof_arm();
    double q[CCD_MAX_JOINTS] = {0};

    /* KAT 1: Zero configuration end-effector height = sum of all Z offsets */
    ccd_vec3_t ee_pos, ee_dir;
    ccd_fk(&arm6, q, NULL, NULL, &ee_pos, &ee_dir);
    double expected_z = 0.18 + 0.12 + 0.42 + 0.20 + 0.18 + 0.08 + 0.14;
    if (fabs(ee_pos.x) > 1e-10 || fabs(ee_pos.y) > 1e-10 || fabs(ee_pos.z - expected_z) > 1e-10) {
        return 1;
    }

    /* KAT 2: Reachable position IK convergence (< 1e-5 m) */
    double q_gt[CCD_MAX_JOINTS] = {0.45, 0.55, 0.75, -0.3, 0.45, 0.2, 0.0};
    ccd_vec3_t tgt_pos, tgt_dir;
    ccd_fk(&arm6, q_gt, NULL, NULL, &tgt_pos, &tgt_dir);

    for (uint32_t i = 0; i < 6; i++) q[i] = 0.1;
    ccd_solve_opts_t opts = {
        .target_pos = tgt_pos,
        .target_dir = tgt_dir,
        .pos_weight = 1.0,
        .ori_weight = 0.0,
        .pos_tol = 1e-5,
        .max_iters = 200
    };
    ccd_result_t r = ccd_solve(&arm6, q, &opts);
    if (!r.converged || r.pos_err > 1e-5) {
        return 2;
    }

    /* KAT 3: Unreachable far target must still respect joint limits */
    opts.target_pos = (ccd_vec3_t){2.5, -1.8, 0.4};
    opts.ori_weight = 0.0;
    opts.max_iters = 60;
    ccd_result_t r_far = ccd_solve(&arm6, q, &opts);
    for (uint32_t i = 0; i < arm6.num_joints; i++) {
        if (q[i] < arm6.joints[i].min_angle - 1e-12 || q[i] > arm6.joints[i].max_angle + 1e-12) {
            return 3;
        }
    }
    if (r_far.converged) return 4;

    *checksum = glorp_fnv1a64_u64(*checksum, quantize_d(r.ee_pos.x, 1e6));
    *checksum = glorp_fnv1a64_u64(*checksum, quantize_d(r.ee_pos.y, 1e6));
    *checksum = glorp_fnv1a64_u64(*checksum, quantize_d(r_far.pos_err, 1e5));
    return 0;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t checksum = glorp_fnv1a64_init();
    uint32_t kat_err = verify_kats(&checksum);
    if (kat_err != 0) {
        return 0xDEAD0000ULL | kat_err;
    }

    ccd_chain_t arm6 = build_6dof_arm();
    ccd_chain_t arm7 = build_7dof_arm();

    double q6[CCD_MAX_JOINTS] = {0.0, 0.3, 0.6, 0.0, 0.4, 0.0};
    double q7[CCD_MAX_JOINTS] = {0.0, 0.2, 0.0, 0.8, 0.0, 0.3, 0.0};

    /* Track 32 continuous circular + pick-and-place waypoints on 6-DOF arm */
    for (uint32_t step = 0; step < 32; step++) {
        double theta = (double)step * (2.0 * M_PI / 32.0);
        double rad = 0.42 + 0.14 * sin(theta * 2.0);
        ccd_solve_opts_t opts = {
            .target_pos = {rad * cos(theta), rad * sin(theta), 0.58 + 0.18 * cos(theta * 3.0)},
            .target_dir = {0.35 * cos(theta), 0.35 * sin(theta), -0.92},
            .pos_weight = 1.0,
            .ori_weight = 0.22,
            .pos_tol = 5e-4,
            .max_iters = 80
        };
        ccd_result_t res = ccd_solve(&arm6, q6, &opts);
        checksum = glorp_fnv1a64_u64(checksum, (uint64_t)res.iters_used);
        checksum = glorp_fnv1a64_u64(checksum, quantize_d(res.pos_err, 1e5));
        checksum = glorp_fnv1a64_u64(checksum, quantize_d(res.ee_pos.x, 1e5));
        checksum = glorp_fnv1a64_u64(checksum, quantize_d(res.ee_pos.y, 1e5));
        checksum = glorp_fnv1a64_u64(checksum, quantize_d(res.ee_pos.z, 1e5));
    }

    /* Track 24 randomized reachable & boundary targets on 7-DOF redundant arm */
    uint64_t rng = 0x9e3779b97f4a7c15ULL;
    for (uint32_t k = 0; k < 24; k++) {
        double az = ((double)(glorp_splitmix64(&rng) % 628) - 314.0) * 0.01;
        double r = 0.35 + (double)(glorp_splitmix64(&rng) % 65) * 0.01;
        double z = 0.35 + (double)(glorp_splitmix64(&rng) % 75) * 0.01;
        ccd_solve_opts_t opts = {
            .target_pos = {r * cos(az), r * sin(az), z},
            .target_dir = {cos(az) * 0.4, sin(az) * 0.4, 0.9165},
            .pos_weight = 1.0,
            .ori_weight = 0.18,
            .pos_tol = 5e-4,
            .max_iters = 90
        };
        ccd_result_t res = ccd_solve(&arm7, q7, &opts);
        checksum = glorp_fnv1a64_u64(checksum, quantize_d(res.pos_err, 1e5));
        for (uint32_t j = 0; j < arm7.num_joints; j++) {
            checksum = glorp_fnv1a64_u64(checksum, quantize_d(q7[j], 1e4));
        }
    }

    return checksum;
}
