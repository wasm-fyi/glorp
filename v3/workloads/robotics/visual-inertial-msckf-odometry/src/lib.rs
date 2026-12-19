//! Multi-State Constraint Kalman Filter (MSCKF) Monocular Visual-Inertial Odometry.
//!
//! Pipeline over an agile 3D quadrotor flight:
//!   1. 180 Hz strapdown quaternion IMU mechanization + error-state covariance propagation (`nalgebra` + Memory64 Relaxed-SIMD GEMM)
//!   2. 18 Hz stochastic camera-clone state augmentation into sliding window & Memory64 clone archive
//!   3. Multi-view inverse-depth Levenberg-Marquardt 3D visual feature triangulation
//!   4. Left Nullspace Feature Marginalization (`A^T H_f = 0`), Mahalanobis Chi-Square gating,
//!      QR measurement compression, and Joseph-form EKF covariance update in Memory64

mod drone_sim;
mod imu_propagator;
mod mem64_ffi;
mod msckf_update;
mod triangulation;

use libm::floor;
use nalgebra::Vector3;
use rand_chacha::rand_core::SeedableRng;
use rand_chacha::ChaCha8Rng;
use xxhash_rust::xxh64::xxh64;

use crate::drone_sim::{
    camera_extrinsics, generate_landmarks, ground_truth_at, observe_camera_frame,
    synthesize_imu_sample, CAM_DT, IMU_DT, IMU_SUBSTEPS, NUM_CAM_FRAMES,
};
use crate::imu_propagator::{propagate_imu_and_cov, ImuState};
use crate::msckf_update::MsckfFilter;

#[inline]
fn q1e4(v: f64) -> i64 {
    floor(v * 10000.0 + 0.5) as i64
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    mem64_ffi::reset();

    let mut rng = ChaCha8Rng::seed_from_u64(0x4D53434B4656494Fu64);
    let (r_ic, p_ic) = camera_extrinsics();
    let landmarks = generate_landmarks(&mut rng);

    let gt0 = ground_truth_at(0.0);
    // Start with slightly perturbed initial biases & velocity so MSCKF must observe & converge them
    let init_imu = ImuState {
        q_gi: gt0.q_gi,
        bg: gt0.bg + Vector3::new(-0.004, 0.003, -0.003),
        v_g: gt0.v_g + Vector3::new(0.015, -0.012, 0.010),
        ba: gt0.ba + Vector3::new(0.015, -0.014, -0.012),
        p_g: gt0.p_g,
    };

    let mut filter = MsckfFilter::new(init_imu, r_ic, p_ic);
    let mut digest_words: Vec<i64> = Vec::with_capacity(NUM_CAM_FRAMES * 10 + 32);

    let mut total_pos_err = 0.0f64;

    for frame in 0..NUM_CAM_FRAMES {
        let t_frame = (frame as f64) * CAM_DT;

        if frame > 0 {
            let t_prev = ((frame - 1) as f64) * CAM_DT;
            for step in 0..IMU_SUBSTEPS {
                let t_imu = t_prev + (step as f64 + 0.5) * IMU_DT;
                let sample = synthesize_imu_sample(t_imu, IMU_DT, &mut rng);
                propagate_imu_and_cov(&mut filter.imu, &mut filter.cov, &sample);
            }
        }

        // Augment state with new camera clone at keyframe timestamp
        let cid = filter.augment_camera_clone(t_frame);

        // Observe 3D visual landmarks from true camera pose
        let gt = ground_truth_at(t_frame);
        let obs = observe_camera_frame(&gt, &landmarks, &r_ic, &p_ic, &mut rng);
        filter.ingest_observations(cid, &obs);

        // Run MSCKF nullspace marginalization, QR compression & Joseph EKF update
        filter.process_feature_updates(cid);

        let pos_err = (filter.imu.p_g - gt.p_g).norm();
        total_pos_err += pos_err;

        let cov_trace: f64 = (0..15).map(|i| filter.cov[(i, i)]).sum();

        digest_words.push(q1e4(filter.imu.p_g.x));
        digest_words.push(q1e4(filter.imu.p_g.y));
        digest_words.push(q1e4(filter.imu.p_g.z));
        digest_words.push(q1e4(filter.imu.v_g.x));
        digest_words.push(q1e4(filter.imu.v_g.y));
        digest_words.push(q1e4(filter.imu.v_g.z));
        digest_words.push(q1e4(filter.imu.bg.x * 100.0));
        digest_words.push(q1e4(filter.imu.ba.x * 10.0));
        digest_words.push(q1e4(pos_err));
        digest_words.push(q1e4(cov_trace));
    }

    // Read archived clone trajectory back from Wasm 3.0 Memory64 ring
    let n_arch = mem64_ffi::archive_count();
    let mut arch_sum = 0.0f64;
    for i in 0..n_arch {
        let p = mem64_ffi::read_clone_pos(i);
        arch_sum += p[0] + p[1] + p[2];
    }

    digest_words.push(filter.total_marginalized_tracks as i64);
    digest_words.push(filter.total_gated_outliers as i64);
    digest_words.push(filter.total_qr_updates as i64);
    digest_words.push(n_arch as i64);
    digest_words.push(q1e4(arch_sum));
    digest_words.push(q1e4(total_pos_err));

    let bytes: &[u8] = bytemuck::cast_slice(&digest_words);
    xxh64(bytes, 0x4D53434B46363456u64)
}
