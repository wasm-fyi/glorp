#include "gear_joint.hpp"
#include <math.h>

namespace glorp {

Vec3 Vec3::normalized() const noexcept {
    const double n2 = norm_sq();
    if (n2 <= 1e-24) return {0.0, 1.0, 0.0};
    const double inv = 1.0 / sqrt(n2);
    return {x * inv, y * inv, z * inv};
}

void DrivetrainSolver::reset() noexcept {
    num_bodies_ = 0;
    num_gears_ = 0;
    num_racks_ = 0;
}

uint32_t DrivetrainSolver::add_gear_body(double inertia_axial, Vec3 axis) noexcept {
    const uint32_t id = num_bodies_++;
    RigidBody& b = bodies_[id];
    b = RigidBody{};
    b.axis = axis.normalized();
    b.inv_mass = 0.0;
    b.inv_inertia_axial = (inertia_axial > 1e-12) ? (1.0 / inertia_axial) : 0.0;
    b.inv_inertia_trans = b.inv_inertia_axial * 0.5;
    return id;
}

uint32_t DrivetrainSolver::add_rack_body(double mass, Vec3 slide_axis) noexcept {
    const uint32_t id = num_bodies_++;
    RigidBody& b = bodies_[id];
    b = RigidBody{};
    b.axis = slide_axis.normalized();
    b.inv_mass = (mass > 1e-12) ? (1.0 / mass) : 0.0;
    b.inv_inertia_axial = 0.0;
    b.inv_inertia_trans = 0.0;
    return id;
}

uint32_t DrivetrainSolver::add_gear_joint(uint32_t a, uint32_t b, double ratio, double baumgarte) noexcept {
    const uint32_t id = num_gears_++;
    GearJoint& g = gears_[id];
    g.body_a = a;
    g.body_b = b;
    g.axis_a = bodies_[a].axis;
    g.axis_b = bodies_[b].axis;
    g.ratio = ratio;
    g.baumgarte = baumgarte;
    g.eff_mass = 0.0;
    g.bias = 0.0;
    g.lambda_sum = 0.0;
    return id;
}

uint32_t DrivetrainSolver::add_rack_pinion(uint32_t pinion, uint32_t rack, double pitch_radius, double baumgarte) noexcept {
    const uint32_t id = num_racks_++;
    RackPinionJoint& r = racks_[id];
    r.pinion_body = pinion;
    r.rack_body = rack;
    r.pinion_axis = bodies_[pinion].axis;
    r.slide_axis = bodies_[rack].axis;
    r.pitch_radius = pitch_radius;
    r.baumgarte = baumgarte;
    r.eff_mass = 0.0;
    r.bias = 0.0;
    r.lambda_sum = 0.0;
    return id;
}

void DrivetrainSolver::apply_motor_torque(uint32_t body_idx, double torque, double dt) noexcept {
    RigidBody& b = bodies_[body_idx];
    const double dw = torque * b.inv_inertia_axial * dt;
    const double w0 = b.omega.dot(b.axis);
    b.omega = b.omega + b.axis * dw;
    const double w1 = b.omega.dot(b.axis);
    b.accum_work += torque * 0.5 * (w0 + w1) * dt;
}

void DrivetrainSolver::apply_linear_force(uint32_t body_idx, double force, double dt) noexcept {
    RigidBody& b = bodies_[body_idx];
    const double dv = force * b.inv_mass * dt;
    const double v0 = b.vel.dot(b.axis);
    b.vel = b.vel + b.axis * dv;
    const double v1 = b.vel.dot(b.axis);
    b.accum_work += force * 0.5 * (v0 + v1) * dt;
}

void DrivetrainSolver::step(double dt, uint32_t pgs_iters) noexcept {
    const double inv_dt = 1.0 / dt;

    // 1. Precompute effective mass K^-1 and Baumgarte tooth-phase stabilization bias
    for (uint32_t i = 0; i < num_gears_; ++i) {
        GearJoint& g = gears_[i];
        const RigidBody& a = bodies_[g.body_a];
        const RigidBody& b = bodies_[g.body_b];
        const double inv_k = a.inv_inertia_axial + (g.ratio * g.ratio) * b.inv_inertia_axial;
        g.eff_mass = (inv_k > 1e-18) ? (1.0 / inv_k) : 0.0;
        const double phase_err = a.angle + g.ratio * b.angle;
        g.bias = g.baumgarte * inv_dt * phase_err;
        g.lambda_sum = 0.0;
    }

    for (uint32_t i = 0; i < num_racks_; ++i) {
        RackPinionJoint& r = racks_[i];
        const RigidBody& p = bodies_[r.pinion_body];
        const RigidBody& rk = bodies_[r.rack_body];
        const double inv_k = rk.inv_mass + (r.pitch_radius * r.pitch_radius) * p.inv_inertia_axial;
        r.eff_mass = (inv_k > 1e-18) ? (1.0 / inv_k) : 0.0;
        const double phase_err = rk.slide - r.pitch_radius * p.angle;
        r.bias = r.baumgarte * inv_dt * phase_err;
        r.lambda_sum = 0.0;
    }

    // 2. Projected Gauss-Seidel (Sequential Impulse) iterations
    for (uint32_t it = 0; it < pgs_iters; ++it) {
        for (uint32_t i = 0; i < num_gears_; ++i) {
            GearJoint& g = gears_[i];
            RigidBody& a = bodies_[g.body_a];
            RigidBody& b = bodies_[g.body_b];

            const double wa = a.omega.dot(g.axis_a);
            const double wb = b.omega.dot(g.axis_b);
            const double jv = wa + g.ratio * wb;
            const double lambda = -(jv + g.bias) * g.eff_mass;
            g.lambda_sum += lambda;

            a.omega = a.omega + g.axis_a * (lambda * a.inv_inertia_axial);
            b.omega = b.omega + g.axis_b * (lambda * g.ratio * b.inv_inertia_axial);
        }

        for (uint32_t i = 0; i < num_racks_; ++i) {
            RackPinionJoint& r = racks_[i];
            RigidBody& p = bodies_[r.pinion_body];
            RigidBody& rk = bodies_[r.rack_body];

            const double vr = rk.vel.dot(r.slide_axis);
            const double wp = p.omega.dot(r.pinion_axis);
            const double jv = vr - r.pitch_radius * wp;
            const double lambda = -(jv + r.bias) * r.eff_mass;
            r.lambda_sum += lambda;

            rk.vel = rk.vel + r.slide_axis * (lambda * rk.inv_mass);
            p.omega = p.omega - r.pinion_axis * (lambda * r.pitch_radius * p.inv_inertia_axial);
        }
    }

    // 3. Symplectic Euler position/angle integration + axle constraint projection
    for (uint32_t i = 0; i < num_bodies_; ++i) {
        RigidBody& b = bodies_[i];
        if (b.inv_mass > 0.0) {
            const double v_along = b.vel.dot(b.axis);
            b.vel = b.axis * v_along;
            b.slide += v_along * dt;
            b.pos = b.pos + b.vel * dt;
        }
        if (b.inv_inertia_axial > 0.0) {
            const double w_along = b.omega.dot(b.axis);
            b.omega = b.axis * w_along;
            b.angle += w_along * dt;
        }
    }
}

double DrivetrainSolver::total_kinetic_energy() const noexcept {
    double ke = 0.0;
    for (uint32_t i = 0; i < num_bodies_; ++i) {
        const RigidBody& b = bodies_[i];
        if (b.inv_mass > 0.0) {
            const double v = b.vel.dot(b.axis);
            ke += 0.5 * (1.0 / b.inv_mass) * v * v;
        }
        if (b.inv_inertia_axial > 0.0) {
            const double w = b.omega.dot(b.axis);
            ke += 0.5 * (1.0 / b.inv_inertia_axial) * w * w;
        }
    }
    return ke;
}

} // namespace glorp
