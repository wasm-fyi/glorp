mod adjoint;
mod dataset;
mod optimizer;
mod rk4;
mod vector_field;

use adjoint::{batch_forward_and_adjoint, verify_adjoint_vs_finite_diff};
use dataset::{synthesize_flow_dataset, STATE_DIM};
use optimizer::AdamW;
use rk4::integrate_forward_rk4;
use vector_field::VectorFieldParams;
use xxhash_rust::xxh64::xxh64;

#[inline]
fn mix64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211u64)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ds = synthesize_flow_dataset(24, 0x4E4F_4445_4144_4A31u64);
    let mut params = VectorFieldParams::init_xavier(0x7654_3210_FEDC_BA98u64);
    let mut grads = VectorFieldParams::zeros();
    let mut opt = AdamW::new(0.035, 1e-3);

    const RK4_STEPS: usize = 6;
    const EPOCHS: usize = 8;

    // Verify adjoint gradient cosine similarity against central finite differences
    let fd_cos = verify_adjoint_vs_finite_diff(&params, &ds, RK4_STEPS);

    let mut digest = 0xCBF29CE484222325u64;
    digest = mix64(digest, libm::roundf(fd_cos * 10000.0) as i32 as i64 as u64);

    for epoch in 0..EPOCHS {
        let pass = batch_forward_and_adjoint(&params, &ds, RK4_STEPS, &mut grads);
        let lr_mult = 0.5 * (1.0 + libm::cosf(core::f32::consts::PI * (epoch as f32) / (EPOCHS as f32)));
        opt.step(&mut params, &grads, lr_mult.max(0.15));

        digest = mix64(digest, libm::roundf(pass.mse_loss * 10000.0) as i32 as i64 as u64);
        digest = mix64(digest, libm::roundf(pass.recon_err * 10000.0) as i32 as i64 as u64);
        digest = mix64(digest, libm::roundf(pass.grad_norm * 1000.0) as i32 as i64 as u64);
    }

    // Evaluate final trained continuous-depth trajectories on held-out probes
    let test_ds = synthesize_flow_dataset(16, 0x1234_ABCD_5678_EF00u64);
    let mut q_preds = Vec::with_capacity(test_ds.z0.len() * STATE_DIM);
    let mut test_mse = 0.0f32;
    for (z0, zt) in test_ds.z0.iter().zip(test_ds.z1_target.iter()) {
        let pred = integrate_forward_rk4(&params, *z0, 0.0, 1.0, RK4_STEPS);
        test_mse += 0.5 * (pred - *zt).norm_squared() / (test_ds.z0.len() as f32);
        for d in 0..STATE_DIM {
            q_preds.push(libm::roundf(pred[d] * 10000.0) as i32);
        }
    }
    digest = mix64(digest, libm::roundf(test_mse * 10000.0) as i32 as i64 as u64);

    let pred_bytes = unsafe {
        core::slice::from_raw_parts(q_preds.as_ptr() as *const u8, q_preds.len() * 4)
    };
    digest = mix64(digest, xxh64(pred_bytes, 0xA0DEu64));

    let mut q_params = Vec::with_capacity(params.data.len());
    for &w in &params.data {
        q_params.push(libm::roundf(w * 10000.0) as i32);
    }
    let param_bytes = unsafe {
        core::slice::from_raw_parts(q_params.as_ptr() as *const u8, q_params.len() * 4)
    };
    digest = mix64(digest, xxh64(param_bytes, 0xB0DEu64));

    digest
}
