#include "chomp.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

/* Build smoothness precision matrix A = K^T K (finite-diff accel + velocity)
   and invert A via Cholesky L L^T -> A_inv. */
static void build_smoothness_inverse(double A[CHOMP_N][CHOMP_N], double A_inv[CHOMP_N][CHOMP_N]) {
    for (int i = 0; i < CHOMP_N; i++) {
        for (int j = 0; j < CHOMP_N; j++) {
            A[i][j] = 0.0;
            A_inv[i][j] = 0.0;
        }
    }

    /* Second-difference acceleration rows for t = 0 .. CHOMP_N+1 (total N+2 rows) */
    for (int row = 0; row < CHOMP_N + 2; row++) {
        /* indices in interior [0 .. N-1]: (row-2), (row-1), (row) with weights (1, -2, 1) */
        int idx[3] = {row - 2, row - 1, row};
        double w[3] = {1.0, -2.0, 1.0};
        for (int a = 0; a < 3; a++) {
            if (idx[a] < 0 || idx[a] >= CHOMP_N) continue;
            for (int b = 0; b < 3; b++) {
                if (idx[b] < 0 || idx[b] >= CHOMP_N) continue;
                A[idx[a]][idx[b]] += w[a] * w[b];
            }
        }
    }
    /* Small first-difference velocity regularization for condition number */
    for (int row = 0; row < CHOMP_N + 1; row++) {
        int i0 = row - 1, i1 = row;
        if (i0 >= 0 && i0 < CHOMP_N) A[i0][i0] += 0.15;
        if (i1 >= 0 && i1 < CHOMP_N) A[i1][i1] += 0.15;
        if (i0 >= 0 && i1 >= 0 && i0 < CHOMP_N && i1 < CHOMP_N) {
            A[i0][i1] -= 0.15;
            A[i1][i0] -= 0.15;
        }
    }

    double L[CHOMP_N][CHOMP_N] = {{0}};
    for (int i = 0; i < CHOMP_N; i++) {
        for (int j = 0; j <= i; j++) {
            double s = A[i][j];
            for (int k = 0; k < j; k++) s -= L[i][k] * L[j][k];
            L[i][j] = (i == j) ? sqrt(s) : (s / L[j][j]);
        }
    }

    /* Solve A * x = e_col for each column */
    for (int col = 0; col < CHOMP_N; col++) {
        double y[CHOMP_N];
        for (int i = 0; i < CHOMP_N; i++) {
            double s = (i == col) ? 1.0 : 0.0;
            for (int k = 0; k < i; k++) s -= L[i][k] * y[k];
            y[i] = s / L[i][i];
        }
        for (int i = CHOMP_N - 1; i >= 0; i--) {
            double s = y[i];
            for (int k = i + 1; k < CHOMP_N; k++) s -= L[k][i] * A_inv[k][col];
            A_inv[i][col] = s / L[i][i];
        }
    }
}

/* Relaxed-SIMD matrix-vector multiply y = M * x for CHOMP_N x CHOMP_N */
static void matvec_relaxed_simd(const double M[CHOMP_N][CHOMP_N], const double x[CHOMP_N], double y[CHOMP_N]) {
    for (int i = 0; i < CHOMP_N; i++) {
        v128_t acc = wasm_f64x2_splat(0.0);
        for (int j = 0; j < CHOMP_N; j += 2) {
            v128_t vm = wasm_v128_load(&M[i][j]);
            v128_t vx = wasm_v128_load(&x[j]);
            acc = wasm_f64x2_relaxed_madd(vm, vx, acc);
        }
        double pair[2];
        wasm_v128_store(pair, acc);
        y[i] = pair[0] + pair[1];
    }
}

