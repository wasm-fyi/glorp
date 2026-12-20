use core::f64::consts::PI;
use nalgebra::{Matrix3, Vector3};

#[derive(Clone, Copy)]
pub struct DeltaGeometry {
    pub r_base: f64,     // Fixed base radius from center to revolute joint (m)
    pub r_platform: f64, // Moving end-effector radius to universal joint (m)
    pub l_bicep: f64,    // Upper arm length (m)
    pub l_forearm: f64,  // Parallelogram forearm rod length (m)
    pub theta_min: f64,  // Motor lower limit (rad)
    pub theta_max: f64,  // Motor upper limit (rad)
}

impl DeltaGeometry {
    pub const fn default_industrial() -> Self {
        Self {
            r_base: 0.20,
            r_platform: 0.06,
            l_bicep: 0.30,
            l_forearm: 0.65,
            theta_min: -0.65,
            theta_max: 1.48,
        }
    }

    #[inline]
    fn arm_angles() -> [f64; 3] {
        [0.0, 2.0 * PI / 3.0, 4.0 * PI / 3.0]
    }

    /// Analytic inverse kinematics for one arm in the arm's vertical frame (after rotating by -phi_i)
    /// Motor angle theta = 0 means horizontal outward along +X, positive theta rotates downward (-Z).
    fn ik_single_arm(&self, x_local: f64, y_local: f64, z_local: f64) -> Option<f64> {
        let r_diff = self.r_base - self.r_platform;
        // Virtual shoulder at (r_diff, 0, 0), elbow at (r_diff + l_bicep*cos(th), 0, -l_bicep*sin(th))
        let dx = x_local - r_diff;
        let d2 = dx * dx + y_local * y_local + z_local * z_local;
        let l1 = self.l_bicep;
        let l2 = self.l_forearm;

        // Solve: A * cos(th) + B * sin(th) = C
        // where d2 + l1^2 - l2^2 = 2*l1*(dx*cos(th) - z_local*sin(th))
        let a = 2.0 * l1 * dx;
        let b = -2.0 * l1 * z_local;
        let c = d2 + l1 * l1 - l2 * l2;

        let r2 = a * a + b * b;
        if r2 < 1e-14 {
            return None;
        }
        let disc = r2 - c * c;
        if disc < 0.0 {
            return None;
        }

        // Standard outward-elbow solution using atan2(b, a) +/- acos(c / sqrt(r2))
        let sqrt_disc = libm::sqrt(disc);
        let base_ang = libm::atan2(b, a);
        let offset = libm::atan2(sqrt_disc, c);

        // Two branches: th1 = base_ang - offset, th2 = base_ang + offset.
        // Pick the outward-elbow branch (larger radial elbow position r_diff + l1*cos(th), or within limits).
        let th1 = wrap_pi(base_ang - offset);
        let th2 = wrap_pi(base_ang + offset);

        let valid1 = th1 >= self.theta_min && th1 <= self.theta_max;
        let valid2 = th2 >= self.theta_min && th2 <= self.theta_max;

        match (valid1, valid2) {
            (true, true) => {
                if libm::cos(th1) >= libm::cos(th2) {
                    Some(th1)
                } else {
                    Some(th2)
                }
            }
            (true, false) => Some(th1),
            (false, true) => Some(th2),
            (false, false) => None,
        }
    }

    /// Analytic 3-arm Inverse Kinematics: world end-effector pos -> [theta0, theta1, theta2] (rad)
    pub fn inverse_kinematics(&self, pos: Vector3<f64>) -> Option<[f64; 3]> {
        if pos.z >= -0.05 {
            return None;
        }
        let phis = Self::arm_angles();
        let mut out = [0.0f64; 3];
        for i in 0..3 {
            let c = libm::cos(phis[i]);
            let s = libm::sin(phis[i]);
            // Rotate world point by -phi_i into arm i local plane
            let x_l = c * pos.x + s * pos.y;
            let y_l = -s * pos.x + c * pos.y;
            out[i] = self.ik_single_arm(x_l, y_l, pos.z)?;
        }
        Some(out)
    }

