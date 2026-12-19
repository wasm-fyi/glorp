#pragma once

#include <stddef.h>
#include <stdint.h>

namespace glorp {

struct Vec3 {
    double x = 0.0;
    double y = 0.0;
    double z = 0.0;

    constexpr Vec3() = default;
    constexpr Vec3(double x_, double y_, double z_) : x(x_), y(y_), z(z_) {}

    Vec3 operator+(const Vec3& o) const noexcept { return {x + o.x, y + o.y, z + o.z}; }
    Vec3 operator-(const Vec3& o) const noexcept { return {x - o.x, y - o.y, z - o.z}; }
    Vec3 operator*(double s) const noexcept { return {x * s, y * s, z * s}; }

    double dot(const Vec3& o) const noexcept { return x * o.x + y * o.y + z * o.z; }
    Vec3 cross(const Vec3& o) const noexcept {
        return {
            y * o.z - z * o.y,
            z * o.x - x * o.z,
            x * o.y - y * o.x,
        };
    }
    double norm_sq() const noexcept { return x * x + y * y + z * z; }
    Vec3 normalized() const noexcept;
};

struct RigidBody {
    Vec3 pos;
    Vec3 vel;
    Vec3 omega;
    Vec3 axis;      // Primary rotational shaft axis or linear slide axis (unit)
    double angle = 0.0;  // Integrated rotation angle around axis (rad)
    double slide = 0.0;  // Integrated linear displacement along axis (m)
    double inv_mass = 0.0;
    double inv_inertia_axial = 0.0;
    double inv_inertia_trans = 0.0;
    double accum_work = 0.0;
};

// Couples two gear bodies: (omegaA . axisA) + ratio * (omegaB . axisB) = 0
struct GearJoint {
    uint32_t body_a = 0;
    uint32_t body_b = 0;
    Vec3 axis_a;
    Vec3 axis_b;
    double ratio = 1.0;        // signed ratio (e.g. +rB/rA or -rB/rA for internal gear)
    double baumgarte = 0.15;
    double eff_mass = 0.0;
    double bias = 0.0;
    double lambda_sum = 0.0;
};

// Couples a rotating pinion to a translating rack:
// (velRack . slideAxis) - pitchRadius * (omegaPinion . pinionAxis) = 0
struct RackPinionJoint {
    uint32_t pinion_body = 0;
    uint32_t rack_body = 0;
    Vec3 pinion_axis;
    Vec3 slide_axis;
    double pitch_radius = 0.05;
    double baumgarte = 0.15;
    double eff_mass = 0.0;
    double bias = 0.0;
    double lambda_sum = 0.0;
};

class DrivetrainSolver {
public:
    static constexpr size_t MAX_BODIES = 16;
    static constexpr size_t MAX_GEARS = 16;
    static constexpr size_t MAX_RACKS = 8;

    void reset() noexcept;
    uint32_t add_gear_body(double inertia_axial, Vec3 axis) noexcept;
    uint32_t add_rack_body(double mass, Vec3 slide_axis) noexcept;

    uint32_t add_gear_joint(uint32_t a, uint32_t b, double ratio, double baumgarte = 0.12) noexcept;
    uint32_t add_rack_pinion(uint32_t pinion, uint32_t rack, double pitch_radius, double baumgarte = 0.12) noexcept;

    void apply_motor_torque(uint32_t body_idx, double torque, double dt) noexcept;
    void apply_linear_force(uint32_t body_idx, double force, double dt) noexcept;

    void step(double dt, uint32_t pgs_iters) noexcept;

    const RigidBody& body(uint32_t idx) const noexcept { return bodies_[idx]; }
    RigidBody& body_mut(uint32_t idx) noexcept { return bodies_[idx]; }
    const GearJoint& gear(uint32_t idx) const noexcept { return gears_[idx]; }
    const RackPinionJoint& rack(uint32_t idx) const noexcept { return racks_[idx]; }
    double total_kinetic_energy() const noexcept;

private:
    RigidBody bodies_[MAX_BODIES]{};
    GearJoint gears_[MAX_GEARS]{};
    RackPinionJoint racks_[MAX_RACKS]{};
    uint32_t num_bodies_ = 0;
    uint32_t num_gears_ = 0;
    uint32_t num_racks_ = 0;
};

} // namespace glorp
