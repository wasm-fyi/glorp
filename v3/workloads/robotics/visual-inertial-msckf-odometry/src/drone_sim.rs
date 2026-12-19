//! Agile quadrotor 6-DOF spline trajectory, 180 Hz IMU, and 18 Hz monocular feature-track simulator.

use libm::{cos, log, sin, sqrt};
use nalgebra::{Matrix3, UnitQuaternion, Vector2, Vector3};
use rand_chacha::rand_core::RngCore;
use rand_chacha::ChaCha8Rng;

pub const GRAVITY_Z: f64 = -9.81;
pub const NUM_CAM_FRAMES: usize = 34;
pub const IMU_SUBSTEPS: usize = 10;
pub const CAM_DT: f64 = 0.055; // ~18.2 Hz camera keyframes
pub const IMU_DT: f64 = CAM_DT / (IMU_SUBSTEPS as f64);
pub const NUM_LANDMARKS: usize = 280;

#[derive(Clone, Copy)]
pub struct ImuSample {
    pub gyro: Vector3<f64>,
    pub accel: Vector3<f64>,
    pub dt: f64,
}

#[derive(Clone, Copy)]
pub struct FeatureObs {
    pub landmark_id: u32,
    pub uv: Vector2<f64>, // normalized pinhole coordinates (X/Z, Y/Z)
}

#[derive(Clone, Copy)]
pub struct GroundTruthState {
    pub q_gi: UnitQuaternion<f64>,
    pub p_g: Vector3<f64>,
    pub v_g: Vector3<f64>,
    pub bg: Vector3<f64>,
    pub ba: Vector3<f64>,
}

/// Fixed IMU-to-Camera extrinsics (downward-forward tilted drone VIO camera).
pub fn camera_extrinsics() -> (Matrix3<f64>, Vector3<f64>) {
    // Camera +Z points forward (+X body) tilted slightly down (-Z body)
    // Camera +X points right (-Y body), Camera +Y points down-back
    let pitch = 0.35f64; // ~20 deg downward tilt
    let cp = cos(pitch);
    let sp = sin(pitch);
    // Columns of R_IC are camera axes expressed in IMU frame
    let cam_x = Vector3::new(0.0, -1.0, 0.0);
    let cam_y = Vector3::new(-sp, 0.0, -cp);
    let cam_z = Vector3::new(cp, 0.0, -sp);
    let r_ic = Matrix3::from_columns(&[cam_x, cam_y, cam_z]);
    let p_ic = Vector3::new(0.08, 0.0, -0.04);
    (r_ic, p_ic)
}

pub fn box_muller_gauss(rng: &mut ChaCha8Rng) -> f64 {
    let u1 = ((rng.next_u32() as f64) + 1.0) / ((u32::MAX as f64) + 2.0);
    let u2 = ((rng.next_u32() as f64) + 0.5) / ((u32::MAX as f64) + 1.0);
    sqrt(-2.0 * log(u1)) * cos(2.0 * core::f64::consts::PI * u2)
}

fn eval_pos(t: f64) -> Vector3<f64> {
    let w = 1.45;
    Vector3::new(
        2.6 * sin(w * t) + 0.35 * t,
        1.5 * sin(2.0 * w * t) * 0.5 + 0.45 * (1.0 - cos(0.9 * t)),
        2.2 + 0.55 * sin(1.25 * t) + 0.15 * cos(2.1 * t),
    )
}

fn eval_euler(t: f64) -> Vector3<f64> {
    Vector3::new(
        0.18 * sin(1.6 * t),         // roll
        0.14 * cos(1.3 * t),         // pitch
        0.48 * sin(0.85 * t) + 0.25 * t, // yaw
    )
}

fn rot_from_euler(e: Vector3<f64>) -> Matrix3<f64> {
    let (sr, cr) = (sin(e.x), cos(e.x));
    let (sp, cp) = (sin(e.y), cos(e.y));
    let (sy, cy) = (sin(e.z), cos(e.z));
    Matrix3::new(
        cy * cp,
        cy * sp * sr - sy * cr,
        cy * sp * cr + sy * sr,
        sy * cp,
        sy * sp * sr + cy * cr,
        sy * sp * cr - cy * sr,
        -sp,
        cp * sr,
        cp * cr,
    )
}

pub fn ground_truth_at(t: f64) -> GroundTruthState {
    let eps = 1e-4;
    let p = eval_pos(t);
    let p_m = eval_pos(t - eps);
    let p_p = eval_pos(t + eps);
    let v = (p_p - p_m) / (2.0 * eps);

    let r = rot_from_euler(eval_euler(t));
    let q_gi = UnitQuaternion::from_matrix(&r);

    // True slowly-varying IMU biases
    let bg = Vector3::new(0.012, -0.009, 0.007);
    let ba = Vector3::new(-0.045, 0.032, 0.028);

    GroundTruthState {
        q_gi,
        p_g: p,
        v_g: v,
        bg,
        ba,
    }
}

