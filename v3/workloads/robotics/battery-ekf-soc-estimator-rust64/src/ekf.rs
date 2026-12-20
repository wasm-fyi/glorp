use nalgebra::{Matrix3, RowVector3, Vector3};

use crate::battery_model::{cell_rc_params, clamp_soc, ocv_and_slope};

/// 3-state 2-RC Thevenin Extended Kalman Filter:
/// x = [SoC, V_rc1, V_rc2]^T
pub struct BatteryEkf {
    pub x: Vector3<f64>,
    pub p: Matrix3<f64>,
    pub q_proc: Matrix3<f64>,
    pub r_meas: f64,
}

impl BatteryEkf {
    pub fn new(init_soc: f64, init_soc_std: f64) -> Self {
        let p = Matrix3::from_diagonal(&Vector3::new(
            init_soc_std * init_soc_std,
            1e-4,
            1e-4,
        ));
        let q_proc = Matrix3::from_diagonal(&Vector3::new(1e-8, 2e-6, 1e-6));
        Self {
            x: Vector3::new(clamp_soc(init_soc), 0.0, 0.0),
            p,
            q_proc,
            r_meas: 1.5e-4, // (12.2 mV)^2 terminal voltage measurement variance
        }
    }

    pub fn step(&mut self, current_a: f64, temp_c: f64, dt: f64, v_meas: f64) -> (f64, f64) {
        let params = cell_rc_params(self.x[0], temp_c);
        let tau1 = params.r1 * params.c1;
        let tau2 = params.r2 * params.c2;
        let a1 = libm::exp(-dt / tau1);
        let a2 = libm::exp(-dt / tau2);

        let eta = if current_a >= 0.0 {
            1.0
        } else {
            params.eta_coulombic
        };

        // 1. State prediction x_{k|k-1}
        let soc_pred = clamp_soc(self.x[0] - (eta * current_a * dt) / params.q_nom_coulombs);
        let v1_pred = a1 * self.x[1] + params.r1 * (1.0 - a1) * current_a;
        let v2_pred = a2 * self.x[2] + params.r2 * (1.0 - a2) * current_a;
        let x_pred = Vector3::new(soc_pred, v1_pred, v2_pred);

        // State transition Jacobian F_k
        let f_mat = Matrix3::from_diagonal(&Vector3::new(1.0, a1, a2));
        let p_pred = f_mat * self.p * f_mat.transpose() + self.q_proc;

        // 2. Observation prediction & Jacobian H_k = [dOCV/dSoC, -1, -1]
        let (ocv_pred, docv_dsoc) = ocv_and_slope(x_pred[0]);
        let v_pred = ocv_pred - current_a * params.r0 - x_pred[1] - x_pred[2];
        let innov = v_meas - v_pred;

        let h_row = RowVector3::new(docv_dsoc, -1.0, -1.0);
        let s_innov = (h_row * p_pred * h_row.transpose())[(0, 0)] + self.r_meas;
        let k_gain = (p_pred * h_row.transpose()) / s_innov;

        // 3. Measurement update + Joseph covariance form
        let mut x_upd = x_pred + k_gain * innov;
        x_upd[0] = clamp_soc(x_upd[0]);
        self.x = x_upd;

        let i_kh = Matrix3::identity() - k_gain * h_row;
        self.p = i_kh * p_pred * i_kh.transpose() + (k_gain * k_gain.transpose()) * self.r_meas;

        (v_pred, innov)
    }
}

/// Truth plant simulator advancing exact 2-RC state for closed-loop EKF verification.
pub struct TruthPlant {
    pub soc: f64,
    pub v1: f64,
    pub v2: f64,
}

impl TruthPlant {
    pub fn new(soc: f64) -> Self {
        Self { soc, v1: 0.0, v2: 0.0 }
    }

    pub fn step(&mut self, current_a: f64, temp_c: f64, dt: f64) -> f64 {
        let params = cell_rc_params(self.soc, temp_c);
        let a1 = libm::exp(-dt / (params.r1 * params.c1));
        let a2 = libm::exp(-dt / (params.r2 * params.c2));
        let eta = if current_a >= 0.0 {
            1.0
        } else {
            params.eta_coulombic
        };

        self.soc = clamp_soc(self.soc - (eta * current_a * dt) / params.q_nom_coulombs);
        self.v1 = a1 * self.v1 + params.r1 * (1.0 - a1) * current_a;
        self.v2 = a2 * self.v2 + params.r2 * (1.0 - a2) * current_a;

        let (ocv, _) = ocv_and_slope(self.soc);
        ocv - current_a * params.r0 - self.v1 - self.v2
    }
}
