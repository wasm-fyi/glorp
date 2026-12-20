use crate::iekf::RightInvariantEkf;
use crate::lie_se23::{so3_exp, so3_log, Se23};
use nalgebra::Vector3;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

fn sample_normal(rng: &mut ChaCha8Rng) -> f64 {
    // Box-Muller deterministic Gaussian sample from ChaCha8
    let u1 = ((rng.next_u64() >> 11) as f64 + 1.0) / ((1u64 << 53) as f64 + 1.0);
    let u2 = ((rng.next_u64() >> 11) as f64) / ((1u64 << 53) as f64);
    let r = libm::sqrt(-2.0 * libm::log(u1));
    r * libm::cos(6.283185307179586 * u2)
}

fn sample_vec3(rng: &mut ChaCha8Rng, sigma: f64) -> Vector3<f64> {
    Vector3::new(
        sample_normal(rng) * sigma,
        sample_normal(rng) * sigma,
        sample_normal(rng) * sigma,
    )
}

pub struct VioRunSummary {
    pub final_pos_err: f64,
    pub final_rot_err: f64,
    pub final_vel_err: f64,
    pub bias_err_norm: f64,
    pub cov_trace: f64,
    pub accepted_obs: u64,
    pub rejected_obs: u64,
    pub x_mat_checksum: f64,
}

