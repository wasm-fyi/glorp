#include "prismatic.h"
#include <string.h>

void rb_init_box(RigidBody *b, double mass, double hx, double hy, double hz, Vec3 pos, Quat q) {
    memset(b, 0, sizeof(*b));
    b->pos = pos;
    b->quat = quat_norm(q);
    b->inv_mass = (mass > 0.0) ? (1.0 / mass) : 0.0;
    if (mass > 0.0) {
        double ix = (1.0 / 3.0) * mass * (hy * hy + hz * hz);
        double iy = (1.0 / 3.0) * mass * (hx * hx + hz * hz);
        double iz = (1.0 / 3.0) * mass * (hx * hx + hy * hy);
        b->inv_inertia_body = v3(1.0 / ix, 1.0 / iy, 1.0 / iz);
    }
    rb_update_world_inertia(b);
}

void rb_init_static(RigidBody *b, Vec3 pos, Quat q) {
    memset(b, 0, sizeof(*b));
    b->pos = pos;
    b->quat = quat_norm(q);
    rb_update_world_inertia(b);
}

void rb_update_world_inertia(RigidBody *b) {
    if (b->inv_mass == 0.0) {
        memset(&b->inv_inertia_world, 0, sizeof(b->inv_inertia_world));
        return;
    }
    Mat3 R = quat_to_mat3(b->quat);
    /* I_w^-1 = R * diag(inv_inertia_body) * R^T */
    double d0 = b->inv_inertia_body.x;
    double d1 = b->inv_inertia_body.y;
    double d2 = b->inv_inertia_body.z;
    for (int r = 0; r < 3; ++r) {
        for (int c = 0; c < 3; ++c) {
            b->inv_inertia_world.m[r * 3 + c] =
                R.m[r * 3 + 0] * d0 * R.m[c * 3 + 0] +
                R.m[r * 3 + 1] * d1 * R.m[c * 3 + 1] +
                R.m[r * 3 + 2] * d2 * R.m[c * 3 + 2];
        }
    }
}

void prismatic_init(
    PrismaticJoint *j,
    int idx_a, const RigidBody *a,
    int idx_b, const RigidBody *b,
    Vec3 world_anchor, Vec3 world_axis,
    double min_slide, double max_slide,
    double stop_stiffness, double stop_damping
) {
    memset(j, 0, sizeof(*j));
    j->body_a = idx_a;
    j->body_b = idx_b;

    Vec3 u_w = v3_normed(world_axis);
    Quat qa_inv = quat_conj(a->quat);
    Quat qb_inv = quat_conj(b->quat);

    j->local_anchor_a = quat_rotate(qa_inv, v3_sub(world_anchor, a->pos));
    j->local_anchor_b = quat_rotate(qb_inv, v3_sub(world_anchor, b->pos));
    j->local_axis_a = v3_normed(quat_rotate(qa_inv, u_w));
    orthonormal_basis(j->local_axis_a, &j->local_t1_a, &j->local_t2_a);
    j->q_ref = quat_norm(quat_mul(qa_inv, b->quat));

    j->min_slide = min_slide;
    j->max_slide = max_slide;
    j->stop_stiffness = stop_stiffness;
    j->stop_damping = stop_damping;
}

