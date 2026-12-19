use nalgebra::{Matrix3, SMatrix, UnitQuaternion, Vector3};

pub type Mat15 = SMatrix<f64, 15, 15>;
pub type Vec15 = SMatrix<f64, 15, 1>;
pub type Mat3x15 = SMatrix<f64, 3, 15>;
pub type Mat15x3 = SMatrix<f64, 15, 3>;

const GRAVITY: f64 = 9.80665;

#[derive(Clone, Copy)]
pub struct ImuSample {
    pub accel: Vector3<f64>,
    pub gyro: Vector3<f64>,
    pub gnss_pos: Option<Vector3<f64>>,
    pub mag_body: Option<Vector3<f64>>,
}

#[inline]
pub fn skew(v: &Vector3<f64>) -> Matrix3<f64> {
    Matrix3::new(
        0.0, -v.z, v.y,
        v.z, 0.0, -v.x,
        -v.y, v.x, 0.0,
    )
}

#[inline]
pub fn so3_exp(omega: &Vector3<f64>) -> UnitQuaternion<f64> {
    let theta = omega.norm();
    if theta < 1e-12 {
        let half = omega * 0.5;
        UnitQuaternion::from_quaternion(nalgebra::Quaternion::new(1.0, half.x, half.y, half.z))
    } else {
        UnitQuaternion::from_scaled_axis(*omega)
    }
}

pub struct Eskf {
    pub p: Vector3<f64>,
    pub v: Vector3<f64>,
    pub q: UnitQuaternion<f64>,
    pub bg: Vector3<f64>,
    pub ba: Vector3<f64>,
    pub cov: Mat15,
    pub q_noise: Mat15,
    pub mag_world: Vector3<f64>,
}

impl Eskf {
    pub fn new(p0: Vector3<f64>, v0: Vector3<f64>, q0: UnitQuaternion<f64>, mag_world: Vector3<f64>) -> Self {
        let mut cov = Mat15::zeros();
        for i in 0..3 {
            cov[(i, i)] = 0.25;
            cov[(3 + i, 3 + i)] = 0.15;
            cov[(6 + i, 6 + i)] = 0.02;
            cov[(9 + i, 9 + i)] = 5e-4;
            cov[(12 + i, 12 + i)] = 5e-3;
        }

        let mut q_noise = Mat15::zeros();
        for i in 0..3 {
            q_noise[(3 + i, 3 + i)] = 2.5e-3;   // accel white noise^2
            q_noise[(6 + i, 6 + i)] = 4.0e-4;   // gyro white noise^2
            q_noise[(9 + i, 9 + i)] = 1.5e-6;   // gyro bias random walk
            q_noise[(12 + i, 12 + i)] = 2.0e-5; // accel bias random walk
        }

        Self {
            p: p0,
            v: v0,
            q: q0,
            bg: Vector3::zeros(),
            ba: Vector3::zeros(),
            cov,
            q_noise,
            mag_world: mag_world.normalize(),
        }
    }

    pub fn predict(&mut self, accel_meas: Vector3<f64>, gyro_meas: Vector3<f64>, dt: f64) {
        let acc = accel_meas - self.ba;
        let gyr = gyro_meas - self.bg;

        let rot_prev = self.q.to_rotation_matrix();
        let dq = so3_exp(&(gyr * dt));
        let q_next = self.q * dq;
        let rot_next = q_next.to_rotation_matrix();

        let g_vec = Vector3::new(0.0, 0.0, GRAVITY);
        let a_world_prev = rot_prev * acc - g_vec;
        let a_world_next = rot_next * acc - g_vec;
        let a_mid = (a_world_prev + a_world_next) * 0.5;

        let p_next = self.p + self.v * dt + a_mid * (0.5 * dt * dt);
        let v_next = self.v + a_mid * dt;

        // Error-state Jacobian F_x (15x15)
        let mut fx = Mat15::identity();
        let i3 = Matrix3::identity();
        fx.fixed_view_mut::<3, 3>(0, 3).copy_from(&(i3 * dt));

        let r_mat = rot_prev.into_inner();
        let acc_skew = skew(&acc);
        fx.fixed_view_mut::<3, 3>(3, 6)
            .copy_from(&(-r_mat * acc_skew * dt));
        fx.fixed_view_mut::<3, 3>(3, 12).copy_from(&(-r_mat * dt));
        fx.fixed_view_mut::<3, 3>(0, 12)
            .copy_from(&(-r_mat * (0.5 * dt * dt)));

        let r_step = dq.to_rotation_matrix().into_inner().transpose();
        fx.fixed_view_mut::<3, 3>(6, 6).copy_from(&r_step);
        fx.fixed_view_mut::<3, 3>(6, 9).copy_from(&(-i3 * dt));

        self.cov = fx * self.cov * fx.transpose() + self.q_noise * dt;
        // Symmetrize covariance
        self.cov = (self.cov + self.cov.transpose()) * 0.5;

        self.p = p_next;
        self.v = v_next;
        self.q = q_next;
    }