    /// Virtual sphere centers for the 3 elbows shifted inward by r_platform
    fn sphere_centers(&self, angles: [f64; 3]) -> [Vector3<f64>; 3] {
        let phis = Self::arm_angles();
        let r_diff = self.r_base - self.r_platform;
        let mut centers = [Vector3::zeros(); 3];
        for i in 0..3 {
            let r_i = r_diff + self.l_bicep * libm::cos(angles[i]);
            let z_i = -self.l_bicep * libm::sin(angles[i]);
            centers[i] = Vector3::new(r_i * libm::cos(phis[i]), r_i * libm::sin(phis[i]), z_i);
        }
        centers
    }

    /// Analytic Forward Kinematics via 3-sphere intersection (trilateration)
    pub fn forward_kinematics(&self, angles: [f64; 3]) -> Option<Vector3<f64>> {
        let p = self.sphere_centers(angles);
        let e_x_raw = p[1] - p[0];
        let d = e_x_raw.norm();
        if d < 1e-10 {
            return None;
        }
        let e_x = e_x_raw / d;
        let p2_p0 = p[2] - p[0];
        let i_val = e_x.dot(&p2_p0);
        let e_y_raw = p2_p0 - e_x * i_val;
        let j_norm = e_y_raw.norm();
        if j_norm < 1e-10 {
            return None;
        }
        let e_y = e_y_raw / j_norm;
        let e_z = e_x.cross(&e_y);

        let j_val = e_y.dot(&p2_p0);
        let r2 = self.l_forearm * self.l_forearm;

        // Solve trilateration in local orthonormal frame (e_x, e_y, e_z)
        let x = d * 0.5;
        let y = (i_val * i_val + j_val * j_val - 2.0 * i_val * x) / (2.0 * j_val);
        let z2 = r2 - x * x - y * y;
        if z2 < 0.0 {
            return None;
        }
        let z_mag = libm::sqrt(z2);

        let cand_a = p[0] + e_x * x + e_y * y + e_z * z_mag;
        let cand_b = p[0] + e_x * x + e_y * y - e_z * z_mag;
        // Select the lower (-Z) branch below the base plate
        Some(if cand_a.z <= cand_b.z { cand_a } else { cand_b })
    }

    /// Parallel manipulator Jacobian matrices: J_x * x_dot = J_q * q_dot
    /// Returns (|det(J_x)|, |det(J_q)|, Jacobian condition estimate)
    pub fn jacobian_metrics(&self, pos: Vector3<f64>, angles: [f64; 3]) -> (f64, f64, f64) {
        let phis = Self::arm_angles();
        let centers = self.sphere_centers(angles);

        let mut jx = Matrix3::<f64>::zeros();
        let mut jq_diag = [0.0f64; 3];

        for i in 0..3 {
            let s_vec = pos - centers[i];
            jx[(i, 0)] = s_vec.x;
            jx[(i, 1)] = s_vec.y;
            jx[(i, 2)] = s_vec.z;

            // Tangent velocity direction of virtual elbow wrt theta_i
            let db_dth = Vector3::new(
                -self.l_bicep * libm::sin(angles[i]) * libm::cos(phis[i]),
                -self.l_bicep * libm::sin(angles[i]) * libm::sin(phis[i]),
                -self.l_bicep * libm::cos(angles[i]),
            );
            jq_diag[i] = s_vec.dot(&db_dth);
        }

        let det_jx = libm::fabs(jx.determinant());
        let det_jq = libm::fabs(jq_diag[0] * jq_diag[1] * jq_diag[2]);
        let jx_fro = jx.norm();
        let cond_proxy = if det_jx > 1e-12 {
            (jx_fro * jx_fro * jx_fro) / det_jx
        } else {
            1.0e9
        };
        (det_jx, det_jq, cond_proxy)
    }
}

#[inline]
fn wrap_pi(mut a: f64) -> f64 {
    while a > PI {
        a -= 2.0 * PI;
    }
    while a < -PI {
        a += 2.0 * PI;
    }
    a
}