void prismatic_build_jacobian(
    const PrismaticJoint *j,
    const RigidBody *bodies,
    PrismaticJacobian *jac
) {
    const RigidBody *A = &bodies[j->body_a];
    const RigidBody *B = &bodies[j->body_b];

    Vec3 r_a0 = quat_rotate(A->quat, j->local_anchor_a);
    Vec3 r_b = quat_rotate(B->quat, j->local_anchor_b);
    Vec3 p_a = v3_add(A->pos, r_a0);
    Vec3 p_b = v3_add(B->pos, r_b);
    Vec3 d = v3_sub(p_b, p_a);
    Vec3 r_a = v3_add(r_a0, d); /* p_b - pos_a */

    Vec3 u = v3_normed(quat_rotate(A->quat, j->local_axis_a));
    Vec3 t1 = v3_normed(quat_rotate(A->quat, j->local_t1_a));
    Vec3 t2 = v3_normed(quat_rotate(A->quat, j->local_t2_a));
    jac->axis_w = u;
    jac->slide = v3_dot(u, d);

    Vec3 v_pa = v3_add(A->vel, v3_cross(A->ang_vel, r_a));
    Vec3 v_pb = v3_add(B->vel, v3_cross(B->ang_vel, r_b));
    jac->slide_vel = v3_dot(u, v3_sub(v_pb, v_pa));

    /* Rows 0 & 1: perpendicular translational constraints t1 . d = 0, t2 . d = 0 */
    Vec3 perp[2] = {t1, t2};
    for (int k = 0; k < 2; ++k) {
        jac->j_va[k] = v3_neg(perp[k]);
        jac->j_wa[k] = v3_neg(v3_cross(r_a, perp[k]));
        jac->j_vb[k] = perp[k];
        jac->j_wb[k] = v3_cross(r_b, perp[k]);
        jac->pos_err[k] = v3_dot(perp[k], d);
    }

    /* Rows 2, 3, 4: 3D rotational lock (q_err = q_B * (q_A * q_ref)^*) */
    Quat q_target = quat_mul(A->quat, j->q_ref);
    Quat q_err = quat_mul(B->quat, quat_conj(q_target));
    if (q_err.w < 0.0) {
        q_err.w = -q_err.w; q_err.x = -q_err.x; q_err.y = -q_err.y; q_err.z = -q_err.z;
    }
    Vec3 rot_err = v3(2.0 * q_err.x, 2.0 * q_err.y, 2.0 * q_err.z);
    Vec3 axes[3] = {v3(1.0, 0.0, 0.0), v3(0.0, 1.0, 0.0), v3(0.0, 0.0, 1.0)};
    double errs[3] = {rot_err.x, rot_err.y, rot_err.z};
    for (int m = 0; m < 3; ++m) {
        jac->j_va[2 + m] = v3(0.0, 0.0, 0.0);
        jac->j_wa[2 + m] = v3_neg(axes[m]);
        jac->j_vb[2 + m] = v3(0.0, 0.0, 0.0);
        jac->j_wb[2 + m] = axes[m];
        jac->pos_err[2 + m] = errs[m];
    }
}

static int solve_linear_5x5(double A[5][5], double b[5], double x[5]) {
    for (int i = 0; i < 5; ++i) {
        int piv = i;
        double best = fabs(A[i][i]);
        for (int r = i + 1; r < 5; ++r) {
            double v = fabs(A[r][i]);
            if (v > best) { best = v; piv = r; }
        }
        if (best < 1e-14) return 0;
        if (piv != i) {
            for (int c = i; c < 5; ++c) {
                double tmp = A[i][c]; A[i][c] = A[piv][c]; A[piv][c] = tmp;
            }
            double tb = b[i]; b[i] = b[piv]; b[piv] = tb;
        }
        double inv_diag = 1.0 / A[i][i];
        for (int r = i + 1; r < 5; ++r) {
            double f = A[r][i] * inv_diag;
            for (int c = i; c < 5; ++c) A[r][c] -= f * A[i][c];
            b[r] -= f * b[i];
        }
    }
    for (int i = 4; i >= 0; --i) {
        double s = b[i];
        for (int c = i + 1; c < 5; ++c) s -= A[i][c] * x[c];
        x[i] = s / A[i][i];
    }
    return 1;
}

static void apply_impulse(RigidBody *A, RigidBody *B, Vec3 j_va, Vec3 j_wa, Vec3 j_vb, Vec3 j_wb, double lam) {
    if (A->inv_mass > 0.0) {
        A->vel = v3_add(A->vel, v3_scale(j_va, A->inv_mass * lam));
        A->ang_vel = v3_add(A->ang_vel, mat3_mul_vec(A->inv_inertia_world, v3_scale(j_wa, lam)));
    }
    if (B->inv_mass > 0.0) {
        B->vel = v3_add(B->vel, v3_scale(j_vb, B->inv_mass * lam));
        B->ang_vel = v3_add(B->ang_vel, mat3_mul_vec(B->inv_inertia_world, v3_scale(j_wb, lam)));
    }
}

