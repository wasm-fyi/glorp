use libm::{erfc, exp, log, sqrt};

use crate::curves::Currency;
use crate::market_mc::{MarketEnv, PathCube, NUM_PATHS};

#[derive(Clone, Copy)]
pub enum TradeKind {
    /// Fixed-vs-floating Interest Rate Swap in a single currency (converted to USD MTM).
    IrSwap {
        ccy: Currency,
        notional: f64,   // in trade currency
        fixed_rate: f64, // annualized coupon
        maturity: f64,   // years
        pay_fixed: bool, // true = payer swap (receive float, pay fixed)
        freq: f64,       // payment period in years (0.5 = semi-annual)
    },
    /// Cross-Currency Swap (receive foreign fixed+notional, pay USD fixed+notional).
    XccySwap {
        foreign_ccy: Currency, // EUR or JPY
        usd_notional: f64,
        foreign_notional: f64,
        usd_rate: f64,
        foreign_rate: f64,
        maturity: f64,
        receive_foreign: bool,
    },
    /// FX Forward contract on EURUSD or USDJPY.
    FxForward {
        pair_idx: usize, // 0 = EURUSD (base=EUR), 1 = USDJPY (base=USD)
        notional_base: f64,
        strike: f64,
        maturity: f64,
        is_long: bool,
    },
    /// European FX Call/Put option priced analytically via Garman-Kohlhagen along each path.
    FxOption {
        pair_idx: usize,
        notional_base: f64,
        strike: f64,
        maturity: f64,
        is_call: bool,
        is_long: bool,
    },
    /// European Swaption priced via Black-76 on the simulated par forward swap rate.
    Swaption {
        ccy: Currency,
        notional: f64,
        strike: f64,
        expiry: f64,
        swap_tenor: f64,
        vol: f64,
        is_payer: bool,
        is_long: bool,
    },
}

#[derive(Clone, Copy)]
pub struct Trade {
    pub netting_set: usize,
    pub kind: TradeKind,
}

#[inline]
fn norm_cdf(x: f64) -> f64 {
    0.5 * erfc(-x * core::f64::consts::FRAC_1_SQRT_2)
}

