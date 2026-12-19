//! Error-State Quaternion IMU Strapdown Mechanization & Covariance Propagation.

use nalgebra::{DMatrix, Matrix3, UnitQuaternion, Vector3};

use crate::drone_sim::{ImuSample, GRAVITY_Z};
use crate::mem64_ffi;

#[derive(Clone)]
pub struct ImuState {
    pub q_gi: UnitQuaternion<f64>,
    pub bg: Vector3<f64>,
    pub v_g: Vector3<f64>,
    pub ba: Vector3<f64>,
    pub p_g: Vector3<f64>,
}

#[inline]
pub fn skew(v: &Vector3<f64>) -> Matrix3<f64> {
    Matrix3::new(0.0, -v.z, v.y, v.z, 0.0, -v.x, -v.y, v.x, 0.0)
}

#[inline]
pub fn quat_exp(delta_theta: &Vector3<f64>) -> UnitQuaternion<f64> {
    let angle = delta_theta.norm();
    if angle < 1e-10 {
        UnitQuaternion::identity()
    } else {
        UnitQuaternion::from_scaled_axis(*delta_theta)
    }
}

/// Propagate 15-DOF IMU state and full `(15 + 6*N) x (15 + 6*N)` covariance matrix `P`.
pub fn propagate_imu_and_cov(state: &mut ImuState, cov: &mut DMatrix<f64>, sample: &ImuSample) {
    let dt = sample.dt;
    let omega = sample.gyro - state.bg;
    let accel = sample.accel - state.ba;

    let r0 = state.q_gi.to_rotation_matrix().into_inner();
    let g_vec = Vector3::new(0.0, 0.0, GRAVITY_Z);

    // Midpoint strapdown integration on SO(3) x R^3 x R^3
    let dq_half = quat_exp(&(omega * (0.5 * dt)));
    let dq_full = quat_exp(&(omega * dt));
    let q_mid = state.q_gi * dq_half;
    let r_mid = q_mid.to_rotation_matrix().into_inner();

    let a_world_0 = r0 * accel + g_vec;
    let a_world_mid = r_mid * accel + g_vec;

    let v_new = state.v_g + a_world_mid * dt;
    let p_new = state.p_g + state.v_g * dt + 0.5 * a_world_mid * dt * dt;
    let q_new = state.q_gi * dq_full;

    // Build continuous-time 15x15 error-state Jacobian F:
    // State error order: [d_theta(0..3), d_bg(3..6), d_v(6..9), d_ba(9..12), d_p(12..15)]
    let mut f = DMatrix::<f64>::zeros(15, 15);
    let neg_w_skew = -skew(&omega);
    let neg_r_a_skew = -(r0 * skew(&accel));
    let neg_r0 = -r0;
    let neg_i3 = -Matrix3::<f64>::identity();
    let pos_i3 = Matrix3::<f64>::identity();

    f.view_mut((0, 0), (3, 3)).copy_from(&neg_w_skew);
    f.view_mut((0, 3), (3, 3)).copy_from(&neg_i3);
    f.view_mut((6, 0), (3, 3)).copy_from(&neg_r_a_skew);
    f.view_mut((6, 9), (3, 3)).copy_from(&neg_r0);
    f.view_mut((12, 6), (3, 3)).copy_from(&pos_i3);

    // 3rd-order Taylor transition matrix Phi = I + F*dt + 0.5*F^2*dt^2 + (1/6)*F^3*dt^3
    let fdt = &f * dt;
    let fdt2 = &fdt * &fdt;
    let fdt3 = &fdt2 * &fdt;
    let phi = DMatrix::<f64>::identity(15, 15) + &fdt + (&fdt2 * 0.5) + (&fdt3 * (1.0 / 6.0));

    // Continuous-time noise input matrix G (15 x 12) and diagonal Q_c
    // Noise order: [n_g(0..3), n_wg(3..6), n_a(6..9), n_wa(9..12)]
    let mut g_mat = DMatrix::<f64>::zeros(15, 12);
    g_mat.view_mut((0, 0), (3, 3)).copy_from(&neg_i3);
    g_mat.view_mut((3, 3), (3, 3)).copy_from(&pos_i3);
    g_mat.view_mut((6, 6), (3, 3)).copy_from(&neg_r0);
    g_mat.view_mut((9, 9), (3, 3)).copy_from(&pos_i3);

    let mut qc = DMatrix::<f64>::zeros(12, 12);
    let var_g = 0.005 * 0.005;
    let var_wg = 0.0004 * 0.0004;
    let var_a = 0.04 * 0.04;
    let var_wa = 0.0015 * 0.0015;
    for k in 0..3 {
        qc[(k, k)] = var_g;
        qc[(3 + k, 3 + k)] = var_wg;
        qc[(6 + k, 6 + k)] = var_a;
        qc[(9 + k, 9 + k)] = var_wa;
    }

    let g_qc_gt = &g_mat * &qc * g_mat.transpose();
    let q_d = (&phi * &g_qc_gt * phi.transpose() + g_qc_gt) * (0.5 * dt);

    // Propagate IMU covariance block P_II = Phi * P_II * Phi^T + Q_d via Memory64 Relaxed-SIMD GEMM
    let p_ii = cov.view((0, 0), (15, 15)).into_owned();
    let p_ii_prop = mem64_ffi::congruent_apa_t(&phi, &p_ii) + q_d;
    cov.view_mut((0, 0), (15, 15)).copy_from(&p_ii_prop);

    // Propagate IMU-to-Clone cross-covariance blocks P_IC = Phi * P_IC
    let total_dim = cov.nrows();
    if total_dim > 15 {
        let nc = total_dim - 15;
        let p_ic = cov.view((0, 15), (15, nc)).into_owned();
        let p_ic_prop = mem64_ffi::matmul_ab(&phi, &p_ic);
        cov.view_mut((0, 15), (15, nc)).copy_from(&p_ic_prop);
        cov.view_mut((15, 0), (nc, 15)).copy_from(&p_ic_prop.transpose());
    }

    // Symmetrize covariance matrix
    for r in 0..total_dim {
        for c in (r + 1)..total_dim {
            let avg = 0.5 * (cov[(r, c)] + cov[(c, r)]);
            cov[(r, c)] = avg;
            cov[(c, r)] = avg;
        }
    }

    let _ = a_world_0;
    state.q_gi = q_new;
    state.v_g = v_new;
    state.p_g = p_new;
}
