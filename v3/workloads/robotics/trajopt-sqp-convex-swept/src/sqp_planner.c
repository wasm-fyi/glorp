#include "sqp_planner.h"
#include "kinematics.h"
#include "gjk_epa.h"
#include "qp_solver.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

void trajopt_build_scenario(int32_t scenario_id, PlanningScenario *sc) {
    memset(sc, 0, sizeof(*sc));
    sc->d_safe = 0.045;
    sc->d_check = 0.22;

    if (scenario_id == 0) {
        /* Scenario 0: Reach over central barrier wall into side alcove */
        double qs[6] = { -1.15, -0.55,  1.05, -0.50,  0.40,  0.00 };
        double qg[6] = {  1.15, -0.50,  0.95, -0.45, -0.40,  0.30 };
        memcpy(sc->q_start, qs, sizeof(qs));
        memcpy(sc->q_goal,  qg, sizeof(qg));

        polytope_make_box(&sc->obstacles[0],  0.42f,  0.00f, 0.36f, 0.26f, 0.06f, 0.28f); /* Central divider wall */
        polytope_make_box(&sc->obstacles[1],  0.45f,  0.32f, 0.62f, 0.16f, 0.06f, 0.08f); /* Upper ledge */
        polytope_make_box(&sc->obstacles[2],  0.45f, -0.32f, 0.62f, 0.16f, 0.06f, 0.08f); /* Mirror ledge */
        polytope_make_box(&sc->obstacles[3],  0.55f,  0.00f, 0.02f, 0.35f, 0.55f, 0.05f); /* Workbench surface */
        polytope_make_box(&sc->obstacles[4],  0.18f,  0.38f, 0.48f, 0.07f, 0.07f, 0.32f); /* Left pillar */
        polytope_make_box(&sc->obstacles[5],  0.18f, -0.38f, 0.48f, 0.07f, 0.07f, 0.32f); /* Right pillar */
        sc->num_obstacles = 6;
    } else if (scenario_id == 1) {
        /* Scenario 1: Overhead shelf-to-lower-table pick-and-place threading stanchions */
        double qs[6] = { -0.85, -0.30,  0.65, -0.35,  0.20, -0.20 };
        double qg[6] = {  0.95, -1.05,  1.55, -0.50, -0.30,  0.40 };
        memcpy(sc->q_start, qs, sizeof(qs));
        memcpy(sc->q_goal,  qg, sizeof(qg));

        polytope_make_box(&sc->obstacles[0],  0.48f,  0.05f, 0.42f, 0.22f, 0.36f, 0.04f); /* Mid shelf */
        polytope_make_box(&sc->obstacles[1],  0.48f, -0.34f, 0.42f, 0.22f, 0.05f, 0.38f); /* Right shelf wall */
        polytope_make_box(&sc->obstacles[2],  0.48f,  0.42f, 0.42f, 0.22f, 0.05f, 0.38f); /* Left shelf wall */
        polytope_make_box(&sc->obstacles[3],  0.32f, -0.10f, 0.78f, 0.08f, 0.32f, 0.06f); /* Overhead bar */
        polytope_make_box(&sc->obstacles[4],  0.52f,  0.00f, 0.00f, 0.40f, 0.55f, 0.04f); /* Base table */
        polytope_make_box(&sc->obstacles[5],  0.24f,  0.15f, 0.28f, 0.07f, 0.07f, 0.22f); /* Stanchion post */
        sc->num_obstacles = 6;
    } else {
        /* Scenario 2: Deep bin entry avoiding bin walls + gantry crossbeam */
        double qs[6] = { -1.30, -0.80,  1.20, -0.40,  0.50,  0.10 };
        double qg[6] = {  0.55, -0.45,  1.35, -0.90, -0.25, -0.15 };
        memcpy(sc->q_start, qs, sizeof(qs));
        memcpy(sc->q_goal,  qg, sizeof(qg));

        polytope_make_box(&sc->obstacles[0],  0.44f,  0.24f, 0.25f, 0.20f, 0.04f, 0.20f); /* Bin wall +Y */
        polytope_make_box(&sc->obstacles[1],  0.44f, -0.24f, 0.25f, 0.20f, 0.04f, 0.20f); /* Bin wall -Y */
        polytope_make_box(&sc->obstacles[2],  0.64f,  0.00f, 0.25f, 0.04f, 0.26f, 0.20f); /* Bin back wall */
        polytope_make_box(&sc->obstacles[3],  0.24f,  0.00f, 0.25f, 0.04f, 0.26f, 0.16f); /* Bin front wall */
        polytope_make_box(&sc->obstacles[4],  0.34f, -0.22f, 0.62f, 0.10f, 0.34f, 0.06f); /* Overhead gantry */
        polytope_make_box(&sc->obstacles[5],  0.44f,  0.00f, 0.01f, 0.36f, 0.45f, 0.04f); /* Floor plate */
        polytope_make_box(&sc->obstacles[6],  0.14f, -0.36f, 0.42f, 0.06f, 0.06f, 0.30f); /* Corner post */
        sc->num_obstacles = 7;
    }
}

