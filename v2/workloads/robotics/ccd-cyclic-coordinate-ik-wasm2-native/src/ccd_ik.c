#include "ccd_ik.h"
#include "glorp_shim.h"
#include <math.h>

static inline ccd_vec3_t v3_add(ccd_vec3_t a, ccd_vec3_t b) {
    return (ccd_vec3_t){a.x + b.x, a.y + b.y, a.z + b.z};
}

static inline ccd_vec3_t v3_sub(ccd_vec3_t a, ccd_vec3_t b) {
    return (ccd_vec3_t){a.x - b.x, a.y - b.y, a.z - b.z};
}

static inline ccd_vec3_t v3_scale(ccd_vec3_t a, double s) {
    return (ccd_vec3_t){a.x * s, a.y * s, a.z * s};
}

static inline double v3_dot(ccd_vec3_t a, ccd_vec3_t b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

static inline ccd_vec3_t v3_cross(ccd_vec3_t a, ccd_vec3_t b) {
    return (ccd_vec3_t){
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}

static inline double v3_norm(ccd_vec3_t a) {
    return sqrt(v3_dot(a, a));
}

static inline ccd_vec3_t v3_normalize(ccd_vec3_t a) {
    double n = v3_norm(a);
    if (n < 1e-12) return (ccd_vec3_t){0.0, 0.0, 1.0};
    return v3_scale(a, 1.0 / n);
}

static inline double clamp_d(double x, double lo, double hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

static inline ccd_quat_t q_mul(ccd_quat_t a, ccd_quat_t b) {
    return (ccd_quat_t){
        a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
        a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w
    };
}

static inline ccd_quat_t q_from_axis_angle(ccd_vec3_t axis, double angle) {
    double half = 0.5 * angle;
    double s = sin(half);
    return (ccd_quat_t){cos(half), axis.x * s, axis.y * s, axis.z * s};
}

static inline ccd_quat_t q_norm(ccd_quat_t q) {
    double n = sqrt(q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z);
    if (n < 1e-15) return (ccd_quat_t){1.0, 0.0, 0.0, 0.0};
    double inv = 1.0 / n;
    return (ccd_quat_t){q.w * inv, q.x * inv, q.y * inv, q.z * inv};
}

static inline ccd_vec3_t q_rotate(ccd_quat_t q, ccd_vec3_t v) {
    ccd_vec3_t u = {q.x, q.y, q.z};
    ccd_vec3_t uv = v3_cross(u, v);
    ccd_vec3_t uuv = v3_cross(u, uv);
    return v3_add(v, v3_add(v3_scale(uv, 2.0 * q.w), v3_scale(uuv, 2.0)));
}

void ccd_fk(
    const ccd_chain_t *chain,
    const double *angles,
    ccd_vec3_t *joint_world_pos,
    ccd_vec3_t *joint_world_axis,
    ccd_vec3_t *out_ee_pos,
    ccd_vec3_t *out_ee_dir
) {
    ccd_vec3_t pos = {0.0, 0.0, 0.0};
    ccd_quat_t rot = {1.0, 0.0, 0.0, 0.0};

    for (uint32_t i = 0; i < chain->num_joints; i++) {
        const ccd_joint_t *j = &chain->joints[i];
        pos = v3_add(pos, q_rotate(rot, j->local_offset));
        if (joint_world_pos) joint_world_pos[i] = pos;

        ccd_vec3_t ax = v3_normalize(q_rotate(rot, j->local_axis));
        if (joint_world_axis) joint_world_axis[i] = ax;

        ccd_quat_t qj = q_from_axis_angle(j->local_axis, angles[i]);
        rot = q_norm(q_mul(rot, qj));
    }

    if (out_ee_pos) {
        *out_ee_pos = v3_add(pos, q_rotate(rot, chain->ee_local_offset));
    }
    if (out_ee_dir) {
        *out_ee_dir = v3_normalize(q_rotate(rot, (ccd_vec3_t){0.0, 0.0, 1.0}));
    }
}

ccd_result_t ccd_solve(
    const ccd_chain_t *chain,
    double *angles,
    const ccd_solve_opts_t *opts
) {
    ccd_result_t res;
    res.iters_used = 0;
    res.converged = false;

    uint32_t n = chain->num_joints;
    if (n == 0 || n > CCD_MAX_JOINTS) {
        res.pos_err = 1e9;
        res.ori_err = 1e9;
        return res;
    }

    ccd_vec3_t *j_pos = (ccd_vec3_t *)glorp_malloc(sizeof(ccd_vec3_t) * n);
    ccd_vec3_t *j_axis = (ccd_vec3_t *)glorp_malloc(sizeof(ccd_vec3_t) * n);
    ccd_vec3_t ee_pos = {0.0, 0.0, 0.0};
    ccd_vec3_t ee_dir = {0.0, 0.0, 1.0};
    ccd_vec3_t tgt_dir = v3_normalize(opts->target_dir);

    for (uint32_t i = 0; i < n; i++) {
        angles[i] = clamp_d(angles[i], chain->joints[i].min_angle, chain->joints[i].max_angle);
    }

    for (uint32_t iter = 0; iter < opts->max_iters; iter++) {
        ccd_fk(chain, angles, j_pos, j_axis, &ee_pos, &ee_dir);
        double pos_err = v3_norm(v3_sub(opts->target_pos, ee_pos));
        double ori_dot = clamp_d(v3_dot(ee_dir, tgt_dir), -1.0, 1.0);
        double ori_err = 1.0 - ori_dot;

        if (pos_err <= opts->pos_tol && (opts->ori_weight <= 0.0 || ori_err <= 5e-3)) {
            res.iters_used = iter;
            res.pos_err = pos_err;
            res.ori_err = ori_err;
            res.converged = true;
            res.ee_pos = ee_pos;
            res.ee_dir = ee_dir;
            return res;
        }

        /* Sweep from wrist (n - 1) down to base (0) */
        for (int32_t idx = (int32_t)n - 1; idx >= 0; idx--) {
            uint32_t i = (uint32_t)idx;
            const ccd_joint_t *j = &chain->joints[i];

            ccd_fk(chain, angles, j_pos, j_axis, &ee_pos, &ee_dir);

            ccd_vec3_t p = j_pos[i];
            ccd_vec3_t ax = j_axis[i];
            ccd_vec3_t r_cur = v3_sub(ee_pos, p);
            ccd_vec3_t r_tgt = v3_sub(opts->target_pos, p);

            /* Project vectors onto plane perpendicular to joint axis ax */
            ccd_vec3_t pc = v3_sub(r_cur, v3_scale(ax, v3_dot(r_cur, ax)));
            ccd_vec3_t pt = v3_sub(r_tgt, v3_scale(ax, v3_dot(r_tgt, ax)));
            double nc = v3_norm(pc);
            double nt = v3_norm(pt);

            double delta_pos = 0.0;
            if (nc > 1e-7 && nt > 1e-7) {
                ccd_vec3_t u_c = v3_scale(pc, 1.0 / nc);
                ccd_vec3_t u_t = v3_scale(pt, 1.0 / nt);
                double sin_a = v3_dot(ax, v3_cross(u_c, u_t));
                double cos_a = v3_dot(u_c, u_t);
                delta_pos = atan2(sin_a, cos_a);
            }

            /* Optional tool-axis orientation term projected onto joint axis */
            double delta_ori = 0.0;
            if (opts->ori_weight > 0.0) {
                ccd_vec3_t ec = v3_sub(ee_dir, v3_scale(ax, v3_dot(ee_dir, ax)));
                ccd_vec3_t et = v3_sub(tgt_dir, v3_scale(ax, v3_dot(tgt_dir, ax)));
                double nec = v3_norm(ec);
                double net = v3_norm(et);
                if (nec > 1e-6 && net > 1e-6) {
                    ccd_vec3_t uc = v3_scale(ec, 1.0 / nec);
                    ccd_vec3_t ut = v3_scale(et, 1.0 / net);
                    delta_ori = atan2(v3_dot(ax, v3_cross(uc, ut)), v3_dot(uc, ut));
                }
            }

            double w_sum = opts->pos_weight + opts->ori_weight;
            double raw_delta = (w_sum > 1e-12)
                ? (opts->pos_weight * delta_pos + opts->ori_weight * delta_ori) / w_sum
                : delta_pos;

            /* Damped update + vanishing comfort-pose regularization */
            double err_cur = v3_norm(v3_sub(opts->target_pos, ee_pos));
            double reg_scale = clamp_d(err_cur * 2.0, 0.0, 1.0);
            double reg = 0.015 * reg_scale * (j->rest_angle - angles[i]);
            double delta = j->damping * (raw_delta + reg);
            delta = clamp_d(delta, -j->max_step_rad, j->max_step_rad);

            angles[i] = clamp_d(angles[i] + delta, j->min_angle, j->max_angle);
        }
        res.iters_used = iter + 1;
    }

    ccd_fk(chain, angles, j_pos, j_axis, &ee_pos, &ee_dir);
    res.pos_err = v3_norm(v3_sub(opts->target_pos, ee_pos));
    res.ori_err = 1.0 - clamp_d(v3_dot(ee_dir, tgt_dir), -1.0, 1.0);
    res.ee_pos = ee_pos;
    res.ee_dir = ee_dir;
    res.converged = (res.pos_err <= opts->pos_tol);
    return res;
}
