use nalgebra::SVector;

use crate::dataset::STATE_DIM;
use crate::vector_field::{eval_vector_field, eval_with_vjp, VectorFieldParams, PARAM_COUNT};

#[inline(never)]
pub fn rk4_forward_step_tail(
    params: &VectorFieldParams,
    z: SVector<f32, STATE_DIM>,
    t: f32,
    h: f32,
    step: usize,
    total_steps: usize,
) -> SVector<f32, STATE_DIM> {
    if step >= total_steps {
        return z;
    }
    let k1 = eval_vector_field(params, &z, t);
    let k2 = eval_vector_field(params, &(z + k1 * (0.5 * h)), t + 0.5 * h);
    let k3 = eval_vector_field(params, &(z + k2 * (0.5 * h)), t + 0.5 * h);
    let k4 = eval_vector_field(params, &(z + k3 * h), t + h);
    let z_next = z + (k1 + k2 * 2.0 + k3 * 2.0 + k4) * (h / 6.0);

    rk4_forward_step_tail(params, z_next, t + h, h, step + 1, total_steps)
}

pub fn integrate_forward_rk4(
    params: &VectorFieldParams,
    z0: SVector<f32, STATE_DIM>,
    t0: f32,
    t1: f32,
    steps: usize,
) -> SVector<f32, STATE_DIM> {
    let h = (t1 - t0) / (steps as f32);
    rk4_forward_step_tail(params, z0, t0, h, 0, steps)
}

/// Memory-constant continuous adjoint RK4 integration backward from t1 to t0.
/// Simultaneously integrates:
///   dz/dt     =  f(z, t; theta)
///   da/dt     = -a^T (df/dz)
///   dgrad/dt  = -a^T (df/dtheta)
pub fn integrate_adjoint_rk4(
    params: &VectorFieldParams,
    z1: SVector<f32, STATE_DIM>,
    adj1: SVector<f32, STATE_DIM>,
    t1: f32,
    t0: f32,
    steps: usize,
    grad_theta: &mut VectorFieldParams,
) -> (SVector<f32, STATE_DIM>, SVector<f32, STATE_DIM>) {
    // Negative step h_back < 0 integrates backward from t1 to t0
    let h = (t0 - t1) / (steps as f32);
    let mut z = z1;
    let mut a = adj1;
    let mut t = t1;

    let mut stage_g = VectorFieldParams::zeros();

    for _ in 0..steps {
        // Stage 1 at (z, a, t)
        for v in &mut stage_g.data {
            *v = 0.0;
        }
        let (fz1, vjp_z1) = eval_with_vjp(params, &z, t, &a, &mut stage_g, -(h / 6.0));
        let da1 = -vjp_z1;
        for i in 0..PARAM_COUNT {
            grad_theta.data[i] += stage_g.data[i];
        }

        // Stage 2 at (z + 0.5*h*fz1, a + 0.5*h*da1, t + 0.5*h)
        for v in &mut stage_g.data {
            *v = 0.0;
        }
        let z2 = z + fz1 * (0.5 * h);
        let a2 = a + da1 * (0.5 * h);
        let (fz2, vjp_z2) = eval_with_vjp(params, &z2, t + 0.5 * h, &a2, &mut stage_g, -(h / 3.0));
        let da2 = -vjp_z2;
        for i in 0..PARAM_COUNT {
            grad_theta.data[i] += stage_g.data[i];
        }

        // Stage 3 at (z + 0.5*h*fz2, a + 0.5*h*da2, t + 0.5*h)
        for v in &mut stage_g.data {
            *v = 0.0;
        }
        let z3 = z + fz2 * (0.5 * h);
        let a3 = a + da2 * (0.5 * h);
        let (fz3, vjp_z3) = eval_with_vjp(params, &z3, t + 0.5 * h, &a3, &mut stage_g, -(h / 3.0));
        let da3 = -vjp_z3;
        for i in 0..PARAM_COUNT {
            grad_theta.data[i] += stage_g.data[i];
        }

        // Stage 4 at (z + h*fz3, a + h*da3, t + h)
        for v in &mut stage_g.data {
            *v = 0.0;
        }
        let z4 = z + fz3 * h;
        let a4 = a + da3 * h;
        let (fz4, vjp_z4) = eval_with_vjp(params, &z4, t + h, &a4, &mut stage_g, -(h / 6.0));
        let da4 = -vjp_z4;
        for i in 0..PARAM_COUNT {
            grad_theta.data[i] += stage_g.data[i];
        }

        z += (fz1 + fz2 * 2.0 + fz3 * 2.0 + fz4) * (h / 6.0);
        a += (da1 + da2 * 2.0 + da3 * 2.0 + da4) * (h / 6.0);
        t += h;
    }

    (z, a)
}