/// Builds a realistic 36-trade multi-asset institutional derivatives book spanning
/// 3 counterparty netting sets (Dealer CSA, Daily-VM Prime CSA, Corporate Uncollateralized).
pub fn build_portfolio() -> Vec<Trade> {
    vec![
        // --- Netting Set 0: Bilateral VM CSA (14 trades: IR swaps, XCCY, FX options, swaptions) ---
        Trade { netting_set: 0, kind: TradeKind::IrSwap { ccy: Currency::USD, notional: 50e6, fixed_rate: 0.0425, maturity: 10.0, pay_fixed: true, freq: 0.5 } },
        Trade { netting_set: 0, kind: TradeKind::IrSwap { ccy: Currency::USD, notional: 35e6, fixed_rate: 0.0440, maturity: 5.0, pay_fixed: false, freq: 0.5 } },
        Trade { netting_set: 0, kind: TradeKind::IrSwap { ccy: Currency::EUR, notional: 40e6, fixed_rate: 0.0285, maturity: 7.0, pay_fixed: true, freq: 0.5 } },
        Trade { netting_set: 0, kind: TradeKind::IrSwap { ccy: Currency::JPY, notional: 4.5e9, fixed_rate: 0.0115, maturity: 8.0, pay_fixed: false, freq: 0.5 } },
        Trade { netting_set: 0, kind: TradeKind::XccySwap { foreign_ccy: Currency::EUR, usd_notional: 32.55e6, foreign_notional: 30e6, usd_rate: 0.0435, foreign_rate: 0.0290, maturity: 7.0, receive_foreign: true } },
        Trade { netting_set: 0, kind: TradeKind::XccySwap { foreign_ccy: Currency::JPY, usd_notional: 26.23e6, foreign_notional: 4.0e9, usd_rate: 0.0420, foreign_rate: 0.0105, maturity: 5.0, receive_foreign: false } },
        Trade { netting_set: 0, kind: TradeKind::FxForward { pair_idx: 0, notional_base: 25e6, strike: 1.092, maturity: 3.0, is_long: true } },
        Trade { netting_set: 0, kind: TradeKind::FxForward { pair_idx: 1, notional_base: 20e6, strike: 147.0, maturity: 2.5, is_long: false } },
        Trade { netting_set: 0, kind: TradeKind::FxOption { pair_idx: 0, notional_base: 30e6, strike: 1.110, maturity: 4.0, is_call: true, is_long: true } },
        Trade { netting_set: 0, kind: TradeKind::FxOption { pair_idx: 1, notional_base: 22e6, strike: 145.0, maturity: 3.5, is_call: false, is_long: true } },
        Trade { netting_set: 0, kind: TradeKind::Swaption { ccy: Currency::USD, notional: 45e6, strike: 0.0430, expiry: 3.0, swap_tenor: 5.0, vol: 0.24, is_payer: true, is_long: true } },
        Trade { netting_set: 0, kind: TradeKind::Swaption { ccy: Currency::EUR, notional: 30e6, strike: 0.0300, expiry: 2.0, swap_tenor: 5.0, vol: 0.27, is_payer: false, is_long: false } },
        Trade { netting_set: 0, kind: TradeKind::IrSwap { ccy: Currency::USD, notional: 28e6, fixed_rate: 0.0410, maturity: 9.0, pay_fixed: true, freq: 0.5 } },
        Trade { netting_set: 0, kind: TradeKind::FxOption { pair_idx: 0, notional_base: 18e6, strike: 1.060, maturity: 5.0, is_call: false, is_long: false } },

        // --- Netting Set 1: Zero-Threshold Daily VM + IA CSA (12 trades) ---
        Trade { netting_set: 1, kind: TradeKind::IrSwap { ccy: Currency::USD, notional: 60e6, fixed_rate: 0.0418, maturity: 10.0, pay_fixed: false, freq: 0.5 } },
        Trade { netting_set: 1, kind: TradeKind::IrSwap { ccy: Currency::EUR, notional: 45e6, fixed_rate: 0.0295, maturity: 10.0, pay_fixed: true, freq: 0.5 } },
        Trade { netting_set: 1, kind: TradeKind::IrSwap { ccy: Currency::JPY, notional: 6.0e9, fixed_rate: 0.0125, maturity: 7.0, pay_fixed: true, freq: 0.5 } },
        Trade { netting_set: 1, kind: TradeKind::XccySwap { foreign_ccy: Currency::EUR, usd_notional: 43.4e6, foreign_notional: 40e6, usd_rate: 0.0428, foreign_rate: 0.0282, maturity: 10.0, receive_foreign: false } },
        Trade { netting_set: 1, kind: TradeKind::FxForward { pair_idx: 0, notional_base: 35e6, strike: 1.080, maturity: 4.5, is_long: false } },
        Trade { netting_set: 1, kind: TradeKind::FxForward { pair_idx: 1, notional_base: 30e6, strike: 150.5, maturity: 4.0, is_long: true } },
        Trade { netting_set: 1, kind: TradeKind::FxOption { pair_idx: 0, notional_base: 25e6, strike: 1.125, maturity: 6.0, is_call: true, is_long: true } },
        Trade { netting_set: 1, kind: TradeKind::FxOption { pair_idx: 1, notional_base: 28e6, strike: 155.0, maturity: 5.0, is_call: true, is_long: false } },
        Trade { netting_set: 1, kind: TradeKind::Swaption { ccy: Currency::USD, notional: 55e6, strike: 0.0415, expiry: 4.0, swap_tenor: 5.0, vol: 0.22, is_payer: true, is_long: true } },
        Trade { netting_set: 1, kind: TradeKind::Swaption { ccy: Currency::EUR, notional: 35e6, strike: 0.0285, expiry: 3.0, swap_tenor: 7.0, vol: 0.25, is_payer: true, is_long: true } },
        Trade { netting_set: 1, kind: TradeKind::IrSwap { ccy: Currency::USD, notional: 40e6, fixed_rate: 0.0460, maturity: 3.5, pay_fixed: true, freq: 0.5 } },
        Trade { netting_set: 1, kind: TradeKind::IrSwap { ccy: Currency::EUR, notional: 22e6, fixed_rate: 0.0310, maturity: 4.5, pay_fixed: false, freq: 0.5 } },

        // --- Netting Set 2: Uncollateralized Corporate Hedge Book (10 trades) ---
        Trade { netting_set: 2, kind: TradeKind::IrSwap { ccy: Currency::USD, notional: 42e6, fixed_rate: 0.0430, maturity: 8.0, pay_fixed: false, freq: 0.5 } },
        Trade { netting_set: 2, kind: TradeKind::IrSwap { ccy: Currency::EUR, notional: 28e6, fixed_rate: 0.0275, maturity: 6.0, pay_fixed: false, freq: 0.5 } },
        Trade { netting_set: 2, kind: TradeKind::XccySwap { foreign_ccy: Currency::EUR, usd_notional: 27.125e6, foreign_notional: 25e6, usd_rate: 0.0422, foreign_rate: 0.0280, maturity: 8.0, receive_foreign: true } },
        Trade { netting_set: 2, kind: TradeKind::XccySwap { foreign_ccy: Currency::JPY, usd_notional: 19.67e6, foreign_notional: 3.0e9, usd_rate: 0.0418, foreign_rate: 0.0095, maturity: 6.0, receive_foreign: true } },
        Trade { netting_set: 2, kind: TradeKind::FxForward { pair_idx: 0, notional_base: 20e6, strike: 1.100, maturity: 5.0, is_long: true } },
        Trade { netting_set: 2, kind: TradeKind::FxForward { pair_idx: 1, notional_base: 18e6, strike: 142.0, maturity: 5.5, is_long: false } },
        Trade { netting_set: 2, kind: TradeKind::FxOption { pair_idx: 0, notional_base: 20e6, strike: 1.075, maturity: 3.0, is_call: false, is_long: true } },
        Trade { netting_set: 2, kind: TradeKind::Swaption { ccy: Currency::USD, notional: 35e6, strike: 0.0445, expiry: 2.5, swap_tenor: 5.0, vol: 0.25, is_payer: false, is_long: true } },
        Trade { netting_set: 2, kind: TradeKind::IrSwap { ccy: Currency::JPY, notional: 3.5e9, fixed_rate: 0.0110, maturity: 9.0, pay_fixed: true, freq: 0.5 } },
        Trade { netting_set: 2, kind: TradeKind::IrSwap { ccy: Currency::USD, notional: 25e6, fixed_rate: 0.0405, maturity: 6.5, pay_fixed: true, freq: 0.5 } },
    ]
}