void prismatic_step_system(
    RigidBody *bodies, int num_bodies,
    PrismaticJoint *joints, int num_joints,
    double dt, Vec3 gravity, int solver_iters
) {
    /* 1. Apply external forces, gravity, and compliant spring-damper end-stops */
    for (int i = 0; i < num_bodies; ++i) {
        rb_update_world_inertia(&bodies[i]);
        if (bodies[i].inv_mass > 0.0) {
            double m = 1.0 / bodies[i].inv_mass;
            bodies[i].force = v3_add(bodies[i].force, v3_scale(gravity, m));
        }
    }

    for (int ji = 0; ji < num_joints; ++ji) {
        PrismaticJoint *j = &joints[ji];
        PrismaticJacobian jac;
        prismatic_build_jacobian(j, bodies, &jac);

        double f_stop = 0.0;
        if (jac.slide < j->min_slide) {
            double pen = j->min_slide - jac.slide;
            f_stop = j->stop_stiffness * pen - j->stop_damping * jac.slide_vel;
            if (f_stop < 0.0) f_stop = 0.0;
        } else if (jac.slide > j->max_slide) {
            double pen = jac.slide - j->max_slide;
            f_stop = -(j->stop_stiffness * pen + j->stop_damping * jac.slide_vel);
            if (f_stop > 0.0) f_stop = 0.0;
        }

        if (f_stop != 0.0) {
            Vec3 f_vec = v3_scale(jac.axis_w, f_stop);
            RigidBody *A = &bodies[j->body_a];
            RigidBody *B = &bodies[j->body_b];
            Vec3 p_b = v3_add(B->pos, quat_rotate(B->quat, j->local_anchor_b));
            Vec3 r_a = v3_sub(p_b, A->pos);
            Vec3 r_b = v3_sub(p_b, B->pos);
            if (A->inv_mass > 0.0) {
                A->force = v3_sub(A->force, f_vec);
                A->torque = v3_sub(A->torque, v3_cross(r_a, f_vec));
            }
            if (B->inv_mass > 0.0) {
                B->force = v3_add(B->force, f_vec);
                B->torque = v3_add(B->torque, v3_cross(r_b, f_vec));
            }
        }
    }

    /* Integrate velocities */
    for (int i = 0; i < num_bodies; ++i) {
        RigidBody *b = &bodies[i];
        if (b->inv_mass > 0.0) {
            b->vel = v3_add(b->vel, v3_scale(b->force, b->inv_mass * dt));
            b->ang_vel = v3_add(b->ang_vel, mat3_mul_vec(b->inv_inertia_world, v3_scale(b->torque, dt)));
        }
        b->force = v3(0.0, 0.0, 0.0);
        b->torque = v3(0.0, 0.0, 0.0);
    }

    /* 2. Build 5-row constraint Jacobians & solve sequentially */
    const double baumgarte = 0.22 / dt;
    for (int ji = 0; ji < num_joints; ++ji) {
        joints[ji].lambda_motor = 0.0;
        for (int r = 0; r < 5; ++r) joints[ji].lambda_5[r] = 0.0;
    }

    for (int it = 0; it < solver_iters; ++it) {
        for (int ji = 0; ji < num_joints; ++ji) {
            PrismaticJoint *j = &joints[ji];
            RigidBody *A = &bodies[j->body_a];
            RigidBody *B = &bodies[j->body_b];
            PrismaticJacobian jac;
            prismatic_build_jacobian(j, bodies, &jac);

            /* 5x5 effective mass K = J * M^-1 * J^T */
            double K[5][5];
            double rhs[5];
            for (int r = 0; r < 5; ++r) {
                Vec3 minv_wa = mat3_mul_vec(A->inv_inertia_world, jac.j_wa[r]);
                Vec3 minv_wb = mat3_mul_vec(B->inv_inertia_world, jac.j_wb[r]);
                double jv = v3_dot(jac.j_va[r], A->vel) + v3_dot(jac.j_wa[r], A->ang_vel) +
                            v3_dot(jac.j_vb[r], B->vel) + v3_dot(jac.j_wb[r], B->ang_vel);
                rhs[r] = -(jv + baumgarte * jac.pos_err[r]);

                for (int c = 0; c < 5; ++c) {
                    double krc =
                        A->inv_mass * v3_dot(jac.j_va[c], jac.j_va[r]) +
                        v3_dot(jac.j_wa[c], minv_wa) +
                        B->inv_mass * v3_dot(jac.j_vb[c], jac.j_vb[r]) +
                        v3_dot(jac.j_wb[c], minv_wb);
                    K[r][c] = krc;
                }
                K[r][r] += 1e-10;
            }

            double dlam[5] = {0};
            if (solve_linear_5x5(K, rhs, dlam)) {
                for (int r = 0; r < 5; ++r) {
                    j->lambda_5[r] += dlam[r];
                    apply_impulse(A, B, jac.j_va[r], jac.j_wa[r], jac.j_vb[r], jac.j_wb[r], dlam[r]);
                }
            }

            /* 1-DOF motor constraint along slider axis u */
            if (j->motor_max_force > 0.0) {
                Vec3 r_a0 = quat_rotate(A->quat, j->local_anchor_a);
                Vec3 r_b = quat_rotate(B->quat, j->local_anchor_b);
                Vec3 d = v3_sub(v3_add(B->pos, r_b), v3_add(A->pos, r_a0));
                Vec3 r_a = v3_add(r_a0, d);
                Vec3 j_va = v3_neg(jac.axis_w);
                Vec3 j_wa = v3_neg(v3_cross(r_a, jac.axis_w));
                Vec3 j_vb = jac.axis_w;
                Vec3 j_wb = v3_cross(r_b, jac.axis_w);

                double k_mot = A->inv_mass + B->inv_mass +
                    v3_dot(j_wa, mat3_mul_vec(A->inv_inertia_world, j_wa)) +
                    v3_dot(j_wb, mat3_mul_vec(B->inv_inertia_world, j_wb));
                if (k_mot > 1e-14) {
                    double jv_m = v3_dot(j_va, A->vel) + v3_dot(j_wa, A->ang_vel) +
                                  v3_dot(j_vb, B->vel) + v3_dot(j_wb, B->ang_vel);
                    double dl = (j->motor_target_vel - jv_m) / k_mot;
                    double max_imp = j->motor_max_force * dt;
                    double old_l = j->lambda_motor;
                    double new_l = old_l + dl;
                    if (new_l > max_imp) new_l = max_imp;
                    if (new_l < -max_imp) new_l = -max_imp;
                    double eff_dl = new_l - old_l;
                    j->lambda_motor = new_l;
                    apply_impulse(A, B, j_va, j_wa, j_vb, j_wb, eff_dl);
                }
            }
        }
    }

    /* 3. Integrate positions & orientations */
    for (int i = 0; i < num_bodies; ++i) {
        RigidBody *b = &bodies[i];
        if (b->inv_mass > 0.0) {
            b->pos = v3_add(b->pos, v3_scale(b->vel, dt));
            Quat wq = {0.0, b->ang_vel.x, b->ang_vel.y, b->ang_vel.z};
            Quat dq = quat_mul(wq, b->quat);
            b->quat.w += 0.5 * dt * dq.w;
            b->quat.x += 0.5 * dt * dq.x;
            b->quat.y += 0.5 * dt * dq.y;
            b->quat.z += 0.5 * dt * dq.z;
            b->quat = quat_norm(b->quat);
            rb_update_world_inertia(b);
        }
    }

    /* Update diagnostic telemetry */
    for (int ji = 0; ji < num_joints; ++ji) {
        PrismaticJoint *j = &joints[ji];
        PrismaticJacobian jac;
        prismatic_build_jacobian(j, bodies, &jac);
        j->last_slide = jac.slide;
        j->last_slide_vel = jac.slide_vel;
        j->last_err_perp = sqrt(jac.pos_err[0] * jac.pos_err[0] + jac.pos_err[1] * jac.pos_err[1]);
        j->last_err_rot = sqrt(
            jac.pos_err[2] * jac.pos_err[2] +
            jac.pos_err[3] * jac.pos_err[3] +
            jac.pos_err[4] * jac.pos_err[4]
        );
    }
}
