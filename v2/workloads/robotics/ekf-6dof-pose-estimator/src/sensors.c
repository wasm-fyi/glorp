#include "ekf.h"
#include "glorp_shim.h"
#include <math.h>

static double pseudo_normal(uint64_t *rng) {
    double s = 0.0;
    for (int i = 0; i < 4; ++i) {
        uint64_t r = glorp_splitmix64(rng);
        s += ((double)(r >> 40) / 16777216.0) - 0.5;
    }
    return s * 0.8660254;
}

void sensors_generate(SensorFrame *frames, size_t count, double dt) {
    uint64_t rng = 0x3A5E9B1122334455ULL;
    const double bg_true[3] = { 0.012, -0.008, 0.015 };
    const double ba_true[3] = { 0.08, -0.05, 0.06 };

    for (size_t k = 0; k < count; ++k) {
        double t = (double)k * dt;
        /* Smooth 6-DOF figure-eight + climb trajectory */
        double w = 0.65;
        double vx_w = 4.0 * w * cos(w * t);
        double vy_w = 2.5 * 2.0 * w * cos(2.0 * w * t);
        double vz_w = 0.6 * cos(0.5 * t);

        double ax_w = -4.0 * w * w * sin(w * t);
        double ay_w = -2.5 * 4.0 * w * w * sin(2.0 * w * t);
        double az_w = -0.3 * sin(0.5 * t) + 9.80665;

        double yaw = atan2(vy_w, vx_w);
        double roll = 0.14 * sin(w * t);
        double pitch = -0.08 * cos(0.5 * t);

        double cr = cos(roll), sr = sin(roll);
        double cp = cos(pitch), sp = sin(pitch);
        double cy = cos(yaw), sy = sin(yaw);

        /* Rotate world accel into body frame: a_b = R^T * a_w */
        double r00 = cy * cp, r01 = cy * sp * sr - sy * cr, r02 = cy * sp * cr + sy * sr;
        double r10 = sy * cp, r11 = sy * sp * sr + cy * cr, r12 = sy * sp * cr - cy * sr;
        double r20 = -sp,     r21 = cp * sr,                r22 = cp * cr;

        SensorFrame *f = &frames[k];
        f->ax = (r00 * ax_w + r10 * ay_w + r20 * az_w) + ba_true[0] + 0.03 * pseudo_normal(&rng);
        f->ay = (r01 * ax_w + r11 * ay_w + r21 * az_w) + ba_true[1] + 0.03 * pseudo_normal(&rng);
        f->az = (r02 * ax_w + r12 * ay_w + r22 * az_w) + ba_true[2] + 0.04 * pseudo_normal(&rng);

        f->gx = 0.14 * w * cos(w * t) + bg_true[0] + 0.004 * pseudo_normal(&rng);
        f->gy = 0.04 * sin(0.5 * t) + bg_true[1] + 0.004 * pseudo_normal(&rng);
        f->gz = (vx_w * ay_w - vy_w * ax_w) / (vx_w * vx_w + vy_w * vy_w + 0.1) + bg_true[2] + 0.005 * pseudo_normal(&rng);

        f->odom_vx = (r00 * vx_w + r10 * vy_w + r20 * vz_w) + 0.04 * pseudo_normal(&rng);
        f->odom_vy = (r01 * vx_w + r11 * vy_w + r21 * vz_w) + 0.05 * pseudo_normal(&rng);
        f->odom_vz = (r02 * vx_w + r12 * vy_w + r22 * vz_w) + 0.06 * pseudo_normal(&rng);

        double px = 4.0 * sin(w * t);
        double py = 2.5 * sin(2.0 * w * t);
        double pz = 1.2 * sin(0.5 * t);

        f->gps_x = px + 0.18 * pseudo_normal(&rng);
        f->gps_y = py + 0.18 * pseudo_normal(&rng);
        f->baro_z = pz + 0.10 * pseudo_normal(&rng);

        f->has_odom = (uint8_t)((k % 4) == 0);  /* 50 Hz */
        f->has_gps  = (uint8_t)((k % 20) == 0); /* 10 Hz */
    }
}