#[inline]
fn ccy_to_usd(ccy: Currency, amount: f64, eurusd: f64, usdjpy: f64) -> f64 {
    match ccy {
        Currency::USD => amount,
        Currency::EUR => amount * eurusd,
        Currency::JPY => amount / usdjpy,
    }
}

#[inline]
fn rate_at(cube: &PathCube, ccy: Currency, idx: usize) -> f64 {
    match ccy {
        Currency::USD => cube.r_usd[idx],
        Currency::EUR => cube.r_eur[idx],
        Currency::JPY => cube.r_jpy[idx],
    }
}

/// Computes exact analytical Mark-to-Market (in USD) of a single trade across all
/// `NUM_PATHS` paths at simulation date `d` (time `t`), accumulating into `ns_mtm[0..NUM_PATHS]`.
pub fn accumulate_trade_mtm(
    trade: &Trade,
    env: &MarketEnv,
    cube: &PathCube,
    d: usize,
    t: f64,
    ns_mtm: &mut [f64],
) {
    let row = d * NUM_PATHS;
    match trade.kind {
        TradeKind::IrSwap {
            ccy,
            notional,
            fixed_rate,
            maturity,
            pay_fixed,
            freq,
        } => {
            if t >= maturity - 1e-9 {
                return;
            }
            let c_idx = ccy as usize;
            let curve = &env.curves[c_idx];
            let hw = &env.hw[c_idx];
            let sign = if pay_fixed { 1.0 } else { -1.0 };

            // Build remaining coupon payment dates
            let mut pay_dates = [0.0f64; 24];
            let mut n_pay = 0usize;
            let mut tp = maturity;
            while tp > t + 1e-9 && n_pay < 24 {
                pay_dates[n_pay] = tp;
                n_pay += 1;
                tp -= freq;
            }
            if n_pay == 0 {
                return;
            }

            // Precompute curve ratios & HW B(t, T_k) outside path loop!
            let p0_t = curve.discount(t);
            let f0_t = curve.inst_forward(t);
            let var_pref = (hw.sigma * hw.sigma / (4.0 * hw.a)) * (1.0 - exp(-2.0 * hw.a * t));

            let mut ln_a = [0.0f64; 24];
            let mut b_k = [0.0f64; 24];
            for k in 0..n_pay {
                let b = hw.b_factor(t, pay_dates[k]);
                b_k[k] = b;
                ln_a[k] = log(curve.discount(pay_dates[k]) / p0_t) + b * f0_t - var_pref * b * b;
            }

            let coupon = fixed_rate * freq;
            for p in 0..NUM_PATHS {
                let idx = row + p;
                let r_t = rate_at(cube, ccy, idx);
                let mut annuity = 0.0;
                let p_mat = exp(ln_a[0] - b_k[0] * r_t);
                annuity += p_mat;
                for k in 1..n_pay {
                    annuity += exp(ln_a[k] - b_k[k] * r_t);
                }
                // Floating leg ≈ 1 - P(t, T_mat); Fixed leg = coupon * annuity
                let val_ccy = sign * notional * ((1.0 - p_mat) - coupon * annuity);
                ns_mtm[p] += ccy_to_usd(ccy, val_ccy, cube.eurusd[idx], cube.usdjpy[idx]);
            }
        }
        TradeKind::XccySwap {
            foreign_ccy,
            usd_notional,
            foreign_notional,
            usd_rate,
            foreign_rate,
            maturity,
            receive_foreign,
        } => {
            if t >= maturity - 1e-9 {
                return;
            }
            let f_idx = foreign_ccy as usize;
            let sign = if receive_foreign { 1.0 } else { -1.0 };
            let freq = 0.5;
            let mut pay_dates = [0.0f64; 24];
            let mut n_pay = 0usize;
            let mut tp = maturity;
            while tp > t + 1e-9 && n_pay < 24 {
                pay_dates[n_pay] = tp;
                n_pay += 1;
                tp -= freq;
            }
            if n_pay == 0 {
                return;
            }

            let precompute = |c_idx: usize| -> ([f64; 24], [f64; 24]) {
                let curve = &env.curves[c_idx];
                let hw = &env.hw[c_idx];
                let p0_t = curve.discount(t);
                let f0_t = curve.inst_forward(t);
                let vp = (hw.sigma * hw.sigma / (4.0 * hw.a)) * (1.0 - exp(-2.0 * hw.a * t));
                let mut la = [0.0f64; 24];
                let mut bk = [0.0f64; 24];
                for k in 0..n_pay {
                    let b = hw.b_factor(t, pay_dates[k]);
                    bk[k] = b;
                    la[k] = log(curve.discount(pay_dates[k]) / p0_t) + b * f0_t - vp * b * b;
                }
                (la, bk)
            };
            let (la_u, bk_u) = precompute(0);
            let (la_f, bk_f) = precompute(f_idx);
            let c_u = usd_rate * freq;
            let c_f = foreign_rate * freq;

            for p in 0..NUM_PATHS {
                let idx = row + p;
                let ru = cube.r_usd[idx];
                let rf = rate_at(cube, foreign_ccy, idx);

                let pm_u = exp(la_u[0] - bk_u[0] * ru);
                let mut ann_u = pm_u;
                for k in 1..n_pay {
                    ann_u += exp(la_u[k] - bk_u[k] * ru);
                }
                let pv_usd = usd_notional * (pm_u + c_u * ann_u);

                let pm_f = exp(la_f[0] - bk_f[0] * rf);
                let mut ann_f = pm_f;
                for k in 1..n_pay {
                    ann_f += exp(la_f[k] - bk_f[k] * rf);
                }
                let pv_for_usd = ccy_to_usd(
                    foreign_ccy,
                    foreign_notional * (pm_f + c_f * ann_f),
                    cube.eurusd[idx],
                    cube.usdjpy[idx],
                );
                ns_mtm[p] += sign * (pv_for_usd - pv_usd);
            }
        }
        TradeKind::FxForward {
            pair_idx,
            notional_base,
            strike,
            maturity,
            is_long,
        } => {
            if t >= maturity - 1e-9 {
                return;
            }
            let sign = if is_long { 1.0 } else { -1.0 };
            for p in 0..NUM_PATHS {
                let idx = row + p;
                let df_usd = env.hw[0].zcb_price(&env.curves[0], t, maturity, cube.r_usd[idx]);
                if pair_idx == 0 {
                    // EURUSD: base=EUR, quote=USD
                    let df_eur = env.hw[1].zcb_price(&env.curves[1], t, maturity, cube.r_eur[idx]);
                    let mtm = sign * notional_base * (cube.eurusd[idx] * df_eur - strike * df_usd);
                    ns_mtm[p] += mtm;
                } else {
                    // USDJPY: base=USD, quote=JPY -> convert JPY MTM back to USD via / usdjpy
                    let df_jpy = env.hw[2].zcb_price(&env.curves[2], t, maturity, cube.r_jpy[idx]);
                    let s = cube.usdjpy[idx];
                    let mtm_jpy = sign * notional_base * (s * df_usd - strike * df_jpy);
                    ns_mtm[p] += mtm_jpy / s;
                }
            }
        }
        TradeKind::FxOption {
            pair_idx,
            notional_base,
            strike,
            maturity,
            is_call,
            is_long,
        } => {
            if t >= maturity - 1e-9 {
                return;
            }
            let tau = maturity - t;
            let vol = env.fx_vol[pair_idx];
            let vol_sqrt_t = vol * sqrt(tau);
            let pos_sign = if is_long { 1.0 } else { -1.0 };

            for p in 0..NUM_PATHS {
                let idx = row + p;
                let df_usd = env.hw[0].zcb_price(&env.curves[0], t, maturity, cube.r_usd[idx]);
                let (spot, df_dom, df_for, to_usd) = if pair_idx == 0 {
                    let df_eur = env.hw[1].zcb_price(&env.curves[1], t, maturity, cube.r_eur[idx]);
                    (cube.eurusd[idx], df_usd, df_eur, 1.0)
                } else {
                    let df_jpy = env.hw[2].zcb_price(&env.curves[2], t, maturity, cube.r_jpy[idx]);
                    let s = cube.usdjpy[idx];
                    (s, df_jpy, df_usd, 1.0 / s)
                };

                let fwd = spot * (df_for / df_dom);
                let d1 = (log(fwd / strike) + 0.5 * vol * vol * tau) / vol_sqrt_t;
                let d2 = d1 - vol_sqrt_t;
                let opt_undisc = if is_call {
                    fwd * norm_cdf(d1) - strike * norm_cdf(d2)
                } else {
                    strike * norm_cdf(-d2) - fwd * norm_cdf(-d1)
                };
                ns_mtm[p] += pos_sign * notional_base * df_dom * opt_undisc * to_usd;
            }
        }
        TradeKind::Swaption {
            ccy,
            notional,
            strike,
            expiry,
            swap_tenor,
            vol,
            is_payer,
            is_long,
        } => {
            if t >= expiry - 1e-9 {
                return;
            }
            let c_idx = ccy as usize;
            let tau = expiry - t;
            let vol_sqrt_t = vol * sqrt(tau);
            let pos_sign = if is_long { 1.0 } else { -1.0 };
            let freq = 0.5;
            let n_steps = (swap_tenor / freq) as usize;

            for p in 0..NUM_PATHS {
                let idx = row + p;
                let r_t = rate_at(cube, ccy, idx);
                let p_exp = env.hw[c_idx].zcb_price(&env.curves[c_idx], t, expiry, r_t);
                let p_end = env.hw[c_idx].zcb_price(&env.curves[c_idx], t, expiry + swap_tenor, r_t);
                let mut ann = 0.0;
                for s in 1..=n_steps {
                    let td = expiry + (s as f64) * freq;
                    ann += freq * env.hw[c_idx].zcb_price(&env.curves[c_idx], t, td, r_t);
                }
                let fwd_swap = ((p_exp - p_end) / ann).max(1e-5);
                let d1 = (log(fwd_swap / strike) + 0.5 * vol * vol * tau) / vol_sqrt_t;
                let d2 = d1 - vol_sqrt_t;
                let black = if is_payer {
                    fwd_swap * norm_cdf(d1) - strike * norm_cdf(d2)
                } else {
                    strike * norm_cdf(-d2) - fwd_swap * norm_cdf(-d1)
                };
                let val_ccy = pos_sign * notional * ann * black;
                ns_mtm[p] += ccy_to_usd(ccy, val_ccy, cube.eurusd[idx], cube.usdjpy[idx]);
            }
        }
    }
}