uint64_t chomp_solve_scenario(int scene_id) {
    SdfGrid *sdf = sdf3d_build_scene(scene_id);

    static const double q_starts[3][CHOMP_DOF] = {
        {-0.85,  0.35,  0.65, -0.30, 0.0,  0.25},
        {-0.65,  0.65,  0.35, -0.25, 0.1,  0.20},
        {-0.95,  0.40,  0.55, -0.40, -0.1, 0.30}
    };
    static const double q_goals[3][CHOMP_DOF] = {
        { 0.90,  0.40,  0.60, -0.35, 0.0,  0.20},
        { 0.75,  0.70,  0.25, -0.20, -0.1, 0.15},
        { 0.85,  0.55,  0.45, -0.30, 0.2,  0.25}
    };
    static const double q_min[CHOMP_DOF] = {-2.8, -1.6, -2.2, -2.5, -2.8, -2.5};
    static const double q_max[CHOMP_DOF] = { 2.8,  1.6,  2.2,  2.5,  2.8,  2.5};

    double (*A)[CHOMP_N] = (double (*)[CHOMP_N])glorp_malloc(sizeof(double) * CHOMP_N * CHOMP_N);
    double (*A_inv)[CHOMP_N] = (double (*)[CHOMP_N])glorp_malloc(sizeof(double) * CHOMP_N * CHOMP_N);
    build_smoothness_inverse(A, A_inv);

    double (*theta)[CHOMP_DOF] = (double (*)[CHOMP_DOF])glorp_malloc(sizeof(double) * CHOMP_TOTAL * CHOMP_DOF);
    for (int t = 0; t < CHOMP_TOTAL; t++) {
        double alpha = (double)t / (double)(CHOMP_TOTAL - 1);
        for (int d = 0; d < CHOMP_DOF; d++) {
            theta[t][d] = (1.0 - alpha) * q_starts[scene_id][d] + alpha * q_goals[scene_id][d];
        }
    }

    double (*grad_obs)[CHOMP_DOF] = (double (*)[CHOMP_DOF])glorp_malloc(sizeof(double) * CHOMP_N * CHOMP_DOF);
    BodySphere (*spheres)[CHOMP_SPHERES] = (BodySphere (*)[CHOMP_SPHERES])glorp_malloc(sizeof(BodySphere) * CHOMP_TOTAL * CHOMP_SPHERES);
    double (*jac)[CHOMP_SPHERES][3][CHOMP_DOF] = (double (*)[CHOMP_SPHERES][3][CHOMP_DOF])glorp_malloc(
        sizeof(double) * CHOMP_TOTAL * CHOMP_SPHERES * 3 * CHOMP_DOF
    );

    const float obs_eps = 0.14f;
    const double dt = 1.0 / (double)(CHOMP_TOTAL - 1);
    const double inv_2dt = 0.5 / dt;
    const double inv_dt2 = 1.0 / (dt * dt);
    const double lambda_obs = 22.0;
    const double eta_base = 120.0;

    double initial_obs_cost = 0.0;
    double final_obs_cost = 0.0;
    double final_smooth_cost = 0.0;

    for (int iter = 0; iter < 70; iter++) {
        for (int t = 0; t < CHOMP_TOTAL; t++) {
            arm_fk_and_jacobians(theta[t], spheres[t], jac[t]);
        }

        for (int t = 0; t < CHOMP_N; t++) {
            for (int d = 0; d < CHOMP_DOF; d++) grad_obs[t][d] = 0.0;
        }

        double iter_obs_cost = 0.0;

        for (int t = 1; t <= CHOMP_N; t++) {
            for (int s = 0; s < CHOMP_SPHERES; s++) {
                float d_sdf, sdf_g[3];
                sdf3d_query(sdf, spheres[t][s].pos[0], spheres[t][s].pos[1], spheres[t][s].pos[2], &d_sdf, sdf_g);
                float signed_clr = d_sdf - spheres[t][s].radius;

                float c_val, dc_dd;
                sdf3d_obstacle_cost(signed_clr, obs_eps, &c_val, &dc_dd);

                double vx = (double)(spheres[t + 1][s].pos[0] - spheres[t - 1][s].pos[0]) * inv_2dt;
                double vy = (double)(spheres[t + 1][s].pos[1] - spheres[t - 1][s].pos[1]) * inv_2dt;
                double vz = (double)(spheres[t + 1][s].pos[2] - spheres[t - 1][s].pos[2]) * inv_2dt;
                double speed = sqrt(vx * vx + vy * vy + vz * vz);
                iter_obs_cost += (double)c_val * speed * dt;

                if (c_val <= 1e-7f || speed <= 1e-6) continue;

                double ax = (double)(spheres[t + 1][s].pos[0] - 2.0f * spheres[t][s].pos[0] + spheres[t - 1][s].pos[0]) * inv_dt2;
                double ay = (double)(spheres[t + 1][s].pos[1] - 2.0f * spheres[t][s].pos[1] + spheres[t - 1][s].pos[1]) * inv_dt2;
                double az = (double)(spheres[t + 1][s].pos[2] - 2.0f * spheres[t][s].pos[2] + spheres[t - 1][s].pos[2]) * inv_dt2;

                double inv_sp = 1.0 / speed;
                double vhat[3] = {vx * inv_sp, vy * inv_sp, vz * inv_sp};
                double inv_sp2 = inv_sp * inv_sp;

                double gc[3] = {
                    (double)dc_dd * (double)sdf_g[0],
                    (double)dc_dd * (double)sdf_g[1],
                    (double)dc_dd * (double)sdf_g[2]
                };

                double v_dot_gc = vhat[0] * gc[0] + vhat[1] * gc[1] + vhat[2] * gc[2];
                double v_dot_a  = vhat[0] * ax    + vhat[1] * ay    + vhat[2] * az;

                /* Covariant workspace gradient: ||x'|| * ( (I - v^ v^T) grad(c) - c * kappa ) */
                double f_ws[3];
                f_ws[0] = speed * ((gc[0] - vhat[0] * v_dot_gc) - (double)c_val * (ax - vhat[0] * v_dot_a) * inv_sp2);
                f_ws[1] = speed * ((gc[1] - vhat[1] * v_dot_gc) - (double)c_val * (ay - vhat[1] * v_dot_a) * inv_sp2);
                f_ws[2] = speed * ((gc[2] - vhat[2] * v_dot_gc) - (double)c_val * (az - vhat[2] * v_dot_a) * inv_sp2);

                int idx = t - 1;
                for (int d = 0; d < CHOMP_DOF; d++) {
                    grad_obs[idx][d] +=
                        jac[t][s][0][d] * f_ws[0] +
                        jac[t][s][1][d] * f_ws[1] +
                        jac[t][s][2][d] * f_ws[2];
                }
            }
        }

        if (iter == 0) initial_obs_cost = iter_obs_cost;
        final_obs_cost = iter_obs_cost;

        double eta = eta_base * (1.0 + 0.02 * (double)iter);
        double smooth_acc = 0.0;

        for (int d = 0; d < CHOMP_DOF; d++) {
            double g_total[CHOMP_N];
            double step_col[CHOMP_N];

            double qs = theta[0][d], qg = theta[CHOMP_TOTAL - 1][d];
            double g_smooth[CHOMP_N];
            for (int t = 0; t < CHOMP_N; t++) g_smooth[t] = 0.0;
            for (int row = 0; row < CHOMP_N + 2; row++) {
                int i0 = row - 1, i1 = row, i2 = row + 1;
                double q0 = (i0 < 0) ? qs : (i0 >= CHOMP_TOTAL ? qg : theta[i0][d]);
                double q1 = (i1 < 0) ? qs : (i1 >= CHOMP_TOTAL ? qg : theta[i1][d]);
                double q2 = (i2 < 0) ? qs : (i2 >= CHOMP_TOTAL ? qg : theta[i2][d]);
                double rval = q0 - 2.0 * q1 + q2;
                smooth_acc += 0.5 * rval * rval;
                if (i0 >= 1 && i0 <= CHOMP_N) g_smooth[i0 - 1] += rval;
                if (i1 >= 1 && i1 <= CHOMP_N) g_smooth[i1 - 1] -= 2.0 * rval;
                if (i2 >= 1 && i2 <= CHOMP_N) g_smooth[i2 - 1] += rval;
            }
            for (int t = 0; t < CHOMP_TOTAL - 1; t++) {
                double dv = theta[t + 1][d] - theta[t][d];
                smooth_acc += 0.5 * 0.15 * dv * dv;
                if (t >= 1) g_smooth[t - 1] -= 0.15 * dv;
                if (t + 1 <= CHOMP_N) g_smooth[t] += 0.15 * dv;
            }

            for (int t = 0; t < CHOMP_N; t++) {
                g_total[t] = g_smooth[t] + lambda_obs * grad_obs[t][d];
            }

            matvec_relaxed_simd(A_inv, g_total, step_col);

            for (int t = 0; t < CHOMP_N; t++) {
                double qn = theta[t + 1][d] - step_col[t] / eta;
                if (qn < q_min[d]) qn = q_min[d];
                if (qn > q_max[d]) qn = q_max[d];
                theta[t + 1][d] = qn;
            }
        }
        final_smooth_cost = smooth_acc;
    }

    uint64_t h = XXH64(theta, sizeof(double) * CHOMP_TOTAL * CHOMP_DOF, 0xC40301ULL ^ (uint64_t)scene_id);
    struct {
        double init_obs, fin_obs, fin_smooth;
    } metrics = {initial_obs_cost, final_obs_cost, final_smooth_cost};
    uint64_t mh = XXH64(&metrics, sizeof(metrics), h);

    glorp_free(jac);
    glorp_free(spheres);
    glorp_free(grad_obs);
    glorp_free(theta);
    glorp_free(A_inv);
    glorp_free(A);
    glorp_free(sdf->dist);
    glorp_free(sdf);
    return mh;
}
