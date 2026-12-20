#include "bogie.hpp"

namespace sim {

void TrackSuspensionSide::init(float z_side) {
    z_offset = z_side;
    // 6 roadwheel bogies spaced along 4.5m track run (chassis +X is forward)
    const float pivot_x[NUM_ROADWHEELS] = {1.85f, 1.05f, 0.25f, -0.55f, -1.35f, -2.15f};
    for (int i = 0; i < NUM_ROADWHEELS; i++) {
        RoadwheelBogie& b = bogies[i];
        b.pivot_local = v3(pivot_x[i], -0.22f, z_side);
        b.arm_length = 0.42f;
        b.radius = 0.34f;
        b.rest_angle = 0.58f;
        b.angle = 0.42f;
        b.angle_vel = 0.0f;
        b.min_angle = -0.18f; // bump stop
        b.max_angle = 0.85f;  // rebound stop
        // Slightly stiffer front & rear stations to resist pitch dive
        float end_boost = (i == 0 || i == NUM_ROADWHEELS - 1) ? 1.22f : 1.0f;
        b.torsion_k = 72000.0f * end_boost;
        b.damper_comp = 8400.0f * end_boost;
        b.damper_reb = 12800.0f * end_boost;
        b.wheel_omega = 0.0f;
        b.world_center = v3(0.0f, 0.0f, 0.0f);
        b.world_vel = v3(0.0f, 0.0f, 0.0f);
        b.load_force = 0.0f;
    }

    // Front hydraulic tensioner idler
    idler.base_local = v3(2.58f, 0.08f, z_side);
    idler.radius = 0.33f;
    idler.slide_offset = 0.02f;
    idler.slide_vel = 0.0f;
    idler.preload_force = 28000.0f;
    idler.spring_k = 420000.0f;
    idler.damper_c = 18000.0f;

    // Rear drive sprocket
    sprocket.mount_local = v3(-2.68f, 0.10f, z_side);
    sprocket.pitch_radius = 0.35f;
    sprocket.omega = 0.0f;
    sprocket.drive_torque = 0.0f;

    // 3 upper return rollers supporting upper track run
    roller_local[0] = v3(1.25f, 0.28f, z_side);
    roller_local[1] = v3(0.00f, 0.28f, z_side);
    roller_local[2] = v3(-1.35f, 0.28f, z_side);
    roller_radius = 0.14f;
}

void TrackSuspensionSide::update_kinematics(Vec3 chassis_pos, const Mat3& chassis_rot, Vec3 chassis_vel, Vec3 chassis_omega) {
    for (int i = 0; i < NUM_ROADWHEELS; i++) {
        RoadwheelBogie& b = bogies[i];
        // Trailing arm swings backward (-X) and downward (-Y)
        Vec3 wheel_local{
            b.pivot_local.x - b.arm_length * cosf(b.angle),
            b.pivot_local.y - b.arm_length * sinf(b.angle),
            b.pivot_local.z
        };
        Vec3 rel_world = mat3_mul(chassis_rot, wheel_local);
        b.world_center = chassis_pos + rel_world;

        // Wheel center velocity includes chassis velocity + arm swing velocity
        Vec3 arm_vel_local{
            b.arm_length * sinf(b.angle) * b.angle_vel,
            -b.arm_length * cosf(b.angle) * b.angle_vel,
            0.0f
        };
        b.world_vel = chassis_vel + cross(chassis_omega, rel_world) + mat3_mul(chassis_rot, arm_vel_local);
    }

    Vec3 idler_local = idler.base_local + v3(idler.slide_offset, 0.0f, 0.0f);
    idler.world_center = chassis_pos + mat3_mul(chassis_rot, idler_local);
    sprocket.world_center = chassis_pos + mat3_mul(chassis_rot, sprocket.mount_local);

    for (int i = 0; i < NUM_RETURN_ROLLERS; i++) {
        roller_world[i] = chassis_pos + mat3_mul(chassis_rot, roller_local[i]);
    }
}

void TrackSuspensionSide::integrate_bogies(float dt, const float* external_torque) {
    // Use SIMD128 for the first 4 bogies and scalar for remaining 2
    alignas(16) float disp4[4];
    alignas(16) float vel4[4];
    alignas(16) float res4[4];
    for (int i = 0; i < 4; i++) {
        disp4[i] = bogies[i].rest_angle - bogies[i].angle;
        vel4[i] = bogies[i].angle_vel;
    }
    v128_t vd = wasm_v128_load(disp4);
    v128_t vv = wasm_v128_load(vel4);
    v128_t vtau = simd_spring_damper_4(vd, vv, 72000.0f, 8400.0f);
    wasm_v128_store(res4, vtau);

    const float arm_inertia = 24.0f; // effective swing-arm + wheel inertia (kg*m^2)
    for (int i = 0; i < NUM_ROADWHEELS; i++) {
        RoadwheelBogie& b = bogies[i];
        float damp = (b.angle_vel < 0.0f) ? b.damper_comp : b.damper_reb;
        float torsion_tau = (i < 4)
            ? (b.torsion_k / 72000.0f) * res4[i] - (damp - 8400.0f * (b.torsion_k / 72000.0f)) * b.angle_vel
            : b.torsion_k * (b.rest_angle - b.angle) - damp * b.angle_vel;

        // Progressive hydraulic bump-stop near min_angle
        float bump_tau = 0.0f;
        if (b.angle < b.min_angle + 0.08f) {
            float pen = (b.min_angle + 0.08f) - b.angle;
            bump_tau = 450000.0f * pen * pen + 65000.0f * pen;
        }

        float net_tau = torsion_tau + bump_tau + external_torque[i];
        b.angle_vel += (net_tau / arm_inertia) * dt;
        b.angle += b.angle_vel * dt;

        if (b.angle < b.min_angle) {
            b.angle = b.min_angle;
            if (b.angle_vel < 0.0f) b.angle_vel *= -0.15f;
        } else if (b.angle > b.max_angle) {
            b.angle = b.max_angle;
            if (b.angle_vel > 0.0f) b.angle_vel *= -0.15f;
        }
    }
}

void TrackSuspensionSide::integrate_idler(float dt, float chain_pull_x) {
    // chain_pull_x is negative when the track pulls the front idler backward (-X)
    float force_x = idler.preload_force - idler.spring_k * idler.slide_offset - idler.damper_c * idler.slide_vel + chain_pull_x;
    const float idler_mass = 65.0f;
    idler.slide_vel += (force_x / idler_mass) * dt;
    idler.slide_offset += idler.slide_vel * dt;
    if (idler.slide_offset < -0.12f) {
        idler.slide_offset = -0.12f;
        if (idler.slide_vel < 0.0f) idler.slide_vel = 0.0f;
    } else if (idler.slide_offset > 0.18f) {
        idler.slide_offset = 0.18f;
        if (idler.slide_vel > 0.0f) idler.slide_vel = 0.0f;
    }
}

} // namespace sim
