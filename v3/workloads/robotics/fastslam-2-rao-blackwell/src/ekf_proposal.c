#include "fastslam.h"
#include <math.h>

static int inv_3x3(const double A[3][3], double inv[3][3]) {
    double c00 = A[1][1] * A[2][2] - A[1][2] * A[2][1];
    double c01 = A[1][2] * A[2][0] - A[1][0] * A[2][2];
    double c02 = A[1][0] * A[2][1] - A[1][1] * A[2][0];
    double det = A[0][0] * c00 + A[0][1] * c01 + A[0][2] * c02;
    if (fabs(det) < 1e-14) return 0;
    double id = 1.0 / det;
    inv[0][0] = c00 * id;
    inv[0][1] = (A[0][2] * A[2][1] - A[0][1] * A[2][2]) * id;
    inv[0][2] = (A[0][1] * A[1][2] - A[0][2] * A[1][1]) * id;
    inv[1][0] = c01 * id;
    inv[1][1] = (A[0][0] * A[2][2] - A[0][2] * A[2][0]) * id;
    inv[1][2] = (A[0][2] * A[1][0] - A[0][0] * A[1][2]) * id;
    inv[2][0] = c02 * id;
    inv[2][1] = (A[0][1] * A[2][0] - A[0][0] * A[2][1]) * id;
    inv[2][2] = (A[0][0] * A[1][1] - A[0][1] * A[1][0]) * id;
    return 1;
}

static void chol_3x3(const double S[3][3], double L[3][3]) {
    for (int i = 0; i < 3; i++) {
        for (int j = 0; j < 3; j++) L[i][j] = 0.0;
    }
    for (int i = 0; i < 3; i++) {
        for (int j = 0; j <= i; j++) {
            double s = S[i][j];
            for (int k = 0; k < j; k++) s -= L[i][k] * L[j][k];
            if (i == j) {
                L[i][j] = sqrt(s > 1e-12 ? s : 1e-12);
            } else {
                L[i][j] = s / L[j][j];
            }
        }
    }
}

