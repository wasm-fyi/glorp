#ifndef KALMAN_H
#define KALMAN_H

#include <stdbool.h>

// 12-state Constant-Velocity Pose+Twist Kalman Filter:
// x = [px, py, pz, rx, ry, rz, vx, vy, vz, wx, wy, wz]
typedef struct {
    double x[12];
    double P[144];
} PoseKalman12;

void kalman_init(PoseKalman12 *kf, const double pose6[6]);
void kalman_predict(PoseKalman12 *kf, double dt);
bool kalman_update(PoseKalman12 *kf, const double meas6[6]);

#endif
