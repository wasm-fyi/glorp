mod arm7dof;

use arm7dof::{
    compute_kinematics, orientation_error, solve_nullspace_ik_step, Vec6, Vec7, DOF, Q_MAX, Q_MIN,
};
use nalgebra::{Matrix3, Vector3};
use xxhash_rust::xxh3::xxh3_64;

#[inline]
fn quant_i32(v: f32, scale: f32) -> i32 {
    let x = v * scale;
    if x >= 2147483520.0 {
        i32::MAX
    } else if x <= -2147483648.0 {
        i32::MIN
    } else if x >= 0.0 {
        (x + 0.5) as i32
    } else {
        (x - 0.5) as i32
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut q = Vec7::from_column_slice(&[0.0, -0.55, 0.0, -2.15, 0.0, 1.60, 0.78]);
    let obs_center = Vector3::new(0.24, 0.14, 0.48);
    let obs_radius = 0.11f32;

    let r_des = Matrix3::new(
        1.0, 0.0, 0.0,
        0.0, -1.0, 0.0,
        0.0, 0.0, -1.0,
    );

    let dt = 0.02f32;
    let steps = 160usize;
    let mut telemetry = [0i32; 32];
    let mut tel_idx = 0usize;

    let mut max_leakage = 0.0f32;
    let mut min_elbow_dist = 999.0f32;
    let mut accum_manip = 0.0f32;

    for step in 0..steps {
        let t = (step as f32) * dt;
        // Lissajous figure-8 SE(3) target trajectory in front workspace
        let p_des = Vector3::new(
            0.46 + 0.10 * libm::sinf(1.8 * t),
            0.18 * libm::sinf(0.9 * t),
            0.34 + 0.08 * libm::cosf(1.8 * t),
        );

        let kin = compute_kinematics(&q);
        let pos_err = p_des - kin.ee_pos;
        let rot_err = orientation_error(&kin.ee_rot, &r_des);

        let mut dx_err = Vec6::zeros();
        dx_err[0] = 6.5 * pos_err[0];
        dx_err[1] = 6.5 * pos_err[1];
        dx_err[2] = 6.5 * pos_err[2];
        dx_err[3] = 3.5 * rot_err[0];
        dx_err[4] = 3.5 * rot_err[1];
        dx_err[5] = 3.5 * rot_err[2];

        let (dq, manip, leakage) = solve_nullspace_ik_step(&kin, &q, &dx_err, &obs_center, obs_radius);
        if leakage > max_leakage {
            max_leakage = leakage;
        }
        let elbow_dist = (kin.elbow_pos - obs_center).norm();
        if elbow_dist < min_elbow_dist {
            min_elbow_dist = elbow_dist;
        }
        accum_manip += manip;

        // Integrate joint angles and enforce mechanical stops
        for i in 0..DOF {
            q[i] += dq[i] * dt;
            if q[i] < Q_MIN[i] {
                q[i] = Q_MIN[i];
            } else if q[i] > Q_MAX[i] {
                q[i] = Q_MAX[i];
            }
        }

        if step % 20 == 19 && tel_idx + 4 <= telemetry.len() {
            telemetry[tel_idx] = quant_i32(kin.ee_pos[0], 10000.0);
            telemetry[tel_idx + 1] = quant_i32(kin.ee_pos[1], 10000.0);
            telemetry[tel_idx + 2] = quant_i32(kin.ee_pos[2], 10000.0);
            telemetry[tel_idx + 3] = quant_i32(manip, 10000.0);
            tel_idx += 4;
        }
    }

    let final_kin = compute_kinematics(&q);
    let mut final_words = [0i32; 16];
    for i in 0..DOF {
        final_words[i] = quant_i32(q[i], 100000.0);
    }
    final_words[7] = quant_i32(final_kin.ee_pos[0], 100000.0);
    final_words[8] = quant_i32(final_kin.ee_pos[1], 100000.0);
    final_words[9] = quant_i32(final_kin.ee_pos[2], 100000.0);
    final_words[10] = quant_i32(final_kin.elbow_pos[0], 100000.0);
    final_words[11] = quant_i32(final_kin.elbow_pos[1], 100000.0);
    final_words[12] = quant_i32(final_kin.elbow_pos[2], 100000.0);
    final_words[13] = quant_i32(min_elbow_dist, 100000.0);
    final_words[14] = quant_i32(max_leakage, 100000.0);
    final_words[15] = quant_i32(accum_manip / (steps as f32), 100000.0);

    let mut bytes = [0u8; (32 + 16) * 4];
    for (idx, w) in telemetry.iter().chain(final_words.iter()).enumerate() {
        bytes[idx * 4..idx * 4 + 4].copy_from_slice(&w.to_le_bytes());
    }
    xxh3_64(&bytes)
}
