use libm::{cos, exp, log, sin, sqrt};
use num_complex::Complex64;

#[derive(Clone, Copy)]
pub struct HestonParams {
    pub s0: f64,
    pub r: f64,
    pub q: f64,
    pub v0: f64,
    pub kappa: f64,
    pub theta: f64,
    pub xi: f64,
    pub rho: f64,
    pub t: f64,
}

/// Albrecher et al. (2007) "Little Heston Trap" characteristic function for log(S_T / K)
pub fn heston_cf(u: Complex64, p: &HestonParams, k_strike: f64) -> Complex64 {
    let i = Complex64::new(0.0, 1.0);
    let x = log(p.s0 / k_strike) + (p.r - p.q) * p.t;
    let xi2 = p.xi * p.xi;

    let b = p.kappa - i * (p.rho * p.xi) * u;
    let d_sq = b * b + xi2 * (u * u + i * u);
    let d = d_sq.sqrt();

    // Branch choice ensuring Re(d) >= 0 so exp(-d*T) decays smoothly ("Little Heston Trap")
    let g = (b - d) / (b + d);
    let exp_neg_dt = (-d * p.t).exp();
    let one = Complex64::new(1.0, 0.0);

    let c_term = (p.kappa * p.theta / xi2)
        * ((b - d) * p.t - 2.0 * ((one - g * exp_neg_dt) / (one - g)).ln());
    let d_term = ((b - d) / xi2) * ((one - exp_neg_dt) / (one - g * exp_neg_dt));

    (i * u * x + c_term + d_term * p.v0).exp()
}

/// Fang-Oosterlee (2008) COS method for exact European Call & Put prices under Heston
pub fn heston_cos_price(p: &HestonParams, strike: f64, is_call: bool, n_terms: usize) -> f64 {
    let l = 10.0;
    let c1 = (p.r - p.q) * p.t
        + (1.0 - exp(-p.kappa * p.t)) * (p.theta - p.v0) / (2.0 * p.kappa)
        - 0.5 * p.theta * p.t;
    let v_scale = p.theta * p.t + (p.v0 - p.theta) * (1.0 - exp(-p.kappa * p.t)) / p.kappa
        + 0.25 * p.xi * p.xi * p.t;
    let half_width = l * sqrt(v_scale.max(1e-4));

    let x0 = log(p.s0 / strike);
    let a = x0 + c1 - half_width;
    let b = x0 + c1 + half_width;
    let bma = b - a;
    let pi = core::f64::consts::PI;

    // Price Put via COS on [a, 0] (bounded payoff e^y <= 1 avoids large-b amplification)
    // and recover Call via exact Put-Call Parity (Fang & Oosterlee 2008).
    let mut sum = 0.0;
    for k in 0..n_terms {
        let kf = k as f64;
        let u = kf * pi / bma;
        let cf = heston_cf(Complex64::new(u, 0.0), p, strike);
        let shift = (-Complex64::new(0.0, u * a)).exp();
        let re = (cf * shift).re;

        let vk = cos_put_call_coeff_put(k, a, b, pi);
        let weight = if k == 0 { 0.5 } else { 1.0 };
        sum += weight * re * vk;
    }

    let put_price = (strike * exp(-p.r * p.t) * sum).max(0.0);
    if is_call {
        let call_price = put_price + p.s0 * exp(-p.q * p.t) - strike * exp(-p.r * p.t);
        call_price.max(0.0)
    } else {
        put_price
    }
}

fn chi_k(k: usize, a: f64, b: f64, c: f64, d: f64, pi: f64) -> f64 {
    let bma = b - a;
    if k == 0 {
        return exp(d) - exp(c);
    }
    let kp = (k as f64) * pi / bma;
    let num = cos(kp * (d - a)) * exp(d) - cos(kp * (c - a)) * exp(c)
        + kp * sin(kp * (d - a)) * exp(d)
        - kp * sin(kp * (c - a)) * exp(c);
    num / (1.0 + kp * kp)
}

fn psi_k(k: usize, a: f64, b: f64, c: f64, d: f64, pi: f64) -> f64 {
    if k == 0 {
        return d - c;
    }
    let kp = (k as f64) * pi / (b - a);
    (sin(kp * (d - a)) - sin(kp * (c - a))) / kp
}

fn cos_put_call_coeff_put(k: usize, a: f64, b: f64, pi: f64) -> f64 {
    let c = a;
    let d = 0.0_f64.min(b);
    if c >= d {
        return 0.0;
    }
    (2.0 / (b - a)) * (-chi_k(k, a, b, c, d, pi) + psi_k(k, a, b, c, d, pi))
}

pub fn bs_call_price(s0: f64, strike: f64, r: f64, q: f64, sigma: f64, t: f64) -> f64 {
    let st = sigma * sqrt(t);
    let d1 = (log(s0 / strike) + (r - q + 0.5 * sigma * sigma) * t) / st;
    let d2 = d1 - st;
    s0 * exp(-q * t) * norm_cdf_f64(d1) - strike * exp(-r * t) * norm_cdf_f64(d2)
}

fn norm_cdf_f64(x: f64) -> f64 {
    0.5 * (1.0 + libm::erf(x * core::f64::consts::FRAC_1_SQRT_2))
}
