use core::arch::wasm32::*;
use libm::floor;

use crate::market_mc::{NUM_DATES, NUM_PATHS, SIM_DATES};

pub const NUM_NETTING_SETS: usize = 3;

/// ISDA Credit Support Annex (CSA) Variation Margin & Initial Margin parameters.
#[derive(Clone, Copy)]
pub struct CsaSpec {
    pub collateralized: bool,
    pub threshold_cpty: f64, // Counterparty threshold (we collect VM above this)
    pub threshold_bank: f64, // Bank threshold (we post VM below -threshold_bank)
    pub mta: f64,            // Minimum Transfer Amount
    pub rounding: f64,       // Margin call rounding increment
    pub independent_amt: f64,// Net Independent Amount held by bank
    pub im_ratio: f64,       // Dynamic SIMM-like Initial Margin fraction of abs exposure vol
    pub mpor_years: f64,     // Margin Period of Risk (e.g., 10bd = 10/252 ≈ 0.0397y)
    pub col_spread_bp: f64,  // Collateral remuneration spread vs OIS (for ColVA)
}

pub fn default_csa_specs() -> [CsaSpec; NUM_NETTING_SETS] {
    [
        // NS 0: Bilateral Dealer CSA with thresholds, MTA, rounding & MPOR
        CsaSpec {
            collateralized: true,
            threshold_cpty: 2.5e6,
            threshold_bank: 4.0e6,
            mta: 250_000.0,
            rounding: 10_000.0,
            independent_amt: 0.0,
            im_ratio: 0.15,
            mpor_years: 10.0 / 252.0,
            col_spread_bp: 12.0,
        },
        // NS 1: Zero-Threshold Daily VM + Independent Amount CSA
        CsaSpec {
            collateralized: true,
            threshold_cpty: 0.0,
            threshold_bank: 0.0,
            mta: 100_000.0,
            rounding: 5_000.0,
            independent_amt: 1.0e6,
            im_ratio: 0.25,
            mpor_years: 10.0 / 252.0,
            col_spread_bp: 8.0,
        },
        // NS 2: Uncollateralized Corporate Netting Set
        CsaSpec {
            collateralized: false,
            threshold_cpty: f64::INFINITY,
            threshold_bank: f64::INFINITY,
            mta: 0.0,
            rounding: 0.0,
            independent_amt: 0.0,
            im_ratio: 0.0,
            mpor_years: 0.0,
            col_spread_bp: 0.0,
        },
    ]
}

/// Netting-set exposure cube storing raw MTM, collateral balance, and collateralized
/// positive/negative exposure across [NUM_DATES x NUM_PATHS].
pub struct NettingSetCube {
    pub mtm: Vec<f64>,   // Raw netted portfolio MTM V(t, ω)
    pub col: Vec<f64>,   // Posted/held Variation Margin balance C(t, ω)
    pub exp_p: Vec<f64>, // Collateralized Positive Exposure E+(t, ω) >= 0
    pub exp_n: Vec<f64>, // Collateralized Negative Exposure E-(t, ω) <= 0
}

impl NettingSetCube {
    pub fn new() -> Self {
        let n = NUM_DATES * NUM_PATHS;
        Self {
            mtm: vec![0.0; n],
            col: vec![0.0; n],
            exp_p: vec![0.0; n],
            exp_n: vec![0.0; n],
        }
    }

    pub fn clear_mtm(&mut self) {
        self.mtm.fill(0.0);
    }
}

#[inline]
fn round_margin(x: f64, step: f64) -> f64 {
    if step <= 0.0 {
        return x;
    }
    floor((x / step) + 0.5) * step
}

