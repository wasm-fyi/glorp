use core::arch::wasm32::*;
use nalgebra::{Matrix3, SMatrix, SVector, Vector3};

pub const DOF: usize = 7;

pub type Vec7 = SVector<f32, DOF>;
pub type Vec6 = SVector<f32, 6>;
pub type Mat6x7 = SMatrix<f32, 6, DOF>;
pub type Mat7x6 = SMatrix<f32, DOF, 6>;
pub type Mat6 = SMatrix<f32, 6, 6>;
pub type Mat7 = SMatrix<f32, DOF, DOF>;

/// Modified DH-like parameters for a 7-DOF anthropomorphic manipulator (meters, radians).
const LINK_D: [f32; DOF] = [0.333, 0.0, 0.316, 0.0, 0.384, 0.0, 0.107];
const LINK_A: [f32; DOF] = [0.0, 0.0, 0.0825, -0.0825, 0.0, 0.088, 0.0];
const LINK_ALPHA: [f32; DOF] = [
    0.0,
    -core::f32::consts::FRAC_PI_2,
    core::f32::consts::FRAC_PI_2,
    core::f32::consts::FRAC_PI_2,
    -core::f32::consts::FRAC_PI_2,
    core::f32::consts::FRAC_PI_2,
    core::f32::consts::FRAC_PI_2,
];

pub const Q_MIN: [f32; DOF] = [-2.8973, -1.7628, -2.8973, -3.0718, -2.8973, -0.0175, -2.8973];
pub const Q_MAX: [f32; DOF] = [2.8973, 1.7628, 2.8973, -0.0698, 2.8973, 3.7525, 2.8973];

pub struct ArmKinematics {
    pub ee_pos: Vector3<f32>,
    pub ee_rot: Matrix3<f32>,
    pub elbow_pos: Vector3<f32>,
    pub jacobian: Mat6x7,
    pub elbow_jacobian: SMatrix<f32, 3, DOF>,
}

#[inline]
fn mdh_transform(a: f32, alpha: f32, d: f32, theta: f32) -> (Matrix3<f32>, Vector3<f32>) {
    let ct = libm::cosf(theta);
    let st = libm::sinf(theta);
    let ca = libm::cosf(alpha);
    let sa = libm::sinf(alpha);

    let r = Matrix3::new(
        ct, -st, 0.0,
        st * ca, ct * ca, -sa,
        st * sa, ct * sa, ca,
    );
    let p = Vector3::new(a, -sa * d, ca * d);
    (r, p)
}

/// Forward kinematics + 6x7 geometric Jacobian + 3x7 elbow Jacobian.
pub fn compute_kinematics(q: &Vec7) -> ArmKinematics {
    let mut r_acc = Matrix3::<f32>::identity();
    let mut p_acc = Vector3::<f32>::zeros();

    let mut joint_pos = [Vector3::<f32>::zeros(); DOF];
    let mut joint_z = [Vector3::<f32>::zeros(); DOF];

    for i in 0..DOF {
        let (r_i, p_i) = mdh_transform(LINK_A[i], LINK_ALPHA[i], LINK_D[i], q[i]);
        p_acc += r_acc * p_i;
        r_acc *= r_i;
        joint_pos[i] = p_acc;
        joint_z[i] = r_acc.column(2).into_owned();
    }

    let ee_pos = p_acc;
    let ee_rot = r_acc;
    let elbow_pos = joint_pos[3];

    let mut jac = Mat6x7::zeros();
    let mut elbow_jac = SMatrix::<f32, 3, DOF>::zeros();

    for i in 0..DOF {
        let z = joint_z[i];
        let v_lin = z.cross(&(ee_pos - joint_pos[i]));
        jac.fixed_view_mut::<3, 1>(0, i).copy_from(&v_lin);
        jac.fixed_view_mut::<3, 1>(3, i).copy_from(&z);

        if i <= 3 {
            let v_elb = z.cross(&(elbow_pos - joint_pos[i]));
            elbow_jac.fixed_view_mut::<3, 1>(0, i).copy_from(&v_elb);
        }
    }

    ArmKinematics {
        ee_pos,
        ee_rot,
        elbow_pos,
        jacobian: jac,
        elbow_jacobian: elbow_jac,
    }
}

/// Rotation error vector on SO(3) from R_cur to R_des: 0.5 * sum(c_i x c_des_i).
pub fn orientation_error(r_cur: &Matrix3<f32>, r_des: &Matrix3<f32>) -> Vector3<f32> {
    let mut err = Vector3::<f32>::zeros();
    for c in 0..3 {
        let rc = r_cur.column(c);
        let rd = r_des.column(c);
        err += rc.cross(&rd);
    }
    0.5 * err
}

