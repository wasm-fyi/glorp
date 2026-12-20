#ifndef GLORP_UKF_HPP
#define GLORP_UKF_HPP

#include "linalg_simd.hpp"

constexpr int STATE_N = 6;   // [px, py, yaw, v, yaw_rate, accel]
constexpr int SIGMA_K = 2 * STATE_N + 1; // 13 sigma points
constexpr int MEAS_RB = 6;   // 3 range-bearing beacons [r0, b0, r1, b1, r2, b2]
constexpr int MEAS_OD = 3;   // wheel speed + gyro yaw_rate + longitudinal accel

struct Beacon {
    double x;
    double y;
};

struct UKFEstimator {
    Vec<STATE_N> x;
    Mat<STATE_N, STATE_N> P;
    Mat<STATE_N, STATE_N> Q;
    Mat<STATE_N, SIGMA_K> sigma_x;

    double alpha;
    double beta;
    double kappa;
    double lambda;
    double gamma;
    double wm[SIGMA_K];
    double wc[SIGMA_K];

    void init(double alpha_in, double beta_in, double kappa_in);
    bool generate_sigma_points();
    bool predict_ctra(double dt);
    bool update_range_bearing(const Beacon beacons[3], const Vec<MEAS_RB> &z, const Mat<MEAS_RB, MEAS_RB> &R);
    bool update_odometry_imu(const Vec<MEAS_OD> &z, const Mat<MEAS_OD, MEAS_OD> &R);
};

Vec<STATE_N> ctra_step(const Vec<STATE_N> &s, double dt);

#endif // GLORP_UKF_HPP
