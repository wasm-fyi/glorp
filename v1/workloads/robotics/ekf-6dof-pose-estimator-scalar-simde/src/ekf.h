#ifndef EKF_H
#define EKF_H

#include <stdint.h>
#include <stddef.h>

#define EKF_N 15

/* 15-state 6-DOF SE(3) EKF:
 *  0..2:  position (x, y, z) in world frame [m]
 *  3..5:  velocity (vx, vy, vz) in world frame [m/s]
 *  6..8:  attitude (roll, pitch, yaw) [rad]
 *  9..11: gyro bias (bgx, bgy, bgz) [rad/s]
 * 12..14: accel bias (bax, bay, baz) [m/s^2]
 */
typedef struct {
    double x[EKF_N];
    /* Row-major 15x15 covariance, padded to 16 columns for aligned f64x2 SIMD */
    double P[EKF_N][16];
    double Q[EKF_N];
} EkfState;

typedef struct {
    double ax, ay, az;
    double gx, gy, gz;
    double odom_vx, odom_vy, odom_vz;
    double gps_x, gps_y, baro_z;
    uint8_t has_odom;
    uint8_t has_gps;
} SensorFrame;

void ekf_init(EkfState *ekf);
void ekf_predict(EkfState *ekf, const SensorFrame *sf, double dt);
double ekf_update_odom(EkfState *ekf, double vx_meas, double vy_meas, double vz_meas, double r_var);
double ekf_update_gps_baro(EkfState *ekf, double gx, double gy, double bz, double r_xy_var, double r_z_var);

void sensors_generate(SensorFrame *frames, size_t count, double dt);

#endif
