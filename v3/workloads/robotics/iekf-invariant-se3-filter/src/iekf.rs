use crate::lie_se23::{project_so3, se23_exp, skew, so3_exp, Se23};
use nalgebra::{Matrix3, SMatrix, Vector3};

#[link(wasm_import_module = "env")]
extern "C" {
    fn iekf_chi2_gate_tail(ptr: *const f64, n: i32, thresh: f64) -> i32;
}

pub type Mat15 = SMatrix<f64, 15, 15>;
pub type Vec15 = SMatrix<f64, 15, 1>;

pub struct RightInvariantEkf {
    pub x: Se23,
    pub bg: Vector3<f64>,
    pub ba: Vector3<f64>,
    pub p_cov: Mat15,
    pub gravity: Vector3<f64>,
    pub qc: Mat15,
    pub accepted_obs: u64,
    pub rejected_obs: u64,
}

impl RightInvariantEkf {
    pub fn new(init_x: Se23, init_bg: Vector3<f64>, init_ba: Vector3<f64>) -> Self {
        let mut p_cov = Mat15::zeros();
        for i in 0..3 {
            p_cov[(i, i)] = 0.25;          // attitude variance (rad^2)
            p_cov[(i + 3, i + 3)] = 1.0;   // velocity variance
            p_cov[(i + 6, i + 6)] = 2.5;   // position variance
            p_cov[(i + 9, i + 9)] = 0.01;  // gyro bias variance
            p_cov[(i + 12, i + 12)] = 0.04; // accel bias variance
        }

        let mut qc = Mat15::zeros();
        for i in 0..3 {
            qc[(i, i)] = 1.2e-4;           // gyro white noise
            qc[(i + 3, i + 3)] = 2.5e-3;   // accel white noise
            qc[(i + 9, i + 9)] = 2.0e-6;   // gyro bias random walk
            qc[(i + 12, i + 12)] = 5.0e-5; // accel bias random walk
        }

        Self {
            x: init_x,
            bg: init_bg,
            ba: init_ba,
            p_cov,
            gravity: Vector3::new(0.0, 0.0, -9.81),
            qc,
            accepted_obs: 0,
            rejected_obs: 0,
        }
    }

    /// Barrau-Bonnabel Right-Invariant IMU propagation on SE_2(3) x R^6
    pub fn propagate(&mut self, omega_m: &Vector3<f64>, accel_m: &Vector3<f64>, dt: f64) {
        let omega = omega_m - self.bg;
        let accel = accel_m - self.ba;

        let r_old = self.x.r;
        let v_old = self.x.v;
        let p_old = self.x.p;

        // Midpoint / trapezoidal SE_2(3) integration
        let d_rot = so3_exp(&(omega * dt));
        let r_new = project_so3(&(r_old * d_rot));
        let a_world_0 = r_old * accel + self.gravity;
        let a_world_1 = r_new * accel + self.gravity;
        let a_mid = 0.5 * (a_world_0 + a_world_1);

        let v_new = v_old + a_mid * dt;
        let p_new = p_old + v_old * dt + 0.5 * a_mid * (dt * dt);

        self.x = Se23 {
            r: r_new,
            v: v_new,
            p: p_new,
        };

        // Right-invariant continuous-time error matrix A_t (15x15)
        // Upper-left 9x9 block depends ONLY on gravity, completely trajectory-independent!
        let mut a_mat = Mat15::zeros();
        let g_skew = skew(&self.gravity);
        a_mat.fixed_view_mut::<3, 3>(3, 0).copy_from(&g_skew);
        a_mat.fixed_view_mut::<3, 3>(6, 3).copy_from(&Matrix3::identity());

        // Bias coupling in right-invariant frame: Ad_X * [-I, 0]
        let neg_r = -r_old;
        let neg_vx_r = -skew(&v_old) * r_old;
        let neg_px_r = -skew(&p_old) * r_old;
        a_mat.fixed_view_mut::<3, 3>(0, 9).copy_from(&neg_r);
        a_mat.fixed_view_mut::<3, 3>(3, 9).copy_from(&neg_vx_r);
        a_mat.fixed_view_mut::<3, 3>(6, 9).copy_from(&neg_px_r);
        a_mat.fixed_view_mut::<3, 3>(3, 12).copy_from(&neg_r);

        // 2nd-order state transition matrix Phi = I + A*dt + 0.5*(A*dt)^2
        let adt = a_mat * dt;
        let phi = Mat15::identity() + adt + 0.5 * (adt * adt);

        // Noise mapping G_t = Ad_X_aug
        let mut g_mat = Mat15::zeros();
        g_mat.fixed_view_mut::<3, 3>(0, 0).copy_from(&r_old);
        g_mat.fixed_view_mut::<3, 3>(3, 0).copy_from(&(skew(&v_old) * r_old));
        g_mat.fixed_view_mut::<3, 3>(6, 0).copy_from(&(skew(&p_old) * r_old));
        g_mat.fixed_view_mut::<3, 3>(3, 3).copy_from(&r_old);
        g_mat.fixed_view_mut::<3, 3>(9, 9).copy_from(&Matrix3::identity());
        g_mat.fixed_view_mut::<3, 3>(12, 12).copy_from(&Matrix3::identity());

        let qd = phi * g_mat * self.qc * g_mat.transpose() * phi.transpose() * dt;
        self.p_cov = phi * self.p_cov * phi.transpose() + qd;
        // Symmetrize covariance
        self.p_cov = 0.5 * (self.p_cov + self.p_cov.transpose());
    }