double fastslam2_step_particle(
    Pose2D *pose,
    int particle_idx,
    const ControlCmd *cmd,
    const Observation *obs,
    int nobs,
    uint64_t *rng
) {
    /* Prior odometry motion prediction x_hat and motion noise covariance P_x */
    double dt = cmd->dt;
    double mid_th = pose->theta + 0.5 * cmd->omega * dt;
    Pose2D x_hat;
    x_hat.x = pose->x + cmd->v * dt * cos(mid_th);
    x_hat.y = pose->y + cmd->v * dt * sin(mid_th);
    x_hat.theta = wrap_angle(pose->theta + cmd->omega * dt);

    double sig_xy = 0.065 * fabs(cmd->v) * dt + 0.015;
    double sig_th = 0.045 * fabs(cmd->omega) * dt + 0.012;
    double Px[3][3] = {
        {sig_xy * sig_xy, 0.0, 0.0},
        {0.0, sig_xy * sig_xy, 0.0},
        {0.0, 0.0, sig_th * sig_th}
    };
    double Px_inv[3][3] = {
        {1.0 / Px[0][0], 0.0, 0.0},
        {0.0, 1.0 / Px[1][1], 0.0},
        {0.0, 0.0, 1.0 / Px[2][2]}
    };

    /* Measurement noise covariance R */
    const double R00 = 0.08 * 0.08;
    const double R11 = 0.025 * 0.025;

    /* Accumulate FastSLAM 2.0 information matrix & vector over known landmarks */
    double Info[3][3];
    for (int i = 0; i < 3; i++)
        for (int j = 0; j < 3; j++) Info[i][j] = Px_inv[i][j];
    double eta[3] = {0.0, 0.0, 0.0};

    LandmarkEkf lm_cache[MAX_OBS_PER_STEP];
    int lm_known[MAX_OBS_PER_STEP];

    for (int k = 0; k < nobs; k++) {
        lm_known[k] = gc_landmark_get(particle_idx, obs[k].lm_id, &lm_cache[k]);
        if (!lm_known[k]) continue;

        double dx = lm_cache[k].x - x_hat.x;
        double dy = lm_cache[k].y - x_hat.y;
        double q = dx * dx + dy * dy;
        if (q < 1e-6) q = 1e-6;
        double r_pred = sqrt(q);
        double b_pred = wrap_angle(atan2(dy, dx) - x_hat.theta);

        double dz0 = obs[k].range - r_pred;
        double dz1 = wrap_angle(obs[k].bearing - b_pred);

        /* Pose Jacobian Gx (2x3) and Landmark Jacobian Gm (2x2) */
        double Gx[2][3] = {
            {-dx / r_pred, -dy / r_pred, 0.0},
            { dy / q,      -dx / q,     -1.0}
        };
        double Gm[2][2] = {
            { dx / r_pred,  dy / r_pred},
            {-dy / q,       dx / q}
        };

        /* Innovation covariance Q = R + Gm * Sigma * Gm^T */
        double P00 = lm_cache[k].p00, P01 = lm_cache[k].p01, P11 = lm_cache[k].p11;
        double GP00 = Gm[0][0] * P00 + Gm[0][1] * P01;
        double GP01 = Gm[0][0] * P01 + Gm[0][1] * P11;
        double GP10 = Gm[1][0] * P00 + Gm[1][1] * P01;
        double GP11 = Gm[1][0] * P01 + Gm[1][1] * P11;

        double Q00 = R00 + GP00 * Gm[0][0] + GP01 * Gm[0][1];
        double Q01 =       GP00 * Gm[1][0] + GP01 * Gm[1][1];
        double Q11 = R11 + GP10 * Gm[1][0] + GP11 * Gm[1][1];

        double detQ = Q00 * Q11 - Q01 * Q01;
        if (detQ < 1e-14) continue;
        double invQ00 =  Q11 / detQ;
        double invQ01 = -Q01 / detQ;
        double invQ11 =  Q00 / detQ;

        /* Gate outliers via Mahalanobis check in WasmGC typed-fn-ref */
        double mahal = gc_eval_mahalanobis(dz0, dz1, invQ00, invQ01, invQ11);
        if (mahal > 25.0) continue;

        /* Info += Gx^T Q^-1 Gx ; eta += Gx^T Q^-1 dz */
        double iQ_dz0 = invQ00 * dz0 + invQ01 * dz1;
        double iQ_dz1 = invQ01 * dz0 + invQ11 * dz1;
        for (int r = 0; r < 3; r++) {
            eta[r] += Gx[0][r] * iQ_dz0 + Gx[1][r] * iQ_dz1;
            double t0 = invQ00 * Gx[0][r] + invQ01 * Gx[1][r];
            double t1 = invQ01 * Gx[0][r] + invQ11 * Gx[1][r];
            for (int c = 0; c < 3; c++) {
                Info[r][c] += Gx[0][c] * t0 + Gx[1][c] * t1;
            }
        }
    }

    double Sigma_x[3][3];
    if (!inv_3x3(Info, Sigma_x)) {
        for (int i = 0; i < 3; i++)
            for (int j = 0; j < 3; j++) Sigma_x[i][j] = Px[i][j];
    }

    /* Proposal mean mu_x = x_hat + Sigma_x * eta */
    double mu_x[3] = {x_hat.x, x_hat.y, x_hat.theta};
    for (int r = 0; r < 3; r++) {
        mu_x[r] += Sigma_x[r][0] * eta[0] + Sigma_x[r][1] * eta[1] + Sigma_x[r][2] * eta[2];
    }

    /* Sample x_t from N(mu_x, Sigma_x) */
    double L[3][3];
    chol_3x3(Sigma_x, L);
    double z0 = sim_randn(rng), z1 = sim_randn(rng), z2 = sim_randn(rng);
    Pose2D x_new;
    x_new.x = mu_x[0] + L[0][0] * z0;
    x_new.y = mu_x[1] + L[1][0] * z0 + L[1][1] * z1;
    x_new.theta = wrap_angle(mu_x[2] + L[2][0] * z0 + L[2][1] * z1 + L[2][2] * z2);
    *pose = x_new;

    /* Update landmark EKF CoW tree and accumulate log-importance weight */
    double log_w_delta = 0.0;

    for (int k = 0; k < nobs; k++) {
        int id = obs[k].lm_id;
        double r_meas = obs[k].range;
        double b_meas = obs[k].bearing;

        if (!lm_known[k]) {
            /* Initialize new landmark in particle's CoW WasmGC tree */
            double ang = wrap_angle(x_new.theta + b_meas);
            double lx = x_new.x + r_meas * cos(ang);
            double ly = x_new.y + r_meas * sin(ang);

            double c = cos(ang), s = sin(ang);
            double Gm_inv[2][2] = {
                {c, -r_meas * s},
                {s,  r_meas * c}
            };
            double p00 = Gm_inv[0][0] * Gm_inv[0][0] * R00 + Gm_inv[0][1] * Gm_inv[0][1] * R11;
            double p01 = Gm_inv[0][0] * Gm_inv[1][0] * R00 + Gm_inv[0][1] * Gm_inv[1][1] * R11;
            double p11 = Gm_inv[1][0] * Gm_inv[1][0] * R00 + Gm_inv[1][1] * Gm_inv[1][1] * R11;

            gc_landmark_cow_set(particle_idx, id, lx, ly, p00, p01, p11, 1);
        } else {
            LandmarkEkf lm = lm_cache[k];
            double dx = lm.x - x_new.x;
            double dy = lm.y - x_new.y;
            double q = dx * dx + dy * dy;
            if (q < 1e-6) q = 1e-6;
            double r_pred = sqrt(q);
            double b_pred = wrap_angle(atan2(dy, dx) - x_new.theta);

            double dz0 = r_meas - r_pred;
            double dz1 = wrap_angle(b_meas - b_pred);

            double Gx[2][3] = {
                {-dx / r_pred, -dy / r_pred, 0.0},
                { dy / q,      -dx / q,     -1.0}
            };
            double Gm[2][2] = {
                { dx / r_pred,  dy / r_pred},
                {-dy / q,       dx / q}
            };

            double GP00 = Gm[0][0] * lm.p00 + Gm[0][1] * lm.p01;
            double GP01 = Gm[0][0] * lm.p01 + Gm[0][1] * lm.p11;
            double GP10 = Gm[1][0] * lm.p00 + Gm[1][1] * lm.p01;
            double GP11 = Gm[1][0] * lm.p01 + Gm[1][1] * lm.p11;

            double Q00 = R00 + GP00 * Gm[0][0] + GP01 * Gm[0][1];
            double Q01 =       GP00 * Gm[1][0] + GP01 * Gm[1][1];
            double Q11 = R11 + GP10 * Gm[1][0] + GP11 * Gm[1][1];

            /* FastSLAM 2.0 marginal likelihood covariance L = Q + Gx * Px * Gx^T */
            double L00 = Q00 + Gx[0][0] * Gx[0][0] * Px[0][0] + Gx[0][1] * Gx[0][1] * Px[1][1];
            double L01 = Q01 + Gx[0][0] * Gx[1][0] * Px[0][0] + Gx[0][1] * Gx[1][1] * Px[1][1];
            double L11 = Q11 + Gx[1][0] * Gx[1][0] * Px[0][0] + Gx[1][1] * Gx[1][1] * Px[1][1] + Px[2][2];
            double detL = L00 * L11 - L01 * L01;
            if (detL > 1e-14) {
                double invL00 =  L11 / detL;
                double invL01 = -L01 / detL;
                double invL11 =  L00 / detL;
                double mahal_L = gc_eval_mahalanobis(dz0, dz1, invL00, invL01, invL11);
                if (mahal_L > 36.0) mahal_L = 36.0;
                log_w_delta += -0.5 * (mahal_L + log(2.0 * 3.14159265358979323846 * sqrt(detL)));
            }

            /* EKF Landmark Update */
            double detQ = Q00 * Q11 - Q01 * Q01;
            if (detQ > 1e-14) {
                double invQ00 =  Q11 / detQ;
                double invQ01 = -Q01 / detQ;
                double invQ11 =  Q00 / detQ;

                /* K = Sigma * Gm^T * Q^-1 (2x2) */
                double SGt00 = lm.p00 * Gm[0][0] + lm.p01 * Gm[0][1];
                double SGt01 = lm.p00 * Gm[1][0] + lm.p01 * Gm[1][1];
                double SGt10 = lm.p01 * Gm[0][0] + lm.p11 * Gm[0][1];
                double SGt11 = lm.p01 * Gm[1][0] + lm.p11 * Gm[1][1];

                double K00 = SGt00 * invQ00 + SGt01 * invQ01;
                double K01 = SGt00 * invQ01 + SGt01 * invQ11;
                double K10 = SGt10 * invQ00 + SGt11 * invQ01;
                double K11 = SGt10 * invQ01 + SGt11 * invQ11;

                double nx = lm.x + K00 * dz0 + K01 * dz1;
                double ny = lm.y + K10 * dz0 + K11 * dz1;

                /* I - K * Gm */
                double A00 = 1.0 - (K00 * Gm[0][0] + K01 * Gm[1][0]);
                double A01 = -(K00 * Gm[0][1] + K01 * Gm[1][1]);
                double A10 = -(K10 * Gm[0][0] + K11 * Gm[1][0]);
                double A11 = 1.0 - (K10 * Gm[0][1] + K11 * Gm[1][1]);

                double np00 = A00 * lm.p00 + A01 * lm.p01;
                double np01 = A00 * lm.p01 + A01 * lm.p11;
                double np11 = A10 * lm.p01 + A11 * lm.p11;
                if (np00 < 1e-7) np00 = 1e-7;
                if (np11 < 1e-7) np11 = 1e-7;

                gc_landmark_cow_set(particle_idx, id, nx, ny, np00, np01, np11, lm.obs_cnt + 1);
            }
        }
    }

    return log_w_delta;
}
