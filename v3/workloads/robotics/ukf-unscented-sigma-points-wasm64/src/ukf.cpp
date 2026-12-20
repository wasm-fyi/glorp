#include "ukf.hpp"

Vec<STATE_N> ctra_step(const Vec<STATE_N> &s, double dt) {
    double px = s[0];
    double py = s[1];
    double yaw = s[2];
    double v = s[3];
    double w = s[4];
    double a = s[5];

    Vec<STATE_N> out;
    double dt2 = dt * dt;
    if (fabs(w) > 1e-5) {
        double yaw_new = yaw + w * dt;
        double v_new = v + a * dt;
        double s1 = sin(yaw_new);
        double c1 = cos(yaw_new);
        double s0 = sin(yaw);
        double c0 = cos(yaw);
        double inv_w = 1.0 / w;
        double inv_w2 = inv_w * inv_w;

        out[0] = px + (v_new * w * s1 + a * c1 - v * w * s0 - a * c0) * inv_w2;
        out[1] = py + (-v_new * w * c1 + a * s1 + v * w * c0 - a * s0) * inv_w2;
        out[2] = wrap_angle(yaw_new);
        out[3] = v_new;
        out[4] = w;
        out[5] = a;
    } else {
        double disp = v * dt + 0.5 * a * dt2;
        out[0] = px + disp * cos(yaw);
        out[1] = py + disp * sin(yaw);
        out[2] = wrap_angle(yaw + w * dt);
        out[3] = v + a * dt;
        out[4] = w;
        out[5] = a;
    }
    return out;
}

void UKFEstimator::init(double alpha_in, double beta_in, double kappa_in) {
    alpha = alpha_in;
    beta = beta_in;
    kappa = kappa_in;
    lambda = alpha * alpha * (STATE_N + kappa) - STATE_N;
    gamma = sqrt(STATE_N + lambda);

    wm[0] = lambda / (STATE_N + lambda);
    wc[0] = wm[0] + (1.0 - alpha * alpha + beta);
    double w_tail = 0.5 / (STATE_N + lambda);
    for (int i = 1; i < SIGMA_K; i++) {
        wm[i] = w_tail;
        wc[i] = w_tail;
    }
}

bool UKFEstimator::generate_sigma_points() {
    Mat<STATE_N, STATE_N> L;
    if (!cholesky_decomp(P, L)) return false;

    for (int r = 0; r < STATE_N; r++) {
        sigma_x(r, 0) = x[r];
    }
    for (int c = 0; c < STATE_N; c++) {
        for (int r = 0; r < STATE_N; r++) {
            double delta = gamma * L(r, c);
            sigma_x(r, 1 + c) = x[r] + delta;
            sigma_x(r, 1 + STATE_N + c) = x[r] - delta;
        }
        sigma_x(2, 1 + c) = wrap_angle(sigma_x(2, 1 + c));
        sigma_x(2, 1 + STATE_N + c) = wrap_angle(sigma_x(2, 1 + STATE_N + c));
    }
    return true;
}

bool UKFEstimator::predict_ctra(double dt) {
    if (!generate_sigma_points()) return false;

    // Transform each sigma point through CTRA nonlinear motion model
    for (int k = 0; k < SIGMA_K; k++) {
        Vec<STATE_N> pt;
        for (int r = 0; r < STATE_N; r++) pt[r] = sigma_x(r, k);
        Vec<STATE_N> prop = ctra_step(pt, dt);
        for (int r = 0; r < STATE_N; r++) sigma_x(r, k) = prop[r];
    }

    // Weighted mean (circular mean for yaw component r=2)
    Vec<STATE_N> x_mean;
    x_mean.zero();
    double sum_sin = 0.0, sum_cos = 0.0;
    for (int k = 0; k < SIGMA_K; k++) {
        double w = wm[k];
        for (int r = 0; r < STATE_N; r++) {
            if (r == 2) continue;
            x_mean[r] += w * sigma_x(r, k);
        }
        sum_sin += w * sin(sigma_x(2, k));
        sum_cos += w * cos(sigma_x(2, k));
    }
    x_mean[2] = atan2(sum_sin, sum_cos);

    // Predicted covariance P = sum wc[k] (X_k - x_mean)(X_k - x_mean)^T + Q
    Mat<STATE_N, STATE_N> P_pred = Q;
    for (int k = 0; k < SIGMA_K; k++) {
        Vec<STATE_N> diff;
        for (int r = 0; r < STATE_N; r++) {
            diff[r] = sigma_x(r, k) - x_mean[r];
        }
        diff[2] = wrap_angle(diff[2]);
        add_outer_simd(P_pred, wc[k], diff, diff);
    }

    x = x_mean;
    P = P_pred;
    return true;
}

