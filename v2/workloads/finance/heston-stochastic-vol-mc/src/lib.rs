mod cos_ref;
mod heston_qe;
mod simd_math;

use cos_ref::{bs_call_price, heston_cos_price, HestonParams};
use heston_qe::{simulate_heston_qe, HestonSimBuffers, PayoffKind};

#[inline]
fn fnv64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[inline]
fn quant_sat(x: f64, scale: f64) -> u64 {
    // Clamped conversion exercises nontrapping-fptoint in Wasm 2.0
    let v = (x * scale).clamp(-9.0e18, 9.0e18);
    (v as i64) as u64
}

fn verify_kat(buf: &mut HestonSimBuffers) -> u64 {
    // 1. COS Heston zero-vol-of-vol limit must match Black-Scholes analytical price
    let bs_limit = HestonParams {
        s0: 100.0,
        r: 0.05,
        q: 0.02,
        v0: 0.04,
        kappa: 2.0,
        theta: 0.04,
        xi: 1e-5,
        rho: 0.0,
        t: 1.0,
    };
    let cos_bs = heston_cos_price(&bs_limit, 105.0, true, 128);
    let exact_bs = bs_call_price(100.0, 105.0, 0.05, 0.02, 0.20, 1.0);
    if libm::fabs(cos_bs - exact_bs) > 1e-5 {
        return 0xDEAD_0001;
    }

    // 2. Skewed Feller-violating Heston regime: 4-lane SIMD QE-M Monte-Carlo vs COS reference
    let h_skew = HestonParams {
        s0: 100.0,
        r: 0.04,
        q: 0.01,
        v0: 0.04,
        kappa: 1.5,
        theta: 0.04,
        xi: 0.60,
        rho: -0.70,
        t: 1.0,
    };
    let cos_call = heston_cos_price(&h_skew, 100.0, true, 128);
    let mc_call = simulate_heston_qe(
        &h_skew,
        100.0,
        PayoffKind::EuropeanCall,
        0x48455354_4F4E5145,
        buf,
    );
    // Must agree within 4 MC standard errors (typically < 0.15 on S0=100)
    if libm::fabs(mc_call.price - cos_call) > (4.0 * mc_call.std_err + 0.08) {
        return 0xDEAD_0002;
    }

    // 3. Put-Call Parity & Up-and-out Call <= European Call bound
    let mc_put = simulate_heston_qe(
        &h_skew,
        100.0,
        PayoffKind::EuropeanPut,
        0x48455354_4F4E5145,
        buf,
    );
    let pcp_rhs = h_skew.s0 * libm::exp(-h_skew.q * h_skew.t) - 100.0 * libm::exp(-h_skew.r * h_skew.t);
    if libm::fabs((mc_call.price - mc_put.price) - pcp_rhs) > 0.20 {
        return 0xDEAD_0003;
    }
    let mc_uo = simulate_heston_qe(
        &h_skew,
        100.0,
        PayoffKind::UpAndOutCall { barrier: 130.0 },
        0x48455354_4F4E5145,
        buf,
    );
    if mc_uo.price <= 0.1 || mc_uo.price >= mc_call.price {
        return 0xDEAD_0004;
    }

    0
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut buf = Box::new(HestonSimBuffers::new());
    let kat_err = verify_kat(&mut buf);
    if kat_err != 0 {
        return kat_err;
    }

    let regimes = [
        // Equity index crash skew (strong negative rho, Feller violated)
        HestonParams {
            s0: 100.0,
            r: 0.045,
            q: 0.015,
            v0: 0.045,
            kappa: 1.6,
            theta: 0.042,
            xi: 0.65,
            rho: -0.75,
            t: 1.0,
        },
        // FX G10 smile (low skew, moderate vol-of-vol)
        HestonParams {
            s0: 1.10,
            r: 0.048,
            q: 0.032,
            v0: 0.0081,
            kappa: 2.4,
            theta: 0.0095,
            xi: 0.22,
            rho: -0.15,
            t: 0.5,
        },
        // Crypto / high-vol tail regime (Feller strongly violated)
        HestonParams {
            s0: 100.0,
            r: 0.05,
            q: 0.0,
            v0: 0.25,
            kappa: 2.0,
            theta: 0.22,
            xi: 0.95,
            rho: -0.35,
            t: 0.75,
        },
    ];

    let mut h: u64 = 14695981039346656037;

    for (idx, p) in regimes.iter().enumerate() {
        let strikes = [p.s0 * 0.90, p.s0, p.s0 * 1.10];
        for (si, &k) in strikes.iter().enumerate() {
            let cos_c = heston_cos_price(p, k, true, 128);
            let cos_p = heston_cos_price(p, k, false, 128);
            h = fnv64(h, quant_sat(cos_c, 1e6));
            h = fnv64(h, quant_sat(cos_p, 1e6));

            let seed = 0x9E37_79B9_7F4A_7C15_u64
                .wrapping_mul((idx as u64 + 1) * 31 + si as u64 + 1);
            let payoff = match si {
                0 => PayoffKind::DownAndOutPut {
                    barrier: (p.s0 * 0.75) as f32,
                },
                1 => PayoffKind::ArithmeticAsianCall,
                _ => PayoffKind::UpAndOutCall {
                    barrier: (p.s0 * 1.35) as f32,
                },
            };
            let mc_eu = simulate_heston_qe(p, k, PayoffKind::EuropeanCall, seed, &mut buf);
            let mc_ex = simulate_heston_qe(p, k, payoff, seed ^ 0xA5A5_5A5A, &mut buf);

            h = fnv64(h, quant_sat(mc_eu.price, 1e4));
            h = fnv64(h, quant_sat(mc_eu.mean_terminal_var, 1e6));
            h = fnv64(h, mc_eu.buffer_digest);
            h = fnv64(h, quant_sat(mc_ex.price, 1e4));
            h = fnv64(h, quant_sat(mc_ex.hit_rate, 1e6));
            h = fnv64(h, mc_ex.buffer_digest);
        }
    }

    h
}
