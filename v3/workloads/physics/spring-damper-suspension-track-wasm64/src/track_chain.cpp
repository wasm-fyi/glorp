#include "track_chain.hpp"

namespace sim {

void TrackChain::init_loop(const TrackSuspensionSide& susp, Vec3 chassis_pos, const Mat3& chassis_rot) {
    track_width = 0.56f;
    total_tension = 0.0f;

    // Place 56 links evenly around a stadium loop bounding sprocket -> upper run -> idler -> lower roadwheel run
    const float x_rear = susp.sprocket.mount_local.x;
    const float x_front = susp.idler.base_local.x + susp.idler.slide_offset;
    const float y_top = 0.44f;
    const float y_bot = -0.78f;
    const float r_end = 0.5f * (y_top - y_bot);
    const float straight_len = x_front - x_rear;
    const float perim = 2.0f * straight_len + 2.0f * 3.14159265f * r_end;
    link_pitch = perim / static_cast<float>(NUM_TRACK_LINKS);

    for (int i = 0; i < NUM_TRACK_LINKS; i++) {
        float s = (static_cast<float>(i) / static_cast<float>(NUM_TRACK_LINKS)) * perim;
        Vec3 local;
        if (s < straight_len) {
            // Top run rear -> front
            local = v3(x_rear + s, y_top, susp.z_offset);
        } else if (s < straight_len + 3.14159265f * r_end) {
            // Front idler wrap
            float a = (s - straight_len) / r_end;
            local = v3(x_front + r_end * sinf(a), 0.5f * (y_top + y_bot) + r_end * cosf(a), susp.z_offset);
        } else if (s < 2.0f * straight_len + 3.14159265f * r_end) {
            // Bottom run front -> rear
            float d = s - (straight_len + 3.14159265f * r_end);
            local = v3(x_front - d, y_bot, susp.z_offset);
        } else {
            // Rear sprocket wrap
            float d = s - (2.0f * straight_len + 3.14159265f * r_end);
            float a = d / r_end;
            local = v3(x_rear - r_end * sinf(a), 0.5f * (y_top + y_bot) - r_end * cosf(a), susp.z_offset);
        }
        Vec3 w = chassis_pos + mat3_mul(chassis_rot, local);
        links[i].pos = w;
        links[i].prev_pos = w;
        links[i].vel = v3(0.0f, 0.0f, 0.0f);
        links[i].mass = 18.0f;
        links[i].on_ground = false;
    }
}

static inline void project_circle_contact(
    Vec3& pos,
    Vec3& vel,
    Vec3 center,
    float min_dist,
    Vec3 center_vel,
    Vec3& impulse_out
) {
    Vec3 delta = pos - center;
    float d2 = len_sq(delta);
    if (d2 < min_dist * min_dist && d2 > 1e-10f) {
        float d = sqrtf(d2);
        Vec3 n = delta * (1.0f / d);
        float pen = min_dist - d;
        pos += n * pen;
        float vn = dot(vel - center_vel, n);
        if (vn < 0.0f) {
            vel -= n * vn;
        }
        impulse_out = n * pen;
    } else {
        impulse_out = v3(0.0f, 0.0f, 0.0f);
    }
}

TrackChainResult TrackChain::step(
    TrackSuspensionSide& susp,
    const ProvingGroundTerrain& terrain,
    Vec3 chassis_pos,
    const Mat3& chassis_rot,
    Vec3 chassis_vel,
    Vec3 chassis_omega,
    float dt,
    int constraint_iters
) {
    TrackChainResult res{};
    const float shoe_half_thick = 0.025f;
    const Vec3 fwd_dir = normalize(mat3_mul(chassis_rot, v3(1.0f, 0.0f, 0.0f)));
    const Vec3 side_dir = normalize(mat3_mul(chassis_rot, v3(0.0f, 0.0f, 1.0f)));

    // 1. Gravity + drive sprocket tangential propulsion on wrapping shoes + lateral rail guide
    const float sprocket_r = susp.sprocket.pitch_radius + shoe_half_thick;
    const float inv_dt = 1.0f / dt;
    float sprocket_react_torque = 0.0f;

    for (int i = 0; i < NUM_TRACK_LINKS; i++) {
        TrackLink& lk = links[i];
        lk.prev_pos = lk.pos;
        lk.vel.y -= 9.81f * dt;

        // Lateral track guide horn alignment in chassis Z plane
        Vec3 rel = lk.pos - chassis_pos;
        float z_local = dot(rel, side_dir);
        float z_err = susp.z_offset - z_local;
        Vec3 lat_force = side_dir * (z_err * 4200.0f - dot(lk.vel - chassis_vel, side_dir) * 140.0f);
        lk.vel += lat_force * (dt / lk.mass);
        res.chassis_force -= lat_force;
        res.chassis_torque -= cross(rel, lat_force);

        // Sprocket meshing teeth force when shoe is close to rear drive sprocket
        Vec3 sp_delta = lk.pos - susp.sprocket.world_center;
        float sp_dist = len(sp_delta);
        if (sp_dist < sprocket_r + 0.14f && sp_dist > 1e-4f) {
            Vec3 sp_n = sp_delta * (1.0f / sp_dist);
            Vec3 tang = normalize(cross(side_dir, sp_n));
            // Tangential tooth velocity
            float tooth_v = susp.sprocket.omega * susp.sprocket.pitch_radius;
            float shoe_vt = dot(lk.vel - chassis_vel, tang);
            float f_mesh = clampf((tooth_v - shoe_vt) * 950.0f, -24000.0f, 24000.0f);
            lk.vel += tang * (f_mesh * dt / lk.mass);
            sprocket_react_torque -= f_mesh * susp.sprocket.pitch_radius;
        }

        lk.pos += lk.vel * dt;
    }

    // Update sprocket rotational velocity from motor torque + chain reaction
    const float sprocket_inertia = 6.5f;
    susp.sprocket.omega += ((susp.sprocket.drive_torque + sprocket_react_torque) / sprocket_inertia) * dt;
    susp.sprocket.omega *= 0.996f;

    // 2. Iterative closed-loop XPBD tension + wheel/terrain collision projection
    const float compliance = 2.5e-7f / (dt * dt);
    float total_pull_idler_x = 0.0f;

    for (int iter = 0; iter < constraint_iters; iter++) {
        // Closed-loop pin constraints in even/odd Gauss-Seidel passes
        for (int parity = 0; parity < 2; parity++) {
            for (int i = parity; i < NUM_TRACK_LINKS; i += 2) {
                int j = (i + 1 < NUM_TRACK_LINKS) ? (i + 1) : 0;
                Vec3 d = links[j].pos - links[i].pos;
                float dist = len(d);
                if (dist > 1e-6f) {
                    float err = dist - link_pitch;
                    float w_sum = (1.0f / links[i].mass) + (1.0f / links[j].mass);
                    float corr = err / (w_sum + compliance);
                    Vec3 dir = d * (1.0f / dist);
                    links[i].pos += dir * (corr / links[i].mass);
                    links[j].pos -= dir * (corr / links[j].mass);
                }
            }
        }

        // Collide shoes against roadwheels, sprocket, idler, return rollers, and terrain
        for (int i = 0; i < NUM_TRACK_LINKS; i++) {
            TrackLink& lk = links[i];
            Vec3 push{};

            // Roadwheels
            for (int w = 0; w < NUM_ROADWHEELS; w++) {
                RoadwheelBogie& b = susp.bogies[w];
                project_circle_contact(lk.pos, lk.vel, b.world_center, b.radius + shoe_half_thick, b.world_vel, push);
                if (len_sq(push) > 0.0f) {
                    // Transfer upward reaction to swing arm
                    Vec3 f_wheel = push * (lk.mass * inv_dt * inv_dt * 0.25f);
                    Vec3 arm_vec = b.world_center - (chassis_pos + mat3_mul(chassis_rot, b.pivot_local));
                    // Positive torque pitches arm down; upward push pushes arm up (negative torque)
                    float tau_arm = dot(cross(arm_vec, f_wheel), side_dir);
                    res.bogie_torques[w] -= tau_arm;
                    b.load_force += maxf(0.0f, f_wheel.y);
                }
            }

            // Drive sprocket
            Vec3 sp_vel = chassis_vel + cross(chassis_omega, susp.sprocket.world_center - chassis_pos);
            project_circle_contact(lk.pos, lk.vel, susp.sprocket.world_center, sprocket_r, sp_vel, push);
            if (len_sq(push) > 0.0f) {
                Vec3 f_sp = push * (lk.mass * inv_dt * inv_dt * 0.35f);
                res.chassis_force -= f_sp;
                res.chassis_torque -= cross(susp.sprocket.world_center - chassis_pos, f_sp);
            }

            // Front tensioning idler
            Vec3 id_vel = chassis_vel + cross(chassis_omega, susp.idler.world_center - chassis_pos);
            project_circle_contact(lk.pos, lk.vel, susp.idler.world_center, susp.idler.radius + shoe_half_thick, id_vel, push);
            if (len_sq(push) > 0.0f) {
                Vec3 f_id = push * (lk.mass * inv_dt * inv_dt * 0.35f);
                total_pull_idler_x -= dot(f_id, fwd_dir);
                res.chassis_force -= f_id;
                res.chassis_torque -= cross(susp.idler.world_center - chassis_pos, f_id);
            }

            // Upper return rollers
            for (int r = 0; r < NUM_RETURN_ROLLERS; r++) {
                Vec3 r_vel = chassis_vel + cross(chassis_omega, susp.roller_world[r] - chassis_pos);
                project_circle_contact(lk.pos, lk.vel, susp.roller_world[r], susp.roller_radius + shoe_half_thick, r_vel, push);
                if (len_sq(push) > 0.0f) {
                    Vec3 f_r = push * (lk.mass * inv_dt * inv_dt * 0.2f);
                    res.chassis_force -= f_r;
                }
            }

            // Terrain surface contact + Bekker-Wong normal support
            TerrainSample ts = terrain.sample(lk.pos.x, lk.pos.z);
            float ground_y = ts.height + shoe_half_thick;
            if (lk.pos.y < ground_y) {
                float sink = ground_y - lk.pos.y;
                lk.pos.y = ground_y;
                lk.on_ground = true;
                // Tangential ground traction (Coulomb + soil cohesion shear)
                float normal_load = lk.mass * 9.81f + sink * ts.sinkage_k * 0.0004f;
                Vec3 v_horiz = lk.vel - ts.normal * dot(lk.vel, ts.normal);
                float vh = len(v_horiz);
                if (vh > 1e-4f) {
                    float max_shear = ts.cohesion * 0.025f + ts.friction_mu * normal_load;
                    float damp_f = minf(max_shear, vh * lk.mass * inv_dt * 0.75f);
                    lk.vel -= v_horiz * ((damp_f * dt) / (vh * lk.mass));
                }
            } else {
                lk.on_ground = false;
            }
        }
    }

    // 3. Derive XPBD velocities and accumulate chain strain diagnostic
    float max_strain = 0.0f;
    float tension_acc = 0.0f;
    for (int i = 0; i < NUM_TRACK_LINKS; i++) {
        TrackLink& lk = links[i];
        lk.vel = (lk.pos - lk.prev_pos) * inv_dt;
        // Clamp extreme velocity spikes from initial settling
        float spd = len(lk.vel);
        if (spd > 35.0f) {
            lk.vel = lk.vel * (35.0f / spd);
        }
        int j = (i + 1 < NUM_TRACK_LINKS) ? (i + 1) : 0;
        float dist = len(links[j].pos - lk.pos);
        float strain = fabsf(dist - link_pitch) / link_pitch;
        if (strain > max_strain) max_strain = strain;
        tension_acc += maxf(0.0f, dist - link_pitch) * 1.2e6f;
    }

    total_tension = tension_acc / static_cast<float>(NUM_TRACK_LINKS);
    res.idler_pull_x = total_pull_idler_x;
    res.max_link_strain = max_strain;
    return res;
}

} // namespace sim