/// Synthesize noisy 180 Hz IMU reading at time `t`.
pub fn synthesize_imu_sample(t: f64, dt: f64, rng: &mut ChaCha8Rng) -> ImuSample {
    let eps = 1e-4;
    let p_m = eval_pos(t - eps);
    let p_0 = eval_pos(t);
    let p_p = eval_pos(t + eps);
    let a_world = (p_p - 2.0 * p_0 + p_m) / (eps * eps);

    let r_m = rot_from_euler(eval_euler(t - eps));
    let r_0 = rot_from_euler(eval_euler(t));
    let r_p = rot_from_euler(eval_euler(t + eps));
    let r_dot = (r_p - r_m) / (2.0 * eps);
    // [omega_I]_x = R_GI^T * d(R_GI)/dt
    let omega_skew = r_0.transpose() * r_dot;
    let omega_true = Vector3::new(omega_skew[(2, 1)], omega_skew[(0, 2)], omega_skew[(1, 0)]);

    let g_vec = Vector3::new(0.0, 0.0, GRAVITY_Z);
    let spec_force_true = r_0.transpose() * (a_world - g_vec);

    let gt = ground_truth_at(t);
    let sig_g = 0.0035;
    let sig_a = 0.025;

    let gyro = omega_true
        + gt.bg
        + Vector3::new(
            box_muller_gauss(rng) * sig_g,
            box_muller_gauss(rng) * sig_g,
            box_muller_gauss(rng) * sig_g,
        );
    let accel = spec_force_true
        + gt.ba
        + Vector3::new(
            box_muller_gauss(rng) * sig_a,
            box_muller_gauss(rng) * sig_a,
            box_muller_gauss(rng) * sig_a,
        );

    ImuSample { gyro, accel, dt }
}

/// Procedurally scatter 3D visual landmarks across floor, walls, and columns around the flight path.
pub fn generate_landmarks(rng: &mut ChaCha8Rng) -> Vec<Vector3<f64>> {
    let mut lms = Vec::with_capacity(NUM_LANDMARKS);
    for i in 0..NUM_LANDMARKS {
        let u0 = (rng.next_u32() as f64) / (u32::MAX as f64);
        let u1 = (rng.next_u32() as f64) / (u32::MAX as f64);
        let u2 = (rng.next_u32() as f64) / (u32::MAX as f64);

        let pt = match i % 4 {
            0 => {
                // Ground/floor textured landmarks
                Vector3::new(-2.0 + 12.0 * u0, -5.0 + 10.0 * u1, 0.05 + 0.45 * u2)
            }
            1 => {
                // Forward wall & mid-field landmarks
                Vector3::new(4.0 + 6.5 * u0, -5.5 + 11.0 * u1, 0.2 + 4.5 * u2)
            }
            2 => {
                // Left/right corridor structures
                let side = if (i & 4) == 0 { 1.0 } else { -1.0 };
                Vector3::new(-1.0 + 10.5 * u0, side * (3.2 + 3.2 * u1), 0.3 + 4.0 * u2)
            }
            _ => {
                // Mid-air poles & rafters
                Vector3::new(0.5 + 9.5 * u0, -4.0 + 8.0 * u1, 0.8 + 3.2 * u2)
            }
        };
        lms.push(pt);
    }
    lms
}

/// Project visible 3D landmarks into normalized monocular camera frame with pixel noise & rare outliers.
pub fn observe_camera_frame(
    gt: &GroundTruthState,
    landmarks: &[Vector3<f64>],
    r_ic: &Matrix3<f64>,
    p_ic: &Vector3<f64>,
    rng: &mut ChaCha8Rng,
) -> Vec<FeatureObs> {
    let r_gi = gt.q_gi.to_rotation_matrix().into_inner();
    let r_gc = r_gi * r_ic;
    let p_gc = gt.p_g + r_gi * p_ic;
    let r_cg = r_gc.transpose();

    let mut obs = Vec::with_capacity(96);
    let sig_uv = 0.0022; // ~1.0 px on 450px focal length

    for (idx, lm) in landmarks.iter().enumerate() {
        let p_c = r_cg * (*lm - p_gc);
        if p_c.z < 0.7 || p_c.z > 22.0 {
            continue;
        }
        let u = p_c.x / p_c.z;
        let v = p_c.y / p_c.z;
        // 90-degree horizontal / 74-degree vertical FOV
        if u.abs() > 0.92 || v.abs() > 0.72 {
            continue;
        }

        let mut nu = box_muller_gauss(rng) * sig_uv;
        let mut nv = box_muller_gauss(rng) * sig_uv;
        // Inject ~2.5% visual tracking outliers to exercise Mahalanobis chi-square gating
        if (rng.next_u32() % 40) == 0 {
            nu += 0.14 * if (rng.next_u32() & 1) == 0 { 1.0 } else { -1.0 };
            nv += 0.12 * if (rng.next_u32() & 1) == 0 { 1.0 } else { -1.0 };
        }

        obs.push(FeatureObs {
            landmark_id: idx as u32,
            uv: Vector2::new(u + nu, v + nv),
        });
    }

    obs
}