/* Build minimum-velocity + minimum-acceleration spline smoothness Hessian P and gradient q */
static void build_smoothness_quadratic(const double traj[TRAJ_VARS],
                                       double *P, double q_lin[TRAJ_VARS],
                                       double *smooth_cost_out) {
    memset(P, 0, (size_t)TRAJ_VARS * (size_t)TRAJ_VARS * sizeof(double));
    memset(q_lin, 0, sizeof(double) * TRAJ_VARS);

    const double w_vel = 1.0;
    const double w_acc = 0.65;
    double cost = 0.0;

    /* Velocity smoothness: sum_{t=0..T-2} 0.5 * w_vel * ||q_{t+1} - q_t||^2 */
    for (int32_t t = 0; t < TRAJ_STEPS - 1; t++) {
        for (int32_t j = 0; j < TRAJ_DOF; j++) {
            int32_t i0 = t * TRAJ_DOF + j;
            int32_t i1 = (t + 1) * TRAJ_DOF + j;
            double d = traj[i1] - traj[i0];
            cost += 0.5 * w_vel * d * d;

            P[(size_t)i0 * TRAJ_VARS + (size_t)i0] += w_vel;
            P[(size_t)i1 * TRAJ_VARS + (size_t)i1] += w_vel;
            P[(size_t)i0 * TRAJ_VARS + (size_t)i1] -= w_vel;
            P[(size_t)i1 * TRAJ_VARS + (size_t)i0] -= w_vel;

            q_lin[i0] -= w_vel * d;
            q_lin[i1] += w_vel * d;
        }
    }

    /* Acceleration smoothness: sum_{t=1..T-2} 0.5 * w_acc * ||q_{t-1} - 2 q_t + q_{t+1}||^2 */
    for (int32_t t = 1; t < TRAJ_STEPS - 1; t++) {
        for (int32_t j = 0; j < TRAJ_DOF; j++) {
            int32_t im = (t - 1) * TRAJ_DOF + j;
            int32_t i0 = t * TRAJ_DOF + j;
            int32_t ip = (t + 1) * TRAJ_DOF + j;
            double a = traj[im] - 2.0 * traj[i0] + traj[ip];
            cost += 0.5 * w_acc * a * a;

            const int32_t idx[3] = { im, i0, ip };
            const double c[3] = { 1.0, -2.0, 1.0 };
            for (int r = 0; r < 3; r++) {
                q_lin[idx[r]] += w_acc * c[r] * a;
                for (int k = 0; k < 3; k++) {
                    P[(size_t)idx[r] * TRAJ_VARS + (size_t)idx[k]] += w_acc * c[r] * c[k];
                }
            }
        }
    }

    if (smooth_cost_out) *smooth_cost_out = cost;
}

/* Evaluate true continuous swept-volume collision merit across entire trajectory */
static double evaluate_trajectory_swept(const RobotArmModel *arm,
                                        const PlanningScenario *sc,
                                        const double traj[TRAJ_VARS],
                                        ArmState states[TRAJ_STEPS],
                                        SweptConstraint *cons_out,
                                        int32_t *num_cons_out,
                                        double *min_clear_out,
                                        double *max_viol_out,
                                        double *hinge_sum_out,
                                        PlanStats *stats) {
    for (int32_t t = 0; t < TRAJ_STEPS; t++) {
        robot_forward_kinematics(arm, &traj[t * TRAJ_DOF], &states[t]);
    }

    int32_t nc = 0;
    double min_clear = 1e9;
    double max_viol = 0.0;
    double hinge_sum = 0.0;

    for (int32_t t = 0; t < TRAJ_STEPS - 1; t++) {
        for (int32_t lk = 1; lk < TRAJ_NUM_LINKS; lk++) {
            const ConvexPolytope *a0 = &states[t].world_hulls[lk];
            const ConvexPolytope *a1 = &states[t + 1].world_hulls[lk];
            for (int32_t ob = 0; ob < sc->num_obstacles; ob++) {
                const ConvexPolytope *obs = &sc->obstacles[ob];
                /* Fast broadphase AABB filter */
                double aabb_d = swept_aabb_min_dist(a0, a1, obs);
                if (aabb_d > sc->d_check) continue;

                GjkSweptResult gr;
                gjk_epa_swept_distance(a0, a1, obs, &gr,
                                       &stats->total_gjk_calls, &stats->total_epa_calls);

                if (gr.signed_dist < min_clear) min_clear = gr.signed_dist;
                double viol = sc->d_safe - gr.signed_dist;
                if (viol > 0.0) {
                    hinge_sum += viol;
                    if (viol > max_viol) max_viol = viol;
                }

                /* Emit linearized swept constraint if within activation margin */
                if (cons_out && gr.signed_dist < sc->d_check && nc < TRAJ_MAX_CONSTRAINTS) {
                    double J0[3][TRAJ_DOF];
                    double J1[3][TRAJ_DOF];
                    robot_point_jacobian(&states[t],     lk, gr.p_link, J0);
                    robot_point_jacobian(&states[t + 1], lk, gr.p_link, J1);

                    SweptConstraint *c = &cons_out[nc++];
                    c->t_idx = t;
                    c->g_val = gr.signed_dist;
                    c->d_safe = sc->d_safe;
                    double w0 = 1.0 - gr.alpha;
                    double w1 = gr.alpha;
                    for (int j = 0; j < TRAJ_DOF; j++) {
                        double nj0 = gr.normal[0] * J0[0][j] + gr.normal[1] * J0[1][j] + gr.normal[2] * J0[2][j];
                        double nj1 = gr.normal[0] * J1[0][j] + gr.normal[1] * J1[1][j] + gr.normal[2] * J1[2][j];
                        c->a0[j] = w0 * nj0;
                        c->a1[j] = w1 * nj1;
                    }
                }
            }
        }
    }

    if (num_cons_out) *num_cons_out = nc;
    if (min_clear_out) *min_clear_out = min_clear;
    if (max_viol_out) *max_viol_out = max_viol;
    if (hinge_sum_out) *hinge_sum_out = hinge_sum;
    return hinge_sum;
}

