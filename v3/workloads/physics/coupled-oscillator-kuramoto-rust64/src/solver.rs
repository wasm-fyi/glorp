use core::f64::consts::{PI, TAU};
use crate::network::{KuramotoNetwork, N_OSC};

pub struct SolverScratch {
    pub k1: [f64; N_OSC],
    pub k2: [f64; N_OSC],
    pub k3: [f64; N_OSC],
    pub k4: [f64; N_OSC],
    pub tmp: [f64; N_OSC],
}

impl SolverScratch {
    pub const fn new() -> Self {
        Self {
            k1: [0.0; N_OSC],
            k2: [0.0; N_OSC],
            k3: [0.0; N_OSC],
            k4: [0.0; N_OSC],
            tmp: [0.0; N_OSC],
        }
    }
}

#[inline]
pub fn wrap_phase(mut x: f64) -> f64 {
    x = libm::fmod(x + PI, TAU);
    if x < 0.0 {
        x += TAU;
    }
    x - PI
}

fn eval_rhs(net: &KuramotoNetwork, state: &[f64; N_OSC], coupling_k: f64, out: &mut [f64; N_OSC]) {
    let mut i = 0;
    while i < N_OSC {
        let ti = state[i];
        let start = net.row_ptr[i] as usize;
        let end = net.row_ptr[i + 1] as usize;
        let mut sum = 0.0;
        let mut e = start;
        while e < end {
            let j = net.col_idx[e] as usize;
            let diff = state[j] - ti - net.lag[e];
            sum += net.weight[e] * libm::sin(diff);
            e += 1;
        }
        out[i] = net.omega[i] + (coupling_k / net.degree_sum[i]) * sum;
        i += 1;
    }
}

pub fn step_rk4(net: &mut KuramotoNetwork, sc: &mut SolverScratch, coupling_k: f64, dt: f64) {
    eval_rhs(net, &net.theta, coupling_k, &mut sc.k1);

    let mut i = 0;
    while i < N_OSC {
        sc.tmp[i] = net.theta[i] + 0.5 * dt * sc.k1[i];
        i += 1;
    }
    eval_rhs(net, &sc.tmp, coupling_k, &mut sc.k2);

    i = 0;
    while i < N_OSC {
        sc.tmp[i] = net.theta[i] + 0.5 * dt * sc.k2[i];
        i += 1;
    }
    eval_rhs(net, &sc.tmp, coupling_k, &mut sc.k3);

    i = 0;
    while i < N_OSC {
        sc.tmp[i] = net.theta[i] + dt * sc.k3[i];
        i += 1;
    }
    eval_rhs(net, &sc.tmp, coupling_k, &mut sc.k4);

    let dt6 = dt / 6.0;
    i = 0;
    while i < N_OSC {
        let next = net.theta[i] + dt6 * (sc.k1[i] + 2.0 * sc.k2[i] + 2.0 * sc.k3[i] + sc.k4[i]);
        net.theta[i] = wrap_phase(next);
        i += 1;
    }
}

pub fn order_parameter(theta: &[f64; N_OSC]) -> (f64, f64) {
    let mut sum_c = 0.0;
    let mut sum_s = 0.0;
    let mut i = 0;
    while i < N_OSC {
        sum_c += libm::cos(theta[i]);
        sum_s += libm::sin(theta[i]);
        i += 1;
    }
    let inv_n = 1.0 / (N_OSC as f64);
    let rc = sum_c * inv_n;
    let rs = sum_s * inv_n;
    let r = libm::sqrt(rc * rc + rs * rs);
    let psi = libm::atan2(rs, rc);
    (r, psi)
}