/// Simulates path-dependent CSA collateral mechanics with MPOR lookback, bilateral
/// thresholds, MTA, rounding, and dynamic IM, then applies SIMD128 f64x2 clipping
/// to compute E+(t, ω) and E-(t, ω).
pub fn apply_csa_collateral(spec: &CsaSpec, ns: &mut NettingSetCube) {
    let v_zero = f64x2_splat(0.0);

    if !spec.collateralized {
        // Uncollateralized: E+ = max(V, 0), E- = min(V, 0) via SIMD128 f64x2
        ns.col.fill(0.0);
        let total = NUM_DATES * NUM_PATHS;
        let mut i = 0;
        while i < total {
            unsafe {
                let vv = v128_load(ns.mtm.as_ptr().add(i) as *const v128);
                let vp = f64x2_max(vv, v_zero);
                let vn = f64x2_min(vv, v_zero);
                v128_store(ns.exp_p.as_mut_ptr().add(i) as *mut v128, vp);
                v128_store(ns.exp_n.as_mut_ptr().add(i) as *mut v128, vn);
            }
            i += 2;
        }
        return;
    }

    // Track per-path active VM collateral balance across dates
    let mut prev_col = [spec.independent_amt; NUM_PATHS];

    for d in 0..NUM_DATES {
        let t = SIM_DATES[d];
        let row = d * NUM_PATHS;

        // Compute cross-sectional MTM dispersion for dynamic SIMM-like IM scaling
        let mut sum_abs = 0.0;
        for p in 0..NUM_PATHS {
            sum_abs += ns.mtm[row + p].abs();
        }
        let dyn_im = spec.im_ratio * (sum_abs / (NUM_PATHS as f64));

        // Find lookback interpolation for V(t - MPOR)
        let t_mpor = (t - spec.mpor_years).max(0.0);
        let mut d_lo = 0usize;
        while d_lo + 1 < d && SIM_DATES[d_lo + 1] <= t_mpor {
            d_lo += 1;
        }
        let d_hi = if d_lo < d { d_lo + 1 } else { d_lo };
        let alpha = if d_hi > d_lo {
            (t_mpor - SIM_DATES[d_lo]) / (SIM_DATES[d_hi] - SIM_DATES[d_lo])
        } else {
            0.0
        };
        let row_lo = d_lo * NUM_PATHS;
        let row_hi = d_hi * NUM_PATHS;

        // Update VM balance per path using lookback MTM V(t - MPOR)
        for p in 0..NUM_PATHS {
            let v_mpor = ns.mtm[row_lo + p] * (1.0 - alpha) + ns.mtm[row_hi + p] * alpha;
            let target_col = if v_mpor > spec.threshold_cpty {
                (v_mpor - spec.threshold_cpty) + spec.independent_amt
            } else if v_mpor < -spec.threshold_bank {
                (v_mpor + spec.threshold_bank) + spec.independent_amt
            } else {
                spec.independent_amt
            };

            let delta = target_col - prev_col[p];
            let new_col = if delta.abs() >= spec.mta {
                prev_col[p] + round_margin(delta, spec.rounding)
            } else {
                prev_col[p]
            };
            prev_col[p] = new_col;
            ns.col[row + p] = new_col;
        }

        // Vectorized SIMD128 f64x2 collateralized exposure E+ = max(V - C - IM, 0), E- = min(V - C + IM, 0)
        let v_im = f64x2_splat(dyn_im);
        let mut p = 0;
        while p < NUM_PATHS {
            unsafe {
                let vv = v128_load(ns.mtm.as_ptr().add(row + p) as *const v128);
                let vc = v128_load(ns.col.as_ptr().add(row + p) as *const v128);
                let vnet = f64x2_sub(vv, vc);
                let vp = f64x2_max(f64x2_sub(vnet, v_im), v_zero);
                let vn = f64x2_min(f64x2_add(vnet, v_im), v_zero);
                v128_store(ns.exp_p.as_mut_ptr().add(row + p) as *mut v128, vp);
                v128_store(ns.exp_n.as_mut_ptr().add(row + p) as *mut v128, vn);
            }
            p += 2;
        }
    }
}
