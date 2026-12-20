use nalgebra::{SMatrix, SVector};

pub type Vec4 = SVector<f64, 4>;
pub type Mat4 = SMatrix<f64, 4, 4>;
pub type Vec3 = SVector<f64, 3>;
pub type Mat3 = SMatrix<f64, 3, 3>;
pub type Mat3x4 = SMatrix<f64, 3, 4>;
pub type Mat4x3 = SMatrix<f64, 4, 3>;

#[derive(Clone, Copy)]
pub enum DriveKind {
    Differential { track_width: f64, meters_per_tick: f64 },
    Ackermann { wheelbase: f64, track_width: f64, meters_per_tick: f64 },
}

/// 4-state planar Extended Kalman Filter:
/// state x = [px, py, theta, traction_scale]
pub struct SlipKalman {
    pub x: Vec4,
    pub p: Mat4,
    pub drive: DriveKind,
    pub slip_events: u32,
}

pub fn wrap_angle(mut a: f64) -> f64 {
    const PI: f64 = core::f64::consts::PI;
    const TWO_PI: f64 = 2.0 * PI;
    while a > PI {
        a -= TWO_PI;
    }
    while a < -PI {
        a += TWO_PI;
    }
    a
}

impl SlipKalman {
    pub fn new(x0: Vec4, drive: DriveKind) -> Self {
        let p = Mat4::from_diagonal(&Vec4::new(0.02, 0.02, 0.005, 0.02));
        Self {
            x: x0,
            p,
            drive,
            slip_events: 0,
        }
    }

    /// Decode wheel-tick deltas and fuse with yaw-rate gyro via slip detection.
    pub fn predict_step(
        &mut self,
        tick_left: i32,
        tick_right: i32,
        steer_angle: f64,
        gyro_yaw_rate: f64,
        dt: f64,
    ) -> bool {
        let (ds_enc, dtheta_enc) = match self.drive {
            DriveKind::Differential { track_width, meters_per_tick } => {
                let dl = (tick_left as f64) * meters_per_tick;
                let dr = (tick_right as f64) * meters_per_tick;
                (0.5 * (dl + dr), (dr - dl) / track_width)
            }
            DriveKind::Ackermann { wheelbase, track_width, meters_per_tick } => {
                let dl = (tick_left as f64) * meters_per_tick;
                let dr = (tick_right as f64) * meters_per_tick;
                let ds = 0.5 * (dl + dr);
                let dth_steer = ds * libm::tan(steer_angle) / wheelbase;
                let dth_diff = (dr - dl) / track_width;
                (ds, 0.8 * dth_steer + 0.2 * dth_diff)
            }
        };

        let dtheta_gyro = gyro_yaw_rate * dt;
        let yaw_innov = wrap_angle(dtheta_enc - dtheta_gyro);
        let slip_detected = libm::fabs(yaw_innov) > (0.015 * dt + 0.0012);
        if slip_detected {
            self.slip_events += 1;
        }

        // Fuse yaw increment: trust gyro heavily during wheel slip, otherwise blend gyro + encoder
        let w_enc = if slip_detected { 0.03 } else { 0.28 };
        let dtheta = dtheta_gyro + w_enc * yaw_innov;

        let traction = self.x[3].clamp(0.35, 1.15);
        let ds_corr = ds_enc * traction;
        let th_mid = self.x[2] + 0.5 * dtheta;
        let c = libm::cos(th_mid);
        let s = libm::sin(th_mid);

        self.x[0] += ds_corr * c;
        self.x[1] += ds_corr * s;
        self.x[2] = wrap_angle(self.x[2] + dtheta);

        // Linearized 4x4 state transition Jacobian F = d(f)/d(x)
        let mut f = Mat4::identity();
        f[(0, 2)] = -ds_corr * s;
        f[(0, 3)] = ds_enc * c;
        f[(1, 2)] = ds_corr * c;
        f[(1, 3)] = ds_enc * s;

        let q_pos = if slip_detected { 2.5e-3 } else { 1.5e-4 };
        let q_th = if slip_detected { 3.0e-5 } else { 1.5e-5 };
        let q_slip = if slip_detected { 1.2e-2 } else { 4.0e-5 };
        let q = Mat4::from_diagonal(&Vec4::new(q_pos, q_pos, q_th, q_slip));

        self.p = f * self.p * f.transpose() + q;
        slip_detected
    }

    /// 1D gyro-yaw vs encoder-yaw cross-rate update when not slipping, plus
    /// traction-ratio update from a wheel/body velocity residual when available.
    pub fn update_pose_fix(&mut self, z_pose: Vec3, r_diag: Vec3) -> bool {
        let mut h = Mat3x4::zeros();
        h[(0, 0)] = 1.0;
        h[(1, 1)] = 1.0;
        h[(2, 2)] = 1.0;

        let y = Vec3::new(
            z_pose[0] - self.x[0],
            z_pose[1] - self.x[1],
            wrap_angle(z_pose[2] - self.x[2]),
        );

        let r = Mat3::from_diagonal(&r_diag);
        let s = h * self.p * h.transpose() + r;
        let Some(s_inv) = s.try_inverse() else {
            return false;
        };
        let k: Mat4x3 = self.p * h.transpose() * s_inv;

        self.x += k * y;
        self.x[2] = wrap_angle(self.x[2]);
        self.x[3] = self.x[3].clamp(0.35, 1.15);

        let i_kh = Mat4::identity() - k * h;
        self.p = i_kh * self.p * i_kh.transpose() + k * r * k.transpose();
        true
    }

    /// Traction factor update from instantaneous longitudinal speed fix (e.g., IMU/optical flow).
    pub fn update_speed_scale(&mut self, ds_true_est: f64, ds_enc: f64, r_var: f64) {
        if libm::fabs(ds_enc) < 1e-4 {
            return;
        }
        let innov = ds_true_est - self.x[3] * ds_enc;
        let mut h = SMatrix::<f64, 1, 4>::zeros();
        h[(0, 3)] = ds_enc;

        let s = (h * self.p * h.transpose())[(0, 0)] + r_var;
        if s <= 1e-12 {
            return;
        }
        let k = (self.p * h.transpose()) / s;
        self.x += k * innov;
        self.x[2] = wrap_angle(self.x[2]);
        self.x[3] = self.x[3].clamp(0.35, 1.15);

        let i_kh = Mat4::identity() - k * h;
        self.p = i_kh * self.p * i_kh.transpose() + k * r_var * k.transpose();
    }
}
