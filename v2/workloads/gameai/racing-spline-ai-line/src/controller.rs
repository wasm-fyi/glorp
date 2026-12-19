use glam::Vec2;
use crate::optimizer::LineSolution;
use crate::speed_profile::SpeedProfile;
use crate::track::TRACK_N;

pub struct SimTelemetry {
    pub total_ticks: u32,
    pub max_cte: f32,
    pub avg_speed: f32,
    pub brake_ticks: u32,
    pub final_pos: Vec2,
    pub final_speed: f32,
}

/// Closed-loop PID + Pure-Pursuit AI driver tracking the minimum-curvature spline
/// and friction-circle speed profile across 2 laps with bicycle vehicle dynamics.
pub fn simulate_ai_driver(line: &LineSolution, profile: &SpeedProfile) -> SimTelemetry {
    let wheelbase = 2.75f32;
    let dt = 0.04f32; // 25 Hz control loop

    let mut pos = Vec2::new(line.points_x[0], line.points_y[0]);
    let p1 = Vec2::new(line.points_x[1], line.points_y[1]);
    let mut yaw = libm::atan2f(p1.y - pos.y, p1.x - pos.x);
    let mut speed = profile.v_profile[0] * 0.65;

    let mut nearest_idx = 0usize;
    let mut prev_cte = 0.0f32;
    let mut int_cte = 0.0f32;
    let mut max_cte = 0.0f32;
    let mut speed_sum = 0.0f32;
    let mut brake_ticks = 0u32;
    let mut laps_completed = 0u32;
    let mut ticks = 0u32;

    while laps_completed < 2 && ticks < 2400 {
        // Local search around nearest track station
        let mut best_d2 = f32::MAX;
        let mut best_i = nearest_idx;
        for off in 0..18 {
            let cand = (nearest_idx + TRACK_N + off - 4) % TRACK_N;
            let cp = Vec2::new(line.points_x[cand], line.points_y[cand]);
            let d2 = (cp - pos).length_squared();
            if d2 < best_d2 {
                best_d2 = d2;
                best_i = cand;
            }
        }
        if nearest_idx > TRACK_N - 24 && best_i < 24 {
            laps_completed += 1;
        }
        nearest_idx = best_i;

        // Lookahead target for pure-pursuit + PID cross-track error damping
        let lookahead_dist = (4.5 + 0.35 * speed).clamp(5.0, 26.0);
        let mut accum = 0.0f32;
        let mut la_idx = nearest_idx;
        while accum < lookahead_dist {
            accum += line.ds[la_idx];
            la_idx = (la_idx + 1) % TRACK_N;
        }
        let target_pt = Vec2::new(line.points_x[la_idx], line.points_y[la_idx]);
        let to_target = target_pt - pos;
        let target_yaw = libm::atan2f(to_target.y, to_target.x);
        let mut alpha_err = target_yaw - yaw;
        while alpha_err > core::f32::consts::PI {
            alpha_err -= core::f32::consts::TAU;
        }
        while alpha_err < -core::f32::consts::PI {
            alpha_err += core::f32::consts::TAU;
        }

        // Cross-track error relative to local segment
        let seg_a = Vec2::new(line.points_x[nearest_idx], line.points_y[nearest_idx]);
        let seg_b = Vec2::new(
            line.points_x[(nearest_idx + 1) % TRACK_N],
            line.points_y[(nearest_idx + 1) % TRACK_N],
        );
        let seg_dir = (seg_b - seg_a).normalize_or_zero();
        let rel = pos - seg_a;
        let cte = seg_dir.x * rel.y - seg_dir.y * rel.x;
        max_cte = max_cte.max(cte.abs());

        int_cte = (int_cte + cte * dt).clamp(-4.0, 4.0);
        let d_cte = (cte - prev_cte) / dt;
        prev_cte = cte;

        let pp_steer = libm::atan2f(2.0 * wheelbase * libm::sinf(alpha_err), lookahead_dist);
        let pid_corr = (-0.045 * cte - 0.008 * int_cte - 0.015 * d_cte).clamp(-0.22, 0.22);
        let steer = (pp_steer + pid_corr).clamp(-0.55, 0.55);

        // Speed controller tracking target speed profile + brake-point lookahead
        let brake_idx = (nearest_idx + 3) % TRACK_N;
        let v_target = profile.v_profile[nearest_idx].min(profile.v_profile[brake_idx]);
        let v_err = v_target - speed;
        let accel_cmd = if v_err < -0.5 || profile.brake_zones[nearest_idx] != 0 && speed > v_target {
            brake_ticks += 1;
            (v_err * 3.8).clamp(-18.0, 0.0)
        } else {
            (v_err * 2.4).clamp(-6.0, 11.5)
        };

        // Kinematic bicycle update with lateral grip clamping
        speed = (speed + accel_cmd * dt).clamp(2.0, 88.0);
        let yaw_rate = (speed / wheelbase) * libm::tanf(steer);
        yaw += yaw_rate * dt;
        pos += Vec2::new(libm::cosf(yaw), libm::sinf(yaw)) * (speed * dt);

        speed_sum += speed;
        ticks += 1;
    }

    SimTelemetry {
        total_ticks: ticks,
        max_cte,
        avg_speed: speed_sum / (ticks.max(1) as f32),
        brake_ticks,
        final_pos: pos,
        final_speed: speed,
    }
}
