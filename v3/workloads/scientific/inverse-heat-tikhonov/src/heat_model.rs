use libm::{cos, exp, sqrt};
use nalgebra::{DMatrix, DVector};

pub struct SlabParams {
    pub thickness: f64,
    pub alpha: f64,
    pub k_cond: f64,
    pub dt: f64,
    pub n_steps: usize,
    pub sensor_depths: [f64; 2],
}

/// Exact analytical unit-step temperature response at depth x and time t
/// for a finite slab [0, L] with unit heat flux at x=0 and insulated x=L.
fn unit_step_response(x: f64, t: f64, p: &SlabParams) -> f64 {
    if t <= 0.0 {
        return 0.0;
    }
    let l = p.thickness;
    let steady = (p.alpha / (p.k_cond * l)) * t;
    let poly = (3.0 * x * x - 6.0 * l * x + 2.0 * l * l) / (6.0 * l * l);
    let mut series = 0.0;
    let pi = core::f64::consts::PI;
    for m in 1..=48 {
        let mf = m as f64;
        let sign = if (m & 1) == 1 { -1.0 } else { 1.0 };
        let decay = exp(-p.alpha * (mf * pi / l) * (mf * pi / l) * t);
        let term = (sign / (mf * mf)) * decay * cos(mf * pi * (l - x) / l);
        series += term;
    }
    steady + (l / p.k_cond) * (poly - (2.0 / (pi * pi)) * series)
}

/// Builds the Duhamel sensitivity matrix A (M x N) mapping piecewise-constant
/// boundary heat flux steps q[0..N] to interior thermocouple temperatures.
pub fn build_sensitivity_matrix(p: &SlabParams) -> DMatrix<f64> {
    let n = p.n_steps;
    let m = n * p.sensor_depths.len();
    let mut a = DMatrix::<f64>::zeros(m, n);

    for (s_idx, &x) in p.sensor_depths.iter().enumerate() {
        for i in 0..n {
            let t_i = ((i + 1) as f64) * p.dt;
            let row = s_idx * n + i;
            for j in 0..=i {
                let t_a = t_i - (j as f64) * p.dt;
                let t_b = t_i - ((j + 1) as f64) * p.dt;
                // Scale to kW/m^2 units so sensitivity matrix entries are O(1e-2..1e-1)
                let pulse = 1000.0 * (unit_step_response(x, t_a, p) - unit_step_response(x, t_b, p));
                a[(row, j)] = pulse;
            }
        }
    }
    a
}

#[derive(Clone, Copy)]
pub enum FluxProfile {
    GaussianDoublePulse,
    TriangularRamp,
    StepQuench,
}

pub fn synthesize_true_flux(n: usize, dt: f64, profile: FluxProfile) -> DVector<f64> {
    let t_total = (n as f64) * dt;
    let mut q = DVector::<f64>::zeros(n);
    for i in 0..n {
        let tau = ((i as f64) + 0.5) * dt / t_total;
        q[i] = match profile {
            FluxProfile::GaussianDoublePulse => {
                let p1 = 42.0 * exp(-((tau - 0.30) / 0.11) * ((tau - 0.30) / 0.11));
                let p2 = 28.0 * exp(-((tau - 0.68) / 0.09) * ((tau - 0.68) / 0.09));
                3.5 + p1 + p2
            }
            FluxProfile::TriangularRamp => {
                if tau < 0.2 {
                    2.0
                } else if tau < 0.5 {
                    2.0 + 46.0 * (tau - 0.2) / 0.3
                } else if tau < 0.8 {
                    48.0 - 46.0 * (tau - 0.5) / 0.3
                } else {
                    2.0
                }
            }
            FluxProfile::StepQuench => {
                if tau >= 0.18 && tau <= 0.62 {
                    38.0 * (1.0 + 0.18 * cos(10.0 * tau))
                } else {
                    4.5
                }
            }
        };
    }
    q
}

pub fn add_deterministic_noise(y: &DVector<f64>, sigma: f64, seed: u64) -> (DVector<f64>, f64) {
    let mut st = seed;
    let mut next_u = || -> f64 {
        st = st.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = st;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^= z >> 31;
        ((z >> 11) as f64 + 0.5) / 9007199254740992.0
    };

    let mut noisy = y.clone();
    let mut noise_sq = 0.0;
    let mut i = 0;
    while i < y.len() {
        let u1 = next_u().max(1e-12);
        let u2 = next_u();
        let mag = sigma * sqrt(-2.0 * libm::log(u1));
        let z0 = mag * cos(2.0 * core::f64::consts::PI * u2);
        let z1 = mag * libm::sin(2.0 * core::f64::consts::PI * u2);
        noisy[i] += z0;
        noise_sq += z0 * z0;
        if i + 1 < y.len() {
            noisy[i + 1] += z1;
            noise_sq += z1 * z1;
        }
        i += 2;
    }
    (noisy, sqrt(noise_sq))
}
