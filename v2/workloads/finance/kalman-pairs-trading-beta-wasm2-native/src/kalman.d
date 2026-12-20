module kalman;

import math_mvp;

extern (C) @nogc nothrow:

struct KalmanPairsFilter {
    // State vector theta = [alpha, beta]
    double alpha;
    double beta;

    // 2x2 state covariance P (row-major: p00, p01, p10, p11)
    double p00;
    double p01;
    double p10;
    double p11;

    // Process noise Q diagonal and observation noise R
    double q_alpha;
    double q_beta;
    double r_obs;

    // Latest innovation statistics
    double last_innov;
    double last_innov_var;
    double last_zscore;
    double ewma_innov_var;
    uint updates;
}

void kalman_init(
    KalmanPairsFilter* kf,
    double init_alpha,
    double init_beta,
    double init_p,
    double delta,
    double r_obs
) {
    kf.alpha = init_alpha;
    kf.beta = init_beta;
    kf.p00 = init_p;
    kf.p01 = 0.0;
    kf.p10 = 0.0;
    kf.p11 = init_p;
    // Standard statistical-arbitrage transition variance: q = delta / (1 - delta)
    double q = delta / (1.0 - delta);
    kf.q_alpha = q * 0.25;
    kf.q_beta = q;
    kf.r_obs = r_obs;
    kf.last_innov = 0.0;
    kf.last_innov_var = r_obs;
    kf.last_zscore = 0.0;
    kf.ewma_innov_var = r_obs;
    kf.updates = 0;
}

/**
 * Performs one online Kalman predict + Joseph-form update step for y_t = alpha_t + beta_t * x_t + eps_t.
 * Returns the standardized innovation z-score e_t / sqrt(S_t).
 */
double kalman_update(KalmanPairsFilter* kf, double x_t, double y_t) {
    // 1. Time update (random walk state transition F = I_2)
    double pp00 = kf.p00 + kf.q_alpha;
    double pp01 = kf.p01;
    double pp10 = kf.p10;
    double pp11 = kf.p11 + kf.q_beta;

    // 2. Innovation e_t = y_t - H * theta, where H = [1, x_t]
    double y_hat = kf.alpha + kf.beta * x_t;
    double innov = y_t - y_hat;

    // 3. Innovation variance S_t = H * P_pred * H^T + R
    double ph0 = pp00 + pp01 * x_t;
    double ph1 = pp10 + pp11 * x_t;
    double s_t = ph0 + x_t * ph1 + kf.r_obs;
    if (s_t < 1e-12) s_t = 1e-12;

    // 4. Kalman gain K = P_pred * H^T / S_t
    double k0 = ph0 / s_t;
    double k1 = ph1 / s_t;

    // 5. State update
    kf.alpha += k0 * innov;
    kf.beta += k1 * innov;

    // 6. Joseph-form covariance update: P = (I - K*H) * P_pred * (I - K*H)^T + R * K * K^T
    //    Let M = I - K*H:
    //    m00 = 1 - k0,      m01 = -k0 * x_t
    //    m10 = -k1,         m11 = 1 - k1 * x_t
    double m00 = 1.0 - k0;
    double m01 = -k0 * x_t;
    double m10 = -k1;
    double m11 = 1.0 - k1 * x_t;

    // T = M * P_pred
    double t00 = m00 * pp00 + m01 * pp10;
    double t01 = m00 * pp01 + m01 * pp11;
    double t10 = m10 * pp00 + m11 * pp10;
    double t11 = m10 * pp01 + m11 * pp11;

    // P_new = T * M^T + R * K * K^T
    double np00 = t00 * m00 + t01 * m01 + kf.r_obs * k0 * k0;
    double np01 = t00 * m10 + t01 * m11 + kf.r_obs * k0 * k1;
    double np10 = t10 * m00 + t11 * m01 + kf.r_obs * k1 * k0;
    double np11 = t10 * m10 + t11 * m11 + kf.r_obs * k1 * k1;

    // Enforce exact symmetry and positive floor
    double sym01 = 0.5 * (np01 + np10);
    kf.p00 = np00 > 1e-12 ? np00 : 1e-12;
    kf.p01 = sym01;
    kf.p10 = sym01;
    kf.p11 = np11 > 1e-12 ? np11 : 1e-12;

    // 7. Adaptive EWMA innovation-variance tracker (lambda = 0.94)
    kf.ewma_innov_var = 0.94 * kf.ewma_innov_var + 0.06 * (innov * innov);
    kf.last_innov = innov;
    kf.last_innov_var = s_t;
    kf.last_zscore = innov / d_sqrt(s_t);
    kf.updates++;

    return kf.last_zscore;
}
