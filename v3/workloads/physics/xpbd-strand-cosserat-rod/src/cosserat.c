#include "cosserat.h"

static inline RodVec3 v_add(RodVec3 a, RodVec3 b) { return (RodVec3){a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline RodVec3 v_sub(RodVec3 a, RodVec3 b) { return (RodVec3){a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline RodVec3 v_scale(RodVec3 a, double s) { return (RodVec3){a.x * s, a.y * s, a.z * s}; }
static inline double v_dot(RodVec3 a, RodVec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline RodVec3 v_cross(RodVec3 a, RodVec3 b) {
    return (RodVec3){a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}
static inline double v_norm(RodVec3 a) { return sqrt(v_dot(a, a)); }
static inline RodVec3 v_normed(RodVec3 a) {
    double n = v_norm(a);
    return (n > 1e-14) ? v_scale(a, 1.0 / n) : (RodVec3){0.0, 0.0, 1.0};
}

static inline RodQuat q_norm(RodQuat q) {
    double n = sqrt(q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z);
    if (n > 1e-14) {
        double inv = 1.0 / n;
        return (RodQuat){q.w * inv, q.x * inv, q.y * inv, q.z * inv};
    }
    return (RodQuat){1.0, 0.0, 0.0, 0.0};
}

static inline RodQuat q_conj(RodQuat q) {
    return (RodQuat){q.w, -q.x, -q.y, -q.z};
}

static inline RodQuat q_mul(RodQuat a, RodQuat b) {
    return (RodQuat){
        a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
        a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w
    };
}

/* d_3 = q * e_3 * q^* (world-space tangent director of Cosserat frame) */
static inline RodVec3 q_director3(RodQuat q) {
    return (RodVec3){
        2.0 * (q.x * q.z + q.w * q.y),
        2.0 * (q.y * q.z - q.w * q.x),
        q.w * q.w - q.x * q.x - q.y * q.y + q.z * q.z
    };
}

/* Builds initial Bishop parallel-transport quaternion frames along centerline */
static void init_frames_from_positions(CosseratRod *rod) {
    RodVec3 prev_d3 = {0.0, 0.0, 1.0};
    RodQuat cur_q = {1.0, 0.0, 0.0, 0.0};
    for (int i = 0; i < rod->n_elems; i++) {
        RodVec3 seg = v_sub(rod->pos[i + 1], rod->pos[i]);
        double len = v_norm(seg);
        rod->rest_len[i] = (len > 1e-9) ? len : 0.05;
        RodVec3 d3 = v_normed(seg);
        RodVec3 axis = v_cross(prev_d3, d3);
        double sin_a = v_norm(axis);
        double cos_a = v_dot(prev_d3, d3);
        if (sin_a > 1e-10) {
            RodVec3 u = v_scale(axis, 1.0 / sin_a);
            double half_sin = sqrt(0.5 * (1.0 - (cos_a > 1.0 ? 1.0 : (cos_a < -1.0 ? -1.0 : cos_a))));
            double half_cos = sqrt(0.5 * (1.0 + (cos_a > 1.0 ? 1.0 : (cos_a < -1.0 ? -1.0 : cos_a))));
            RodQuat dq = {half_cos, u.x * half_sin, u.y * half_sin, u.z * half_sin};
            cur_q = q_norm(q_mul(dq, cur_q));
        } else if (cos_a < 0.0) {
            cur_q = q_norm(q_mul((RodQuat){0.0, 1.0, 0.0, 0.0}, cur_q));
        }
        rod->q[i] = cur_q;
        rod->prev_q[i] = cur_q;
        prev_d3 = d3;
    }

    for (int i = 0; i < rod->n_elems - 1; i++) {
        RodQuat rel = q_mul(q_conj(rod->q[i]), rod->q[i + 1]);
        double s = (rel.w >= 0.0) ? 1.0 : -1.0;
        double l_bar = 0.5 * (rod->rest_len[i] + rod->rest_len[i + 1]);
        double scale = 2.0 * s / l_bar;
        rod->rest_darboux[i] = (RodVec3){rel.x * scale, rel.y * scale, rel.z * scale};
    }
}

static CosseratRod *alloc_rod(int n_nodes) {
    CosseratRod *r = (CosseratRod *)glorp_calloc(1, sizeof(CosseratRod));
    r->n_nodes = n_nodes;
    r->n_elems = n_nodes - 1;
    r->pos = (RodVec3 *)glorp_calloc((size_t)n_nodes, sizeof(RodVec3));
    r->prev_pos = (RodVec3 *)glorp_calloc((size_t)n_nodes, sizeof(RodVec3));
    r->vel = (RodVec3 *)glorp_calloc((size_t)n_nodes, sizeof(RodVec3));
    r->inv_mass = (double *)glorp_calloc((size_t)n_nodes, sizeof(double));
    r->q = (RodQuat *)glorp_calloc((size_t)r->n_elems, sizeof(RodQuat));
    r->prev_q = (RodQuat *)glorp_calloc((size_t)r->n_elems, sizeof(RodQuat));
    r->omega = (RodVec3 *)glorp_calloc((size_t)r->n_elems, sizeof(RodVec3));
    r->inv_inertia = (double *)glorp_calloc((size_t)r->n_elems, sizeof(double));
    r->rest_len = (double *)glorp_calloc((size_t)r->n_elems, sizeof(double));
    r->rest_darboux = (RodVec3 *)glorp_calloc((size_t)(r->n_elems > 1 ? r->n_elems - 1 : 1), sizeof(RodVec3));
    r->max_stretch_limit = 0.45;
    return r;
}

__attribute__((export_name("cosserat_solve_substep_c")))
int32_t cosserat_solve_substep_c(CosseratRod *rod, double dt, int32_t iters) {
    int nn = rod->n_nodes;
    int ne = rod->n_elems;
    int nj = ne - 1;

    RodVec3 gravity = {0.0, -9.81, 0.0};
    rod_simd_predict_positions(rod->pos, rod->prev_pos, rod->vel, rod->inv_mass, gravity, dt, nn);

    for (int i = 0; i < ne; i++) {
        rod->prev_q[i] = rod->q[i];
        if (rod->inv_inertia[i] > 0.0) {
            RodQuat wq = {0.0, rod->omega[i].x, rod->omega[i].y, rod->omega[i].z};
            RodQuat dq = q_mul(wq, rod->q[i]);
            rod->q[i] = q_norm((RodQuat){
                rod->q[i].w + 0.5 * dt * dq.w,
                rod->q[i].x + 0.5 * dt * dq.x,
                rod->q[i].y + 0.5 * dt * dq.y,
                rod->q[i].z + 0.5 * dt * dq.z
            });
        }
    }

    double inv_dt2 = 1.0 / (dt * dt);
    double *darb_curr = (double *)glorp_malloc((size_t)(nj > 0 ? nj : 1) * 3 * sizeof(double));
    double *signs = (double *)glorp_malloc((size_t)(nj > 0 ? nj : 1) * sizeof(double));
    RodVec3 *lam_ss = (RodVec3 *)glorp_calloc((size_t)ne, sizeof(RodVec3));
    RodVec3 *lam_bt = (RodVec3 *)glorp_calloc((size_t)(nj > 0 ? nj : 1), sizeof(RodVec3));

    double a_ss = rod->alpha_stretch * inv_dt2;
    double a_bt = rod->alpha_bend * inv_dt2;
    double a_tw = rod->alpha_twist * inv_dt2;

    for (int it = 0; it < iters; it++) {
        /* 1. Stretch-shear XPBD constraint per rod element */
        for (int i = 0; i < ne; i++) {
            double li = rod->rest_len[i];
            double w0 = rod->inv_mass[i];
            double w1 = rod->inv_mass[i + 1];
            double wq = rod->inv_inertia[i];
            double denom = (w0 + w1) / (li * li) + 4.0 * wq + a_ss;
            if (denom <= 1e-18) continue;

            RodVec3 d3 = q_director3(rod->q[i]);
            RodVec3 C = v_sub(v_scale(v_sub(rod->pos[i + 1], rod->pos[i]), 1.0 / li), d3);

            /* Check extreme stretch on first iteration -> throw Wasm exception for substep refinement */
            if (it == 0 && v_norm(C) > rod->max_stretch_limit && dt > 0.007) {
                rod->overstretch_recoveries++;
                /* Roll back predicted step cleanly before throwing */
                for (int k = 0; k < nn; k++) rod->pos[k] = rod->prev_pos[k];
                for (int k = 0; k < ne; k++) rod->q[k] = rod->prev_q[k];
                rod_throw_overstretch(-1);
            }

            RodVec3 dlam = {
                (-C.x - a_ss * lam_ss[i].x) / denom,
                (-C.y - a_ss * lam_ss[i].y) / denom,
                (-C.z - a_ss * lam_ss[i].z) / denom
            };
            lam_ss[i] = v_add(lam_ss[i], dlam);

            if (w0 > 0.0) rod->pos[i] = v_sub(rod->pos[i], v_scale(dlam, w0 / li));
            if (w1 > 0.0) rod->pos[i + 1] = v_add(rod->pos[i + 1], v_scale(dlam, w1 / li));

            if (wq > 0.0) {
                /* Orientation correction: dq = -2 * wq * (dlam x e3_quat) * q_e3 */
                RodQuat q_e3 = {rod->q[i].z, rod->q[i].y, -rod->q[i].x, -rod->q[i].w};
                RodQuat lam_q = {0.0, dlam.x, dlam.y, dlam.z};
                RodQuat dq = q_mul(lam_q, q_e3);
                rod->q[i] = q_norm((RodQuat){
                    rod->q[i].w + wq * dq.w,
                    rod->q[i].x + wq * dq.x,
                    rod->q[i].y + wq * dq.y,
                    rod->q[i].z + wq * dq.z
                });
            }
        }

        /* 2. Bend-twist Darboux vector XPBD constraint across adjacent frames */
        for (int i = 0; i < nj; i++) {
            double l_bar = 0.5 * (rod->rest_len[i] + rod->rest_len[i + 1]);
            RodQuat rel = q_mul(q_conj(rod->q[i]), rod->q[i + 1]);
            double inv_l = 2.0 / l_bar;
            darb_curr[i * 3 + 0] = rel.x * inv_l;
            darb_curr[i * 3 + 1] = rel.y * inv_l;
            darb_curr[i * 3 + 2] = rel.z * inv_l;
        }
        if (nj > 0) {
            rod_simd_hemisphere_sign(darb_curr, (const double *)rod->rest_darboux, signs, nj);
        }

        for (int i = 0; i < nj; i++) {
            double l_bar = 0.5 * (rod->rest_len[i] + rod->rest_len[i + 1]);
            double wq0 = rod->inv_inertia[i];
            double wq1 = rod->inv_inertia[i + 1];
            double k_geom = (wq0 + wq1) / (l_bar * l_bar);
            double denom_xy = k_geom + a_bt;
            double denom_z = k_geom + a_tw;
            if (denom_xy <= 1e-18) continue;

            double s = signs[i];
            RodVec3 C = {
                darb_curr[i * 3 + 0] - s * rod->rest_darboux[i].x,
                darb_curr[i * 3 + 1] - s * rod->rest_darboux[i].y,
                darb_curr[i * 3 + 2] - s * rod->rest_darboux[i].z
            };
            RodVec3 dlam = {
                (-C.x - a_bt * lam_bt[i].x) / denom_xy,
                (-C.y - a_bt * lam_bt[i].y) / denom_xy,
                (-C.z - a_tw * lam_bt[i].z) / denom_z
            };
            lam_bt[i] = v_add(lam_bt[i], dlam);

            /* Apply dual-frame quaternion updates along Darboux gradient */
            RodQuat dl_q = {0.0, dlam.x / l_bar, dlam.y / l_bar, dlam.z / l_bar};
            if (wq0 > 0.0) {
                RodQuat dq0 = q_mul(rod->q[i + 1], dl_q);
                rod->q[i] = q_norm((RodQuat){
                    rod->q[i].w - wq0 * dq0.w,
                    rod->q[i].x - wq0 * dq0.x,
                    rod->q[i].y - wq0 * dq0.y,
                    rod->q[i].z - wq0 * dq0.z
                });
            }
            if (wq1 > 0.0) {
                RodQuat dq1 = q_mul(rod->q[i], dl_q);
                rod->q[i + 1] = q_norm((RodQuat){
                    rod->q[i + 1].w + wq1 * dq1.w,
                    rod->q[i + 1].x + wq1 * dq1.x,
                    rod->q[i + 1].y + wq1 * dq1.y,
                    rod->q[i + 1].z + wq1 * dq1.z
                });
            }
        }

        /* 3. Obstacle sphere & ground floor collision constraints (branch-hinted fast cull) */
        for (int i = 0; i < nn; i++) {
            if (rod->inv_mass[i] <= 0.0) continue;
            if (rod->has_sphere) {
                RodVec3 diff = v_sub(rod->pos[i], rod->sphere_center);
                if (rod_hint_sphere_cull(diff.x, diff.y, diff.z, rod->sphere_radius)) {
                    double dist = v_norm(diff);
                    if (dist < rod->sphere_radius && dist > 1e-12) {
                        RodVec3 nrm = v_scale(diff, 1.0 / dist);
                        rod->pos[i] = v_add(rod->sphere_center, v_scale(nrm, rod->sphere_radius));
                    }
                }
            }
            if (rod->has_floor && rod->pos[i].y < rod->floor_y) {
                rod->pos[i].y = rod->floor_y;
            }
        }
    }

    /* Update linear & angular velocities from XPBD position/quaternion deltas */
    double inv_dt = 1.0 / dt;
    for (int i = 0; i < nn; i++) {
        if (rod->inv_mass[i] > 0.0) {
            rod->vel[i] = v_scale(v_sub(rod->pos[i], rod->prev_pos[i]), inv_dt * 0.996);
        }
    }
    for (int i = 0; i < ne; i++) {
        if (rod->inv_inertia[i] > 0.0) {
            RodQuat dq = q_mul(rod->q[i], q_conj(rod->prev_q[i]));
            double s = (dq.w >= 0.0) ? (2.0 * inv_dt * 0.992) : (-2.0 * inv_dt * 0.992);
            rod->omega[i] = (RodVec3){dq.x * s, dq.y * s, dq.z * s};
        }
    }

    /* Accumulate instantaneous stretch & bend-twist energies */
    double e_str = 0.0, e_bnd = 0.0;
    for (int i = 0; i < ne; i++) {
        RodVec3 C = v_sub(v_scale(v_sub(rod->pos[i + 1], rod->pos[i]), 1.0 / rod->rest_len[i]), q_director3(rod->q[i]));
        e_str += v_dot(C, C);
    }
    for (int i = 0; i < nj; i++) {
        double l_bar = 0.5 * (rod->rest_len[i] + rod->rest_len[i + 1]);
        RodQuat rel = q_mul(q_conj(rod->q[i]), rod->q[i + 1]);
        double s = (rel.w >= 0.0) ? 1.0 : -1.0;
        RodVec3 om = v_scale((RodVec3){rel.x, rel.y, rel.z}, 2.0 * s / l_bar);
        RodVec3 diff = v_sub(om, rod->rest_darboux[i]);
        e_bnd += v_dot(diff, diff);
    }
    rod->total_stretch_energy = e_str;
    rod->total_bend_energy = e_bnd;
    return 0;
}

CosseratRod *create_curly_hair_strand(int strand_id, int n_nodes) {
    CosseratRod *r = alloc_rod(n_nodes);
    double ang0 = (double)strand_id * 1.04719755;
    double helix_r = 0.045;
    double pitch = 0.032;
    for (int i = 0; i < n_nodes; i++) {
        double t = (double)i * 0.72 + ang0;
        r->pos[i] = (RodVec3){
            0.28 * cos(ang0) + helix_r * cos(t),
            0.45 - (double)i * pitch,
            0.28 * sin(ang0) + helix_r * sin(t)
        };
        r->inv_mass[i] = (i == 0) ? 0.0 : 12.0;
    }
    for (int i = 0; i < r->n_elems; i++) {
        r->inv_inertia[i] = (i == 0) ? 0.0 : 28.0;
    }
    init_frames_from_positions(r);
    r->alpha_stretch = 1.0e-5;
    r->alpha_shear = 2.0e-5;
    r->alpha_bend = 1.5e-3;
    r->alpha_twist = 2.0e-3;
    r->has_sphere = 1;
    r->sphere_center = (RodVec3){0.0, 0.22, 0.0};
    r->sphere_radius = 0.25;
    r->has_floor = 1;
    r->floor_y = -0.35;
    /* Give initial lateral swing velocity */
    for (int i = 1; i < n_nodes; i++) {
        r->vel[i] = (RodVec3){0.9 * cos(ang0 + 0.5), -0.3, 0.9 * sin(ang0 + 0.5)};
    }
    return r;
}

CosseratRod *create_surgical_suture(int n_nodes) {
    CosseratRod *r = alloc_rod(n_nodes);
    for (int i = 0; i < n_nodes; i++) {
        double u = (double)i / (double)(n_nodes - 1);
        double ang = u * 4.2;
        r->pos[i] = (RodVec3){
            0.18 * cos(ang) + 0.35 * u,
            0.25 + 0.14 * sin(ang),
            0.18 * sin(ang)
        };
        r->inv_mass[i] = (i == 0 || i == n_nodes - 1) ? 0.0 : 25.0;
    }
    for (int i = 0; i < r->n_elems; i++) {
        r->inv_inertia[i] = (i == 0) ? 0.0 : 45.0;
    }
    init_frames_from_positions(r);
    r->alpha_stretch = 1.0e-6;
    r->alpha_shear = 5.0e-6;
    r->alpha_bend = 8.0e-4;
    r->alpha_twist = 4.0e-4;
    r->has_floor = 1;
    r->floor_y = 0.0;
    r->max_stretch_limit = 0.18; /* trigger exception-handled substep split during pull */
    return r;
}

CosseratRod *create_flexible_hose(int n_nodes) {
    CosseratRod *r = alloc_rod(n_nodes);
    for (int i = 0; i < n_nodes; i++) {
        double u = (double)i * 0.075;
        r->pos[i] = (RodVec3){u, 0.55 - 0.12 * sin(u * 2.5), 0.08 * cos(u * 3.0)};
        r->inv_mass[i] = (i < 2) ? 0.0 : 4.5;
    }
    for (int i = 0; i < r->n_elems; i++) {
        r->inv_inertia[i] = (i == 0) ? 0.0 : 9.0;
    }
    init_frames_from_positions(r);
    r->alpha_stretch = 2.0e-6;
    r->alpha_shear = 5.0e-6;
    r->alpha_bend = 2.5e-4;
    r->alpha_twist = 1.2e-4;
    r->has_floor = 1;
    r->floor_y = 0.0;
    return r;
}
