use nalgebra::SVector;
use smallvec::SmallVec;

use crate::dataset::{OdeDataset, STATE_DIM};
use crate::rk4::{integrate_adjoint_rk4, integrate_forward_rk4};
use crate::vector_field::{dot_relaxed, VectorFieldParams, PARAM_COUNT};

pub struct BatchPassResult {
    pub mse_loss: f32,
    pub recon_err: f32,
    pub grad_norm: f32,
}

pub fn batch_forward_and_adjoint(
    params: &VectorFieldParams,
    ds: &OdeDataset,
    steps: usize,
    grad_out: &mut VectorFieldParams,
) -> BatchPassResult {
    for v in &mut grad_out.data {
        *v = 0.0;
    }

    let n = ds.z0.len();
    let inv_n = 1.0f32 / (n as f32);
    let mut loss_sum = 0.0f32;
    let mut recon_err_sum = 0.0f32;
    let mut sample_grad = VectorFieldParams::zeros();

    for i in 0..n {
        let z0 = ds.z0[i];
        let z_tgt = ds.z1_target[i];

        // Forward RK4 integration t=0 -> t=1
        let z1 = integrate_forward_rk4(params, z0, 0.0, 1.0, steps);
        let diff = z1 - z_tgt;
        let sq = diff.norm_squared();
        loss_sum += 0.5 * sq * inv_n;

        // Terminal adjoint a(1) = dL/dz(1) = (z1 - z_tgt) / N
        let adj1 = diff * inv_n;
        for v in &mut sample_grad.data {
            *v = 0.0;
        }

        // Backward augmented adjoint ODE t=1 -> t=0
        let (z0_rec, _adj0) = integrate_adjoint_rk4(params, z1, adj1, 1.0, 0.0, steps, &mut sample_grad);
        recon_err_sum += (z0_rec - z0).norm() * inv_n;

        for p in 0..PARAM_COUNT {
            grad_out.data[p] += sample_grad.data[p];
        }
    }

    let g_norm = libm::sqrtf(dot_relaxed(&grad_out.data, &grad_out.data));
    BatchPassResult {
        mse_loss: loss_sum,
        recon_err: recon_err_sum,
        grad_norm: g_norm,
    }
}

/// Validates continuous adjoint gradients against central finite differences on probe parameters.
pub fn verify_adjoint_vs_finite_diff(
    params: &VectorFieldParams,
    ds: &OdeDataset,
    steps: usize,
) -> f32 {
    let probe_indices: SmallVec<[usize; 8]> = smallvec::smallvec![0, 17, 192, 311, 520, 780];
    let mut adj_grad = VectorFieldParams::zeros();
    let _ = batch_forward_and_adjoint(params, ds, steps, &mut adj_grad);

    let eps = 1e-3f32;
    let mut p_probe = params.clone();
    let mut dot_prod = 0.0f32;
    let mut n_adj = 0.0f32;
    let mut n_fd = 0.0f32;

    let eval_loss = |p: &VectorFieldParams| -> f32 {
        let n = ds.z0.len();
        let inv_n = 1.0f32 / (n as f32);
        let mut s = 0.0f32;
        for i in 0..n {
            let z1 = integrate_forward_rk4(p, ds.z0[i], 0.0, 1.0, steps);
            let d: SVector<f32, STATE_DIM> = z1 - ds.z1_target[i];
            s += 0.5 * d.norm_squared() * inv_n;
        }
        s
    };

    for &idx in &probe_indices {
        let orig = p_probe.data[idx];
        p_probe.data[idx] = orig + eps;
        let lp = eval_loss(&p_probe);
        p_probe.data[idx] = orig - eps;
        let lm = eval_loss(&p_probe);
        p_probe.data[idx] = orig;

        let fd = (lp - lm) / (2.0 * eps);
        let ag = adj_grad.data[idx];
        dot_prod += fd * ag;
        n_fd += fd * fd;
        n_adj += ag * ag;
    }

    let denom = libm::sqrtf(n_fd * n_adj).max(1e-12);
    dot_prod / denom
}