pub fn run_vio_simulation() -> VioRunSummary {
    let mut rng = ChaCha8Rng::seed_from_u64(0x49454B46_53453233);

    // 12 static 3D landmarks around an agile figure-8 flight/legged arena
    let landmarks = [
        Vector3::new( 6.0,  4.0,  2.5),
        Vector3::new(-5.5,  4.5,  1.8),
        Vector3::new( 5.0, -5.0,  3.0),
        Vector3::new(-6.0, -4.0,  2.2),
        Vector3::new( 0.0,  7.0,  4.0),
        Vector3::new( 0.0, -7.0,  1.5),
        Vector3::new( 8.0,  0.0,  3.2),
        Vector3::new(-8.0,  0.5,  2.8),
        Vector3::new( 3.2,  2.5,  5.0),
        Vector3::new(-3.4, -2.6,  4.5),
        Vector3::new( 3.5, -3.0,  0.8),
        Vector3::new(-3.0,  3.2,  0.9),
    ];

    let true_bg = Vector3::new(0.015, -0.012, 0.008);
    let true_ba = Vector3::new(-0.08, 0.06, -0.05);
    let gravity = Vector3::new(0.0, 0.0, -9.81);

    let dt = 0.01;
    let steps = 400; // 4.0 seconds of 100 Hz IMU + 20 Hz VIO/odometry

    let traj_eval = |t: f64| -> (Vector3<f64>, Vector3<f64>, Vector3<f64>, Vector3<f64>, Vector3<f64>) {
        // Smooth 3D figure-8 trajectory: p(t), v(t), a(t), rpy(t), omega_body(t)
        let w = 1.4;
        let px = 4.0 * libm::sin(w * t);
        let py = 2.4 * libm::sin(2.0 * w * t);
        let pz = 2.0 + 0.6 * libm::cos(w * t);

        let vx = 4.0 * w * libm::cos(w * t);
        let vy = 4.8 * w * libm::cos(2.0 * w * t);
        let vz = -0.6 * w * libm::sin(w * t);

        let ax = -4.0 * w * w * libm::sin(w * t);
        let ay = -9.6 * w * w * libm::sin(2.0 * w * t);
        let az = -0.6 * w * w * libm::cos(w * t);

        let phi = Vector3::new(
            0.22 * libm::sin(1.2 * t),
            0.18 * libm::cos(0.9 * t),
            0.85 * t,
        );
        let omega = Vector3::new(
            0.22 * 1.2 * libm::cos(1.2 * t),
            -0.18 * 0.9 * libm::sin(0.9 * t),
            0.85,
        );
        (
            Vector3::new(px, py, pz),
            Vector3::new(vx, vy, vz),
            Vector3::new(ax, ay, az),
            phi,
            omega,
        )
    };

    let (p0, v0, _, phi0, _) = traj_eval(0.0);
    let r0 = so3_exp(&phi0);
    // Deliberately initialize RI-EKF with large initial pose error (25 deg attitude, 1.2 m pos)
    let init_err_rot = so3_exp(&Vector3::new(0.28, -0.25, 0.35));
    let init_x = Se23 {
        r: init_err_rot * r0,
        v: v0 + Vector3::new(0.5, -0.4, 0.3),
        p: p0 + Vector3::new(-0.9, 0.8, -0.4),
    };
    let mut iekf = RightInvariantEkf::new(init_x, Vector3::zeros(), Vector3::zeros());

    let mut pos_err_sum = 0.0;
    let mut rot_err_sum = 0.0;
    let mut vel_err_sum = 0.0;
    let mut last_r_true = r0;
    let mut last_v_true = v0;
    let mut last_p_true = p0;

    for step in 1..=steps {
        let t = (step as f64) * dt;
        let (p_true, v_true, a_true, phi_true, omega_world) = traj_eval(t);
        let r_true = so3_exp(&phi_true);

        // True specific force & body angular velocity
        let omega_body = r_true.transpose() * omega_world;
        let accel_body = r_true.transpose() * (a_true - gravity);

        let omega_m = omega_body + true_bg + sample_vec3(&mut rng, 0.004);
        let accel_m = accel_body + true_ba + sample_vec3(&mut rng, 0.025);

        iekf.propagate(&omega_m, &accel_m, dt);

        // Every 5 steps (20 Hz): fuse 6 visible landmarks + body velocity odometer (with occasional outlier)
        if step % 5 == 0 {
            let mut lm_batch = [Vector3::zeros(); 6];
            let mut meas_batch = [Vector3::zeros(); 6];
            for k in 0..6 {
                let idx = (step / 5 + k * 2) % landmarks.len();
                let lm = landmarks[idx];
                let mut y = r_true.transpose() * (lm - p_true) + sample_vec3(&mut rng, 0.03);
                // Inject deterministic outlier on step 150 landmark 2 to exercise chi^2 branch-hint gate
                if step == 150 && k == 2 {
                    y += Vector3::new(3.5, -2.8, 4.1);
                }
                lm_batch[k] = lm;
                meas_batch[k] = y;
            }
            iekf.update_landmarks(&lm_batch, &meas_batch, 0.03 * 0.03);

            let y_vel = r_true.transpose() * v_true + sample_vec3(&mut rng, 0.02);
            iekf.update_body_velocity(&y_vel, 0.02 * 0.02);
        }

        if step > 100 {
            pos_err_sum += (iekf.x.p - p_true).norm();
            vel_err_sum += (iekf.x.v - v_true).norm();
            rot_err_sum += so3_log(&(iekf.x.r * r_true.transpose())).norm();
        }
        last_r_true = r_true;
        last_v_true = v_true;
        last_p_true = p_true;
    }

    let m5 = iekf.x.to_matrix5();
    let x_mat_checksum = m5.iter().enumerate().fold(0.0, |acc, (i, &v)| {
        acc + v * ((i as f64) * 0.13 + 1.0)
    });

    VioRunSummary {
        final_pos_err: (iekf.x.p - last_p_true).norm() + pos_err_sum / 300.0,
        final_rot_err: so3_log(&(iekf.x.r * last_r_true.transpose())).norm() + rot_err_sum / 300.0,
        final_vel_err: (iekf.x.v - last_v_true).norm() + vel_err_sum / 300.0,
        bias_err_norm: (iekf.bg - true_bg).norm() + (iekf.ba - true_ba).norm(),
        cov_trace: iekf.p_cov.trace(),
        accepted_obs: iekf.accepted_obs,
        rejected_obs: iekf.rejected_obs,
        x_mat_checksum,
    }
}
