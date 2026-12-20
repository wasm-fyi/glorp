#include "gear_joint.hpp"
#include "glorp_shim.h"

#include <math.h>
#include <stdint.h>

namespace {

using glorp::DrivetrainSolver;
using glorp::Vec3;

DrivetrainSolver g_solver;

uint64_t mix64(uint64_t h, uint64_t x) noexcept {
    h ^= x;
    h *= 0x100000001b3ULL;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccdULL;
    h ^= h >> 33;
    return h;
}

uint64_t q_val(double v, double scale) noexcept {
    const double scaled = v * scale;
    const int64_t q = static_cast<int64_t>(scaled >= 0.0 ? (scaled + 0.5) : (scaled - 0.5));
    return static_cast<uint64_t>(q);
}

uint64_t verify_gear_and_rack_physics() noexcept {
    // 1. Two-gear transmission test: w1 + ratio * w2 = 0 (ratio = 3.0)
    g_solver.reset();
    const double I1 = 0.05;
    const double I2 = 0.45;
    const uint32_t g1 = g_solver.add_gear_body(I1, {0.0, 0.0, 1.0});
    const uint32_t g2 = g_solver.add_gear_body(I2, {0.0, 0.0, 1.0});
    g_solver.add_gear_joint(g1, g2, 3.0, 0.2);

    const double dt = 1.0 / 240.0;
    double motor_work = 0.0;
    for (int s = 0; s < 120; ++s) {
        const double w_prev = g_solver.body(g1).omega.dot(g_solver.body(g1).axis);
        g_solver.apply_motor_torque(g1, 2.5, dt);
        g_solver.step(dt, 12);
        const double w_post = g_solver.body(g1).omega.dot(g_solver.body(g1).axis);
        motor_work += 2.5 * 0.5 * (w_prev + w_post) * dt;
    }

    const double w1 = g_solver.body(g1).omega.dot(g_solver.body(g1).axis);
    const double w2 = g_solver.body(g2).omega.dot(g_solver.body(g2).axis);
    if (fabs(w1 + 3.0 * w2) > 1e-8) return 0xDEAD000300000010ULL;
    const double expected_w1 = 25.0 * (120.0 * dt);
    if (fabs(w1 - expected_w1) > 1e-6) return 0xDEAD000300000011ULL;
    const double ke = g_solver.total_kinetic_energy();
    if (fabs(ke - motor_work) / motor_work > 1e-4) return 0xDEAD000300000012ULL;

    // 2. Rack-and-pinion lifting against gravity
    g_solver.reset();
    const double Ip = 0.02;
    const double mr = 4.0;
    const double R = 0.08;
    const uint32_t pinion = g_solver.add_gear_body(Ip, {0.0, 0.0, 1.0});
    const uint32_t rack = g_solver.add_rack_body(mr, {0.0, 1.0, 0.0});
    g_solver.add_rack_pinion(pinion, rack, R, 0.2);

    const double motor_tau = 4.5;
    const double grav_force = -mr * 9.81;
    for (int s = 0; s < 120; ++s) {
        g_solver.apply_motor_torque(pinion, motor_tau, dt);
        g_solver.apply_linear_force(rack, grav_force, dt);
        g_solver.step(dt, 12);
    }

    const double wp = g_solver.body(pinion).omega.dot(g_solver.body(pinion).axis);
    const double vr = g_solver.body(rack).vel.dot(g_solver.body(rack).axis);
    if (fabs(vr - R * wp) > 1e-8) return 0xDEAD000300000020ULL;
    const double expected_a_rack = (motor_tau / R + grav_force) / (mr + Ip / (R * R));
    const double expected_vr = expected_a_rack * (120.0 * dt);
    if (fabs(vr - expected_vr) > 1e-6) return 0xDEAD000300000021ULL;

    return 0;
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    if (const uint64_t err = verify_gear_and_rack_physics(); err != 0) {
        return err;
    }

    uint64_t checksum = 0xcbf29ce484222325ULL;

    // Simulate a 4-stage compound bevel + spur gearbox driving dual rack-and-pinion actuators
    g_solver.reset();
    const uint32_t b_motor = g_solver.add_gear_body(0.015, {1.0, 0.0, 0.0});
    const uint32_t b_stage1 = g_solver.add_gear_body(0.080, {1.0, 0.0, 0.0});
    const uint32_t b_bevel = g_solver.add_gear_body(0.060, {0.0, 1.0, 0.0});
    const uint32_t b_diff_l = g_solver.add_gear_body(0.045, {0.0, 0.0, 1.0});
    const uint32_t b_diff_r = g_solver.add_gear_body(0.045, {0.0, 0.0, 1.0});
    const uint32_t b_rack_l = g_solver.add_rack_body(6.5, {1.0, 0.0, 0.0});
    const uint32_t b_rack_r = g_solver.add_rack_body(4.2, {0.0, 0.0, 1.0});

    // External spur gear (ratio +2.5), bevel gear (ratio -1.5), compound split to two pinions
    g_solver.add_gear_joint(b_motor, b_stage1, 2.5, 0.12);
    g_solver.add_gear_joint(b_stage1, b_bevel, -1.5, 0.12);
    g_solver.add_gear_joint(b_bevel, b_diff_l, 2.0, 0.12);
    g_solver.add_gear_joint(b_bevel, b_diff_r, -1.75, 0.12);
    g_solver.add_rack_pinion(b_diff_l, b_rack_l, 0.065, 0.12);
    g_solver.add_rack_pinion(b_diff_r, b_rack_r, 0.085, 0.12);

    const double dt = 1.0 / 240.0;
    for (int step = 0; step < 600; ++step) {
        const double t = static_cast<double>(step) * dt;
        const double motor_torque = 6.0 * sin(2.5 * t) + 2.2 * cos(7.0 * t);
        const double load_l = -18.0 * sin(1.3 * t) - 1.5 * g_solver.body(b_rack_l).vel.x;
        const double load_r = -12.0 * cos(1.9 * t) - 1.2 * g_solver.body(b_rack_r).vel.z;

        g_solver.apply_motor_torque(b_motor, motor_torque, dt);
        g_solver.apply_linear_force(b_rack_l, load_l, dt);
        g_solver.apply_linear_force(b_rack_r, load_r, dt);
        g_solver.step(dt, 16);

        if ((step % 15) == 0) {
            checksum = mix64(checksum, q_val(g_solver.body(b_motor).angle, 1e6));
            checksum = mix64(checksum, q_val(g_solver.body(b_rack_l).slide, 1e7));
            checksum = mix64(checksum, q_val(g_solver.body(b_rack_r).slide, 1e7));
            checksum = mix64(checksum, q_val(g_solver.gear(0).lambda_sum, 1e6));
            checksum = mix64(checksum, q_val(g_solver.rack(0).lambda_sum, 1e6));
            checksum = mix64(checksum, q_val(g_solver.total_kinetic_energy(), 1e5));
        }
    }

    return checksum;
}
