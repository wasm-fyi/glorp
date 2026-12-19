mod heat_model;
mod simd;
mod tikhonov;

use heat_model::{
    add_deterministic_noise, build_sensitivity_matrix, synthesize_true_flux, FluxProfile,
    SlabParams,
};
use simd::simd_l2_diff_f32;
use tikhonov::select_regularization;
use xxhash_rust::xxh64::xxh64;

#[inline]
fn mix64(h: u64, x: u64) -> u64 {
    let mut z = h ^ x;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

#[inline]
fn quantize_f64(v: f64, scale: f64) -> u64 {
    if !v.is_finite() {
        return 0;
    }
    ((v * scale).round() as i64) as u64
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let params = SlabParams {
        thickness: 0.036,
        alpha: 1.2e-5,
        k_cond: 45.0,
        dt: 1.25,
        n_steps: 32,
        sensor_depths: [0.005, 0.011],
    };

    let a = build_sensitivity_matrix(&params);
    let profiles = [
        (FluxProfile::GaussianDoublePulse, 0.14, 0x14c9_0001u64),
        (FluxProfile::TriangularRamp, 0.18, 0x14c9_0002u64),
        (FluxProfile::StepQuench, 0.16, 0x14c9_0003u64),
    ];

    let mut acc = 0xcbf2_9ce4_8422_2325u64;
    for (idx, &(prof, sigma, seed)) in profiles.iter().enumerate() {
        let q_true = synthesize_true_flux(params.n_steps, params.dt, prof);
        let y_clean = &a * &q_true;
        let (y_noisy, delta_noise) = add_deterministic_noise(&y_clean, sigma, seed);

        let (svd, sel) = select_regularization(&a, &y_noisy, delta_noise);
        let cond = svd.condition_number();
        assert!(cond > 10.0);

        let q_true_f32: Vec<f32> = q_true.iter().map(|&v| v as f32).collect();
        let q_lc_f32: Vec<f32> = sel.q_lcurve.iter().map(|&v| v as f32).collect();
        let q_mz_f32: Vec<f32> = sel.q_morozov.iter().map(|&v| v as f32).collect();
        let q_gcv_f32: Vec<f32> = sel.q_gcv.iter().map(|&v| v as f32).collect();

        let (err_lc, ref_sq) = simd_l2_diff_f32(&q_lc_f32, &q_true_f32);
        let (err_mz, _) = simd_l2_diff_f32(&q_mz_f32, &q_true_f32);
        let (err_gcv, _) = simd_l2_diff_f32(&q_gcv_f32, &q_true_f32);

        let rel_lc = libm::sqrt((err_lc / ref_sq) as f64);
        let rel_mz = libm::sqrt((err_mz / ref_sq) as f64);
        let rel_gcv = libm::sqrt((err_gcv / ref_sq) as f64);
        assert!(rel_lc < 0.55 && rel_mz < 0.55 && rel_gcv < 0.55);

        acc = mix64(acc, idx as u64);
        acc = mix64(acc, quantize_f64(cond, 100.0));
        acc = mix64(acc, quantize_f64(sel.lambda_lcurve * 1e6, 1000.0));
        acc = mix64(acc, quantize_f64(sel.max_curvature, 1000.0));
        acc = mix64(acc, quantize_f64(sel.lambda_morozov * 1e6, 1000.0));
        acc = mix64(acc, quantize_f64(sel.lambda_gcv * 1e6, 1000.0));
        acc = mix64(acc, quantize_f64(rel_lc, 100_000.0));
        acc = mix64(acc, quantize_f64(rel_mz, 100_000.0));
        acc = mix64(acc, quantize_f64(rel_gcv, 100_000.0));

        let mut q_bytes = Vec::with_capacity(params.n_steps * 4);
        for &v in sel.q_lcurve.iter() {
            q_bytes.extend_from_slice(&((v * 1000.0).round() as i32).to_le_bytes());
        }
        acc = mix64(acc, xxh64(&q_bytes, acc));
    }

    acc
}
