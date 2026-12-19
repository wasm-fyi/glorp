#include "vehicle.hpp"

namespace sim {

void TrackedVehicle::init(const ProvingGroundTerrain& terrain) {
    float h0 = terrain.height_at(0.0f, 0.0f);
    pos = v3(0.0f, h0 + 1.05f, 0.0f);
    vel = v3(0.0f, 0.0f, 0.0f);
    rot = quat_identity();
    omega = v3(0.0f, 0.0f, 0.0f);
    mass = 28500.0f; // 28.5 ton armored/excavator hull

    // Solid cuboid inertia proxy: 5.8m x 1.5m x 2.8m
    float ix = (mass / 12.0f) * (1.5f * 1.5f + 2.8f * 2.8f);
    float iy = (mass / 12.0f) * (5.8f * 5.8f + 2.8f * 2.8f);
    float iz = (mass / 12.0f) * (5.8f * 5.8f + 1.5f * 1.5f);
    inv_inertia_local = v3(1.0f / ix, 1.0f / iy, 1.0f / iz);

    left_susp.init(-1.25f);
    right_susp.init(1.25f);

    Mat3 R = quat_to_mat3(rot);
    left_susp.update_kinematics(pos, R, vel, omega);
    right_susp.update_kinematics(pos, R, vel, omega);
    left_chain.init_loop(left_susp, pos, R);
    right_chain.init_loop(right_susp, pos, R);

    max_strain_seen = 0.0f;
    total_work_joules = 0.0f;
}

static void apply_roadwheel_ground_support(
    TrackSuspensionSide& susp,
    const ProvingGroundTerrain& terrain,
    Vec3 chassis_pos,
    const Mat3& R,
    Vec3& net_force,
    Vec3& net_torque,
    float* out_bogie_torques,
    float target_v_side,
    float dt
) {
    Vec3 fwd = normalize(mat3_mul(R, v3(1.0f, 0.0f, 0.0f)));
    Vec3 side = normalize(mat3_mul(R, v3(0.0f, 0.0f, 1.0f)));
    const float track_pad_thick = 0.045f;

    for (int i = 0; i < NUM_ROADWHEELS; i++) {
        RoadwheelBogie& b = susp.bogies[i];
        b.load_force = 0.0f;
        out_bogie_torques[i] = 0.0f;

        TerrainSample ts = terrain.sample(b.world_center.x, b.world_center.z);
        float target_y = ts.height + b.radius + track_pad_thick;
        float pen = target_y - b.world_center.y;

        if (pen > 0.0f) {
            float vn = dot(b.world_vel, ts.normal);
            // Nonlinear soil + rubber pad support force
            float fn = maxf(0.0f, pen * 580000.0f - vn * 26000.0f);
            Vec3 normal_f = ts.normal * fn;

            // Track pad longitudinal traction + lateral grouser resistance
            Vec3 v_tang = b.world_vel - ts.normal * vn;
            float v_fwd = dot(v_tang, fwd);
            float v_lat = dot(v_tang, side);

            float max_trac = ts.cohesion * 0.14f + ts.friction_mu * fn;
            float f_drive = clampf((target_v_side - v_fwd) * 32000.0f, -max_trac, max_trac);
            float f_lat = clampf(-v_lat * 48000.0f, -max_trac * 1.1f, max_trac * 1.1f);

            Vec3 total_wheel_f = normal_f + fwd * f_drive + side * f_lat;
            net_force += total_wheel_f;
            Vec3 arm_r = b.world_center - chassis_pos;
            net_torque += cross(arm_r, total_wheel_f);

            // Reaction torque bending the swing arm upward against torsion bar
            Vec3 pivot_world = chassis_pos + mat3_mul(R, b.pivot_local);
            Vec3 swing_r = b.world_center - pivot_world;
            // Positive dot(cross(swing_r, total_wheel_f), side) swings arm UP -> negative angle
            float tau_arm = dot(cross(swing_r, total_wheel_f), side);
            out_bogie_torques[i] -= tau_arm;
            b.load_force = fn;
            b.wheel_omega = v_fwd / b.radius;
        } else {
            b.wheel_omega *= 0.99f;
        }
    }
}

void TrackedVehicle::step_frame(const ProvingGroundTerrain& terrain, float frame_dt, int substeps, float target_speed, float steer_cmd) {
    float dt = frame_dt / static_cast<float>(substeps);

    for (int s = 0; s < substeps; s++) {
        Mat3 R = quat_to_mat3(rot);
        left_susp.update_kinematics(pos, R, vel, omega);
        right_susp.update_kinematics(pos, R, vel, omega);

        // Differential hydrostatic steering target speeds
        float v_left = target_speed * (1.0f - 0.55f * steer_cmd);
        float v_right = target_speed * (1.0f + 0.55f * steer_cmd);

        Vec3 fwd = normalize(mat3_mul(R, v3(1.0f, 0.0f, 0.0f)));
        float cur_v_fwd = dot(vel, fwd);
        left_susp.sprocket.drive_torque = clampf((v_left - cur_v_fwd) * 4200.0f, -18000.0f, 18000.0f);
        right_susp.sprocket.drive_torque = clampf((v_right - cur_v_fwd) * 4200.0f, -18000.0f, 18000.0f);

        Vec3 net_force = v3(0.0f, -mass * 9.81f, 0.0f);
        Vec3 net_torque = v3(0.0f, 0.0f, 0.0f);

        float left_bogie_tau[NUM_ROADWHEELS]{};
        float right_bogie_tau[NUM_ROADWHEELS]{};

        apply_roadwheel_ground_support(left_susp, terrain, pos, R, net_force, net_torque, left_bogie_tau, v_left, dt);
        apply_roadwheel_ground_support(right_susp, terrain, pos, R, net_force, net_torque, right_bogie_tau, v_right, dt);

        TrackChainResult l_res = left_chain.step(left_susp, terrain, pos, R, vel, omega, dt, 4);
        TrackChainResult r_res = right_chain.step(right_susp, terrain, pos, R, vel, omega, dt, 4);

        if (l_res.max_link_strain > max_strain_seen) max_strain_seen = l_res.max_link_strain;
        if (r_res.max_link_strain > max_strain_seen) max_strain_seen = r_res.max_link_strain;

        for (int i = 0; i < NUM_ROADWHEELS; i++) {
            left_bogie_tau[i] += l_res.bogie_torques[i];
            right_bogie_tau[i] += r_res.bogie_torques[i];
        }

        // Integrate bogie swing arms & hydraulic idler tensioners
        left_susp.integrate_bogies(dt, left_bogie_tau);
        right_susp.integrate_bogies(dt, right_bogie_tau);
        left_susp.integrate_idler(dt, l_res.idler_pull_x);
        right_susp.integrate_idler(dt, r_res.idler_pull_x);

        // Couple chain reaction forces (clamped for numerical stability)
        auto clamp_vec = [](Vec3 v, float max_mag) -> Vec3 {
            float m = len(v);
            return m > max_mag ? v * (max_mag / m) : v;
        };
        net_force += clamp_vec(l_res.chassis_force, 180000.0f) + clamp_vec(r_res.chassis_force, 180000.0f);
        net_torque += clamp_vec(l_res.chassis_torque, 240000.0f) + clamp_vec(r_res.chassis_torque, 240000.0f);

        // Hull belly skid protection against terrain
        TerrainSample center_ts = terrain.sample(pos.x, pos.z);
        if (pos.y < center_ts.height + 0.35f) {
            float belly_pen = (center_ts.height + 0.35f) - pos.y;
            net_force += center_ts.normal * (belly_pen * 950000.0f);
            vel *= 0.96f;
        }

        // Symplectic Euler chassis integration
        vel += net_force * (dt / mass);
        vel *= 0.9992f;
        pos += vel * dt;

        Mat3 invI_w = world_inv_inertia(R, inv_inertia_local);
        omega += mat3_mul(invI_w, net_torque) * dt;
        omega *= 0.995f;
        rot = quat_integrate(rot, omega, dt);

        total_work_joules += fabsf(dot(net_force, vel)) * dt;
    }
}

} // namespace sim
