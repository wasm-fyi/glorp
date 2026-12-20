use libm::{exp, fabs, log, sqrt};

const INV_SQRT_2PI: f64 = 0.39894228040143267794;
const INV_SQRT_2: f64 = 0.70710678118654752440;

#[inline]
pub fn norm_pdf(x: f64) -> f64 {
    INV_SQRT_2PI * exp(-0.5 * x * x)
}

/// Rational minimax/Abramowitz-Stegun 7.1.26 approximation for N(x)
#[inline]
pub fn norm_cdf(x: f64) -> f64 {
    const P: f64 = 0.3275911;
    const A1: f64 = 0.254829592;
    const A2: f64 = -0.284496736;
    const A3: f64 = 1.421413741;
    const A4: f64 = -1.453152027;
    const A5: f64 = 1.061405429;

    let z = fabs(x) * INV_SQRT_2;
    let t = 1.0 / (1.0 + P * z);
    let poly = ((((A5 * t + A4) * t + A3) * t + A2) * t + A1) * t;
    let erf_abs = 1.0 - poly * exp(-z * z);
    if x >= 0.0 {
        0.5 * (1.0 + erf_abs)
    } else {
        0.5 * (1.0 - erf_abs)
    }
}

#[derive(Clone, Copy)]
pub struct BsmInput {
    pub spot: f64,
    pub strike: f64,
    pub rate: f64,
    pub div_yield: f64,
    pub vol: f64,
    pub maturity: f64,
    pub is_call: bool,
}

#[derive(Clone, Copy)]
pub struct BsmGreeks {
    pub price: f64,
    pub delta: f64,
    pub gamma: f64,
    pub vega: f64,
    pub theta: f64,
    pub rho: f64,
}

pub fn price_and_greeks(inp: BsmInput) -> BsmGreeks {
    let sqrt_t = sqrt(inp.maturity);
    let vol_sqrt_t = inp.vol * sqrt_t;
    let df_r = exp(-inp.rate * inp.maturity);
    let df_q = exp(-inp.div_yield * inp.maturity);

    let d1 = (log(inp.spot / inp.strike)
        + (inp.rate - inp.div_yield + 0.5 * inp.vol * inp.vol) * inp.maturity)
        / vol_sqrt_t;
    let d2 = d1 - vol_sqrt_t;

    let pdf_d1 = norm_pdf(d1);
    let nd1 = norm_cdf(d1);
    let nd2 = norm_cdf(d2);

    let gamma = (df_q * pdf_d1) / (inp.spot * vol_sqrt_t);
    let vega = inp.spot * df_q * pdf_d1 * sqrt_t;

    let common_theta = -(inp.spot * df_q * pdf_d1 * inp.vol) / (2.0 * sqrt_t);

    if inp.is_call {
        let price = inp.spot * df_q * nd1 - inp.strike * df_r * nd2;
        let delta = df_q * nd1;
        let theta = common_theta
            - inp.rate * inp.strike * df_r * nd2
            + inp.div_yield * inp.spot * df_q * nd1;
        let rho = inp.strike * inp.maturity * df_r * nd2;
        BsmGreeks {
            price,
            delta,
            gamma,
            vega,
            theta,
            rho,
        }
    } else {
        let n_minus_d1 = 1.0 - nd1;
        let n_minus_d2 = 1.0 - nd2;
        let price = inp.strike * df_r * n_minus_d2 - inp.spot * df_q * n_minus_d1;
        let delta = -df_q * n_minus_d1;
        let theta = common_theta
            + inp.rate * inp.strike * df_r * n_minus_d2
            - inp.div_yield * inp.spot * df_q * n_minus_d1;
        let rho = -inp.strike * inp.maturity * df_r * n_minus_d2;
        BsmGreeks {
            price,
            delta,
            gamma,
            vega,
            theta,
            rho,
        }
    }
}