    fn inject_and_reset(&mut self, dx: &Vec15) {
        let dp = dx.fixed_rows::<3>(0).into_owned();
        let dv = dx.fixed_rows::<3>(3).into_owned();
        let dtheta = dx.fixed_rows::<3>(6).into_owned();
        let dbg = dx.fixed_rows::<3>(9).into_owned();
        let dba = dx.fixed_rows::<3>(12).into_owned();

        self.p += dp;
        self.v += dv;
        self.q = self.q * so3_exp(&dtheta);
        self.q.renormalize();
        self.bg += dbg;
        self.ba += dba;

        // Tangent-space SO(3) reset: G = diag(I, I, I - 0.5 * [dtheta]_x, I, I)
        let mut g = Mat15::identity();
        let att_reset = Matrix3::identity() - skew(&dtheta) * 0.5;
        g.fixed_view_mut::<3, 3>(6, 6).copy_from(&att_reset);
        self.cov = g * self.cov * g.transpose();
        self.cov = (self.cov + self.cov.transpose()) * 0.5;
    }

    fn update_3d(&mut self, innov: Vector3<f64>, h: Mat3x15, r_meas: Matrix3<f64>) -> f64 {
        let p_ht: Mat15x3 = self.cov * h.transpose();
        let s: Matrix3<f64> = h * p_ht + r_meas;
        let Some(chol) = s.cholesky() else {
            return 0.0;
        };
        let s_inv = chol.inverse();
        let k: Mat15x3 = p_ht * s_inv;
        let dx: Vec15 = k * innov;

        let i_kh = Mat15::identity() - k * h;
        self.cov = i_kh * self.cov * i_kh.transpose() + k * r_meas * k.transpose();

        let nis = innov.dot(&(s_inv * innov));
        self.inject_and_reset(&dx);
        nis
    }

    pub fn update_gnss(&mut self, z_pos: Vector3<f64>, sigma_xy: f64, sigma_z: f64) -> f64 {
        let innov = z_pos - self.p;
        let mut h = Mat3x15::zeros();
        h.fixed_view_mut::<3, 3>(0, 0).copy_from(&Matrix3::identity());
        let r_meas = Matrix3::from_diagonal(&Vector3::new(
            sigma_xy * sigma_xy,
            sigma_xy * sigma_xy,
            sigma_z * sigma_z,
        ));
        self.update_3d(innov, h, r_meas)
    }

    pub fn update_magnetometer(&mut self, mag_body_meas: Vector3<f64>, sigma_mag: f64) -> f64 {
        let m_meas = mag_body_meas.normalize();
        let r_bw = self.q.to_rotation_matrix().into_inner().transpose();
        let m_pred = r_bw * self.mag_world;
        let innov = m_meas - m_pred;

        // d(R^T m_w)/d(dtheta) = [R^T m_w]_x = [m_pred]_x
        let mut h = Mat3x15::zeros();
        h.fixed_view_mut::<3, 3>(0, 6).copy_from(&skew(&m_pred));
        let r_meas = Matrix3::identity() * (sigma_mag * sigma_mag);
        self.update_3d(innov, h, r_meas)
    }
}

pub fn run_eskf_sequence(samples: &[ImuSample], dt: f64, mag_world: Vector3<f64>) -> (Eskf, f64) {
    let mut eskf = Eskf::new(
        Vector3::new(0.0, 0.0, 0.0),
        Vector3::new(3.0, 0.0, 0.4),
        UnitQuaternion::from_euler_angles(0.05, -0.04, 0.0),
        mag_world,
    );

    let mut nis_sum = 0.0;
    for s in samples {
        eskf.predict(s.accel, s.gyro, dt);
        if let Some(m) = s.mag_body {
            nis_sum += eskf.update_magnetometer(m, 0.035);
        }
        if let Some(g) = s.gnss_pos {
            nis_sum += eskf.update_gnss(g, 0.22, 0.35);
        }
    }
    (eskf, nis_sum)
}