    /// Batch right-invariant landmark position update (body-frame measurements y_i = R^T (m_i - p))
    /// Uses Wasm 3.0 WAT tail-call + branch-hinting Mahalanobis chi^2 gate.
    pub fn update_landmarks(
        &mut self,
        landmarks_world: &[Vector3<f64>],
        meas_body: &[Vector3<f64>],
        r_sigma2: f64,
    ) {
        let n = landmarks_world.len().min(meas_body.len()).min(16);
        if n == 0 {
            return;
        }

        let r_meas = Matrix3::identity() * r_sigma2;
        let mut d2_buf = [0.0f64; 16];
        let mut innovs = [Vector3::<f64>::zeros(); 16];
        let mut h_mats = [SMatrix::<f64, 3, 15>::zeros(); 16];

        for i in 0..n {
            let m = &landmarks_world[i];
            let y = &meas_body[i];
            // Right-invariant residual: r = R_hat * y + p_hat - m  (world-frame mismatch)
            // Under right-invariant error X_true = exp(xi) * X_hat -> X_hat * y - m ≈ -xi^ m + ...
            let pred_m = self.x.r * y + self.x.p;
            let res = m - pred_m;
            let mut h = SMatrix::<f64, 3, 15>::zeros();
            h.fixed_view_mut::<3, 3>(0, 0).copy_from(&(-skew(m)));
            h.fixed_view_mut::<3, 3>(0, 6).copy_from(&Matrix3::identity());

            let s_mat = h * self.p_cov * h.transpose() + r_meas;
            if let Some(s_inv) = s_mat.try_inverse() {
                let d2 = (res.transpose() * s_inv * res)[0];
                d2_buf[i] = d2;
            } else {
                d2_buf[i] = 1e9;
            }
            innovs[i] = res;
            h_mats[i] = h;
        }

        // Chi-squared 3-DOF threshold at 99.5% = 12.838
        let mask = unsafe { iekf_chi2_gate_tail(d2_buf.as_ptr(), n as i32, 12.838) };

        for i in 0..n {
            if (mask & (1 << i)) == 0 {
                self.rejected_obs += 1;
                continue;
            }
            self.accepted_obs += 1;
            self.apply_3d_update(&h_mats[i], &innovs[i], &r_meas);
        }
    }

    /// Right-invariant body velocity odometer update (for legged robot kinematics / wheel odom)
    /// Measurement y_v = R^T * v -> R_hat * y_v - v_hat
    pub fn update_body_velocity(&mut self, y_vel_body: &Vector3<f64>, r_sigma2: f64) {
        let r_meas = Matrix3::identity() * r_sigma2;
        let pred_v = self.x.r * y_vel_body;
        let res = self.x.v - pred_v;

        let mut h = SMatrix::<f64, 3, 15>::zeros();
        h.fixed_view_mut::<3, 3>(0, 3).copy_from(&(-Matrix3::identity()));

        let s_mat = h * self.p_cov * h.transpose() + r_meas;
        let mut d2 = 1e9;
        if let Some(s_inv) = s_mat.try_inverse() {
            d2 = (res.transpose() * s_inv * res)[0];
        }
        let mask = unsafe { iekf_chi2_gate_tail(&d2 as *const f64, 1, 12.838) };
        if mask != 0 {
            self.accepted_obs += 1;
            self.apply_3d_update(&h, &res, &r_meas);
        } else {
            self.rejected_obs += 1;
        }
    }

    fn apply_3d_update(
        &mut self,
        h: &SMatrix<f64, 3, 15>,
        innovation: &Vector3<f64>,
        r_meas: &Matrix3<f64>,
    ) {
        let s_mat = h * self.p_cov * h.transpose() + r_meas;
        let s_chol = match s_mat.cholesky() {
            Some(c) => c,
            None => return,
        };
        let p_ht = self.p_cov * h.transpose();
        // K = P * H^T * S^-1
        let k_t = s_chol.solve(&p_ht.transpose());
        let k = k_t.transpose();

        let dx: Vec15 = k * innovation;
        let d_phi = Vector3::new(dx[0], dx[1], dx[2]);
        let d_v = Vector3::new(dx[3], dx[4], dx[5]);
        let d_p = Vector3::new(dx[6], dx[7], dx[8]);
        let d_bg = Vector3::new(dx[9], dx[10], dx[11]);
        let d_ba = Vector3::new(dx[12], dx[13], dx[14]);

        // Right-invariant retraction: X^+ = exp(xi) * X
        let delta_x = se23_exp(&d_phi, &d_v, &d_p);
        self.x = delta_x.mul(&self.x);
        self.x.r = project_so3(&self.x.r);
        self.bg += d_bg;
        self.ba += d_ba;

        // Joseph-form covariance update for numerical PSD stability
        let i_kh = Mat15::identity() - k * h;
        self.p_cov = i_kh * self.p_cov * i_kh.transpose() + k * r_meas * k.transpose();
        self.p_cov = 0.5 * (self.p_cov + self.p_cov.transpose());
    }
}