bool UKFEstimator::update_range_bearing(const Beacon beacons[3], const Vec<MEAS_RB> &z, const Mat<MEAS_RB, MEAS_RB> &R) {
    if (!generate_sigma_points()) return false;

    Mat<MEAS_RB, SIGMA_K> Z_sig;
    for (int k = 0; k < SIGMA_K; k++) {
        double px = sigma_x(0, k);
        double py = sigma_x(1, k);
        double yaw = sigma_x(2, k);
        for (int b = 0; b < 3; b++) {
            double dx = beacons[b].x - px;
            double dy = beacons[b].y - py;
            double rng = sqrt(dx * dx + dy * dy + 1e-9);
            double brg = wrap_angle(atan2(dy, dx) - yaw);
            Z_sig(2 * b, k) = rng;
            Z_sig(2 * b + 1, k) = brg;
        }
    }

    Vec<MEAS_RB> z_mean;
    z_mean.zero();
    for (int b = 0; b < 3; b++) {
        double s_sin = 0.0, s_cos = 0.0;
        for (int k = 0; k < SIGMA_K; k++) {
            z_mean[2 * b] += wm[k] * Z_sig(2 * b, k);
            s_sin += wm[k] * sin(Z_sig(2 * b + 1, k));
            s_cos += wm[k] * cos(Z_sig(2 * b + 1, k));
        }
        z_mean[2 * b + 1] = atan2(s_sin, s_cos);
    }

    Mat<MEAS_RB, MEAS_RB> S = R;
    Mat<STATE_N, MEAS_RB> P_xz;
    P_xz.zero();

    for (int k = 0; k < SIGMA_K; k++) {
        Vec<MEAS_RB> dz;
        for (int b = 0; b < 3; b++) {
            dz[2 * b] = Z_sig(2 * b, k) - z_mean[2 * b];
            dz[2 * b + 1] = wrap_angle(Z_sig(2 * b + 1, k) - z_mean[2 * b + 1]);
        }
        Vec<STATE_N> dx;
        for (int r = 0; r < STATE_N; r++) dx[r] = sigma_x(r, k) - x[r];
        dx[2] = wrap_angle(dx[2]);

        add_outer_simd(S, wc[k], dz, dz);
        add_outer_simd(P_xz, wc[k], dx, dz);
    }

    Mat<STATE_N, MEAS_RB> K;
    if (!solve_kalman_gain(P_xz, S, K)) return false;

    Vec<MEAS_RB> innov;
    for (int b = 0; b < 3; b++) {
        innov[2 * b] = z[2 * b] - z_mean[2 * b];
        innov[2 * b + 1] = wrap_angle(z[2 * b + 1] - z_mean[2 * b + 1]);
    }

    for (int r = 0; r < STATE_N; r++) {
        double corr = 0.0;
        for (int c = 0; c < MEAS_RB; c++) corr += K(r, c) * innov[c];
        x[r] += corr;
    }
    x[2] = wrap_angle(x[2]);

    // P = P - K * S * K^T
    Mat<STATE_N, MEAS_RB> KS;
    KS.zero();
    for (int r = 0; r < STATE_N; r++) {
        for (int c = 0; c < MEAS_RB; c++) {
            double s = 0.0;
            for (int m = 0; m < MEAS_RB; m++) s += K(r, m) * S(m, c);
            KS(r, c) = s;
        }
    }
    for (int r = 0; r < STATE_N; r++) {
        for (int c = 0; c <= r; c++) {
            double s = 0.0;
            for (int m = 0; m < MEAS_RB; m++) s += KS(r, m) * K(c, m);
            P(r, c) -= s;
            P(c, r) = P(r, c);
        }
    }
    return true;
}

bool UKFEstimator::update_odometry_imu(const Vec<MEAS_OD> &z, const Mat<MEAS_OD, MEAS_OD> &R) {
    if (!generate_sigma_points()) return false;

    // Nonlinear wheel + IMU measurement: [v * cos(0.05*yaw_rate), yaw_rate, accel + 0.04*v*yaw_rate]
    Mat<MEAS_OD, SIGMA_K> Z_sig;
    for (int k = 0; k < SIGMA_K; k++) {
        double v = sigma_x(3, k);
        double w = sigma_x(4, k);
        double a = sigma_x(5, k);
        Z_sig(0, k) = v * cos(0.05 * w);
        Z_sig(1, k) = w;
        Z_sig(2, k) = a + 0.04 * v * w;
    }

    Vec<MEAS_OD> z_mean;
    z_mean.zero();
    for (int k = 0; k < SIGMA_K; k++) {
        for (int m = 0; m < MEAS_OD; m++) z_mean[m] += wm[k] * Z_sig(m, k);
    }

    Mat<MEAS_OD, MEAS_OD> S = R;
    Mat<STATE_N, MEAS_OD> P_xz;
    P_xz.zero();
    for (int k = 0; k < SIGMA_K; k++) {
        Vec<MEAS_OD> dz;
        for (int m = 0; m < MEAS_OD; m++) dz[m] = Z_sig(m, k) - z_mean[m];
        Vec<STATE_N> dx;
        for (int r = 0; r < STATE_N; r++) dx[r] = sigma_x(r, k) - x[r];
        dx[2] = wrap_angle(dx[2]);
        add_outer_simd(S, wc[k], dz, dz);
        add_outer_simd(P_xz, wc[k], dx, dz);
    }

    Mat<STATE_N, MEAS_OD> K;
    if (!solve_kalman_gain(P_xz, S, K)) return false;

    Vec<MEAS_OD> innov;
    for (int m = 0; m < MEAS_OD; m++) innov[m] = z[m] - z_mean[m];
    for (int r = 0; r < STATE_N; r++) {
        double corr = 0.0;
        for (int c = 0; c < MEAS_OD; c++) corr += K(r, c) * innov[c];
        x[r] += corr;
    }
    x[2] = wrap_angle(x[2]);

    Mat<STATE_N, MEAS_OD> KS;
    KS.zero();
    for (int r = 0; r < STATE_N; r++) {
        for (int c = 0; c < MEAS_OD; c++) {
            double s = 0.0;
            for (int m = 0; m < MEAS_OD; m++) s += K(r, m) * S(m, c);
            KS(r, c) = s;
        }
    }
    for (int r = 0; r < STATE_N; r++) {
        for (int c = 0; c <= r; c++) {
            double s = 0.0;
            for (int m = 0; m < MEAS_OD; m++) s += KS(r, m) * K(c, m);
            P(r, c) -= s;
            P(c, r) = P(r, c);
        }
    }
    return true;
}