/// SIMD128-accelerated 8-padded dot product for 7-DOF vectors and projector updates.
#[inline]
unsafe fn simd_dot7(a: &[f32; 8], b: &[f32; 8]) -> f32 {
    let va0 = v128_load(a.as_ptr() as *const v128);
    let vb0 = v128_load(b.as_ptr() as *const v128);
    let va1 = v128_load(a.as_ptr().add(4) as *const v128);
    let vb1 = v128_load(b.as_ptr().add(4) as *const v128);
    let sum = f32x4_add(f32x4_mul(va0, vb0), f32x4_mul(va1, vb1));
    f32x4_extract_lane::<0>(sum)
        + f32x4_extract_lane::<1>(sum)
        + f32x4_extract_lane::<2>(sum)
        + f32x4_extract_lane::<3>(sum)
}

/// Compute damped least-squares pseudoinverse J^+ = J^T (J J^T + lambda^2 I)^(-1),
/// null-space projector N = I_7 - J^+ J, and joint velocity command:
///   dq = J^+ * dx_err + N * dq_null
pub fn solve_nullspace_ik_step(
    kin: &ArmKinematics,
    q: &Vec7,
    dx_err: &Vec6,
    obs_center: &Vector3<f32>,
    obs_radius: f32,
) -> (Vec7, f32, f32) {
    let j = &kin.jacobian;
    let jjt: Mat6 = j * j.transpose();

    // Manipulability measure sqrt(det(J * J^T))
    let det_jjt = jjt.determinant();
    let manip = if det_jjt > 0.0 { libm::sqrtf(det_jjt) } else { 0.0 };

    // Adaptive damping near singular configurations
    let lambda = if manip < 0.025 { 0.085 } else { 0.035 };
    let damped = jjt + Mat6::identity() * (lambda * lambda);

    let inv_damped = damped
        .try_inverse()
        .unwrap_or_else(|| (jjt + Mat6::identity() * 0.05).pseudo_inverse(1e-6).unwrap_or(Mat6::identity()));
    let j_pinv: Mat7x6 = j.transpose() * inv_damped;

    // Primary task joint velocity
    let dq_primary: Vec7 = j_pinv * dx_err;

    // Null-space projector N = I_7 - J^+ J
    let n_proj: Mat7 = Mat7::identity() - j_pinv * j;

    // Secondary task 1: joint-center / limit-avoidance gradient
    let mut dq_secondary = Vec7::zeros();
    for i in 0..DOF {
        let mid = 0.5 * (Q_MIN[i] + Q_MAX[i]);
        let half_span = 0.5 * (Q_MAX[i] - Q_MIN[i]);
        let norm_offset = (q[i] - mid) / half_span;
        // Gain pushes joints gently toward mechanical center
        dq_secondary[i] = -1.6 * norm_offset;
    }

    // Secondary task 2: elbow spherical obstacle avoidance projected via J_elbow^T
    let diff_obs = kin.elbow_pos - obs_center;
    let dist = diff_obs.norm();
    let influence_r = obs_radius + 0.16;
    if dist < influence_r && dist > 1e-4 {
        let dir = diff_obs / dist;
        let repulse = 2.8 * (influence_r - dist) / influence_r;
        let f_rep = dir * repulse;
        dq_secondary += kin.elbow_jacobian.transpose() * f_rep;
    }

    // Project secondary task into null space using SIMD128 8-padded dot products
    let mut sec_pad = [0.0f32; 8];
    for i in 0..DOF {
        sec_pad[i] = dq_secondary[i];
    }

    let mut dq_null = Vec7::zeros();
    for r in 0..DOF {
        let mut row_pad = [0.0f32; 8];
        for c in 0..DOF {
            row_pad[c] = n_proj[(r, c)];
        }
        dq_null[r] = unsafe { simd_dot7(&row_pad, &sec_pad) };
    }

    let mut dq = dq_primary + dq_null;
    // Clamp joint velocities to physical actuator limits (2.5 rad/s)
    for i in 0..DOF {
        if dq[i] > 2.5 {
            dq[i] = 2.5;
        } else if dq[i] < -2.5 {
            dq[i] = -2.5;
        }
    }

    // Measure null-space orthogonality residual ||J * dq_null||
    let leakage = (j * dq_null).norm();
    (dq, manip, leakage)
}