void trajopt_plan_sqp(const RobotArmModel *arm,
                      const PlanningScenario *sc,
                      double traj_out[TRAJ_VARS],
                      PlanStats *stats) {
    memset(stats, 0, sizeof(*stats));

    /* Straight-line joint-space initial guess from q_start to q_goal */
    double traj[TRAJ_VARS];
    for (int32_t t = 0; t < TRAJ_STEPS; t++) {
        double s = (double)t / (double)(TRAJ_STEPS - 1);
        for (int32_t j = 0; j < TRAJ_DOF; j++) {
            traj[t * TRAJ_DOF + j] = (1.0 - s) * sc->q_start[j] + s * sc->q_goal[j];
        }
    }

    ArmState *states = (ArmState *)glorp_malloc(TRAJ_STEPS * sizeof(ArmState));
    ArmState *cand_states = (ArmState *)glorp_malloc(TRAJ_STEPS * sizeof(ArmState));
    double *P = (double *)glorp_malloc((size_t)TRAJ_VARS * (size_t)TRAJ_VARS * sizeof(double));
    SweptConstraint *cons = (SweptConstraint *)glorp_malloc(TRAJ_MAX_CONSTRAINTS * sizeof(SweptConstraint));

    double q_lin[TRAJ_VARS];
    double init_smooth = 0.0, init_clear = 0.0, init_viol = 0.0, init_hinge = 0.0;
    build_smoothness_quadratic(traj, P, q_lin, &init_smooth);
    evaluate_trajectory_swept(arm, sc, traj, states, NULL, NULL,
                              &init_clear, &init_viol, &init_hinge, stats);
    stats->initial_smooth_cost = init_smooth;
    stats->initial_min_clearance = init_clear;

    /* Outer Penalty Loop (TrajOpt Algorithm 1) */
    double mu = 20.0;
    double cur_clear = init_clear;
    double cur_viol = init_viol;
    double cur_smooth = init_smooth;

    for (int penalty_iter = 0; penalty_iter < 4; penalty_iter++) {
        double trust_box = 0.24;

        for (int convex_iter = 0; convex_iter < 6; convex_iter++) {
            stats->total_sqp_iters++;

            int32_t num_cons = 0;
            double hinge_cur = 0.0;
            build_smoothness_quadratic(traj, P, q_lin, &cur_smooth);
            evaluate_trajectory_swept(arm, sc, traj, states, cons, &num_cons,
                                      &cur_clear, &cur_viol, &hinge_cur, stats);

            double merit_cur = cur_smooth + mu * hinge_cur;

            /* Build QP trust-region & joint-limit box bounds */
            TrajQPProblem qp;
            qp.P = P;
            memcpy(qp.q_lin, q_lin, sizeof(q_lin));
            qp.cons = cons;
            qp.num_cons = num_cons;
            qp.mu = mu;

            for (int32_t t = 0; t < TRAJ_STEPS; t++) {
                for (int32_t j = 0; j < TRAJ_DOF; j++) {
                    int32_t idx = t * TRAJ_DOF + j;
                    if (t == 0 || t == TRAJ_STEPS - 1) {
                        /* Clamp start & goal waypoints */
                        qp.l_box[idx] = 0.0;
                        qp.u_box[idx] = 0.0;
                    } else {
                        double lo = arm->q_min[j] - traj[idx];
                        double hi = arm->q_max[j] - traj[idx];
                        if (lo < -trust_box) lo = -trust_box;
                        if (hi >  trust_box) hi =  trust_box;
                        qp.l_box[idx] = lo;
                        qp.u_box[idx] = hi;
                    }
                }
            }

            /* Inner trust-region step acceptance loop */
            bool accepted = false;
            for (int tr_iter = 0; tr_iter < 4; tr_iter++) {
                double dq[TRAJ_VARS];
                double model_delta_obj = 0.0;
                stats->total_qp_iters += trajopt_solve_qp_admm(&qp, dq, &model_delta_obj);

                double step_norm = 0.0;
                double cand_traj[TRAJ_VARS];
                for (int32_t i = 0; i < TRAJ_VARS; i++) {
                    cand_traj[i] = traj[i] + dq[i];
                    step_norm += dq[i] * dq[i];
                }
                step_norm = sqrt(step_norm);

                /* Evaluate true nonlinear merit at candidate trajectory */
                double cand_smooth = 0.0, cand_clear = 0.0, cand_viol = 0.0, cand_hinge = 0.0;
                double dummy_q[TRAJ_VARS];
                /* Compute exact smoothness cost of candidate without clobbering P */
                for (int32_t t = 0; t < TRAJ_STEPS - 1; t++) {
                    for (int32_t j = 0; j < TRAJ_DOF; j++) {
                        double d = cand_traj[(t + 1) * TRAJ_DOF + j] - cand_traj[t * TRAJ_DOF + j];
                        cand_smooth += 0.5 * 1.0 * d * d;
                    }
                }
                for (int32_t t = 1; t < TRAJ_STEPS - 1; t++) {
                    for (int32_t j = 0; j < TRAJ_DOF; j++) {
                        double a = cand_traj[(t - 1) * TRAJ_DOF + j]
                                 - 2.0 * cand_traj[t * TRAJ_DOF + j]
                                 + cand_traj[(t + 1) * TRAJ_DOF + j];
                        cand_smooth += 0.5 * 0.65 * a * a;
                    }
                }
                (void)dummy_q;

                evaluate_trajectory_swept(arm, sc, cand_traj, cand_states, NULL, NULL,
                                          &cand_clear, &cand_viol, &cand_hinge, stats);

                double merit_cand = cand_smooth + mu * cand_hinge;
                double model_merit = cur_smooth + model_delta_obj;
                double true_improve = merit_cur - merit_cand;
                double model_improve = merit_cur - model_merit;

                if (step_norm < 1e-4) {
                    accepted = true;
                    break;
                }

                double rho = (model_improve > 1e-8) ? (true_improve / model_improve) : (true_improve >= 0.0 ? 1.0 : -1.0);
                if (rho > 0.20 || true_improve > 1e-5) {
                    memcpy(traj, cand_traj, sizeof(traj));
                    cur_smooth = cand_smooth;
                    cur_clear = cand_clear;
                    cur_viol = cand_viol;
                    trust_box *= 1.35;
                    if (trust_box > 0.45) trust_box = 0.45;
                    accepted = true;
                    break;
                } else {
                    /* Shrink trust region and tighten box bounds */
                    trust_box *= 0.45;
                    for (int32_t t = 1; t < TRAJ_STEPS - 1; t++) {
                        for (int32_t j = 0; j < TRAJ_DOF; j++) {
                            int32_t idx = t * TRAJ_DOF + j;
                            double lo = arm->q_min[j] - traj[idx];
                            double hi = arm->q_max[j] - traj[idx];
                            if (lo < -trust_box) lo = -trust_box;
                            if (hi >  trust_box) hi =  trust_box;
                            qp.l_box[idx] = lo;
                            qp.u_box[idx] = hi;
                        }
                    }
                    if (trust_box < 2e-3) break;
                }
            }

            if (!accepted || trust_box < 2e-3) break;
        }

        if (cur_viol < 1e-3) break;
        mu *= 4.0;
    }

    /* Final verification pass */
    double final_hinge = 0.0;
    build_smoothness_quadratic(traj, P, q_lin, &cur_smooth);
    evaluate_trajectory_swept(arm, sc, traj, states, NULL, NULL,
                              &cur_clear, &cur_viol, &final_hinge, stats);
    stats->final_smooth_cost = cur_smooth;
    stats->final_min_clearance = cur_clear;
    stats->final_max_violation = cur_viol;

    memcpy(traj_out, traj, sizeof(traj));

    glorp_free(cons);
    glorp_free(P);
    glorp_free(cand_states);
    glorp_free(states);
}
