use core::arch::wasm32::*;
use libm::exp;

use crate::csa_collateral::{CsaSpec, NettingSetCube};
use crate::curves::CreditCurve;
use crate::market_mc::{PathCube, NUM_DATES, NUM_PATHS, SIM_DATES};

#[derive(Clone, Default)]
pub struct XvaReport {
    pub cva_unilateral: f64,
    pub cva_bilateral: f64,
    pub dva_bilateral: f64,
    pub cva_wwr: f64,
    pub fva_fca: f64,
    pub fva_fba: f64,
    pub colva: f64,
    pub epe: f64,
    pub ene: f64,
    pub effective_epe: f64,
    pub peak_pfe_95: f64,
    pub peak_pfe_975: f64,
    pub peak_pfe_99: f64,
    pub ee_profile: [f64; NUM_DATES],
    pub ene_profile: [f64; NUM_DATES],
    pub pfe975_profile: [f64; NUM_DATES],
}

/// Computes full XVA metrics (Unilateral/Bilateral CVA, DVA, Wrong-Way Risk CVA,
/// Funding Valuation Adjustment FCA/FBA, ColVA, Basel III Effective EPE, and PFE 95/97.5/99%)
/// over a single netting-set exposure cube.
pub fn compute_xva(
    cube: &PathCube,
    ns: &NettingSetCube,
    csa: &CsaSpec,
    cpty_credit: &CreditCurve,
    bank_credit: &CreditCurve,
    funding_spread_bp: f64,
) -> XvaReport {
    let mut rep = XvaReport::default();
    let inv_n = 1.0 / (NUM_PATHS as f64);
    let lgd_c = 1.0 - cpty_credit.recovery;
    let lgd_b = 1.0 - bank_credit.recovery;
    let fund_spread = funding_spread_bp * 1e-4;
    let col_spread = csa.col_spread_bp * 1e-4;

    let mut ee_disc = [0.0f64; NUM_DATES];
    let mut ene_disc = [0.0f64; NUM_DATES];
    let mut col_disc = [0.0f64; NUM_DATES];
    let mut sort_buf = [0.0f64; NUM_PATHS];

    // Step 1: Compute per-tenor EE, ENE, discounted EE/ENE, and PFE quantiles using SIMD128
    for d in 0..NUM_DATES {
        let row = d * NUM_PATHS;
        let mut sum_ep = f64x2_splat(0.0);
        let mut sum_en = f64x2_splat(0.0);
        let mut sum_dep = f64x2_splat(0.0);
        let mut sum_den = f64x2_splat(0.0);
        let mut sum_dcol = f64x2_splat(0.0);

        let mut p = 0;
        while p < NUM_PATHS {
            unsafe {
                let vep = v128_load(ns.exp_p.as_ptr().add(row + p) as *const v128);
                let ven = v128_load(ns.exp_n.as_ptr().add(row + p) as *const v128);
                let vdf = v128_load(cube.df_num.as_ptr().add(row + p) as *const v128);
                let vcl = v128_load(ns.col.as_ptr().add(row + p) as *const v128);

                sum_ep = f64x2_add(sum_ep, vep);
                sum_en = f64x2_add(sum_en, ven);
                sum_dep = f64x2_add(sum_dep, f64x2_mul(vep, vdf));
                sum_den = f64x2_add(sum_den, f64x2_mul(ven, vdf));
                sum_dcol = f64x2_add(sum_dcol, f64x2_mul(vcl, vdf));
            }
            sort_buf[p] = ns.exp_p[row + p];
            sort_buf[p + 1] = ns.exp_p[row + p + 1];
            p += 2;
        }

        rep.ee_profile[d] = (f64x2_extract_lane::<0>(sum_ep) + f64x2_extract_lane::<1>(sum_ep)) * inv_n;
        rep.ene_profile[d] = (f64x2_extract_lane::<0>(sum_en) + f64x2_extract_lane::<1>(sum_en)) * inv_n;
        ee_disc[d] = (f64x2_extract_lane::<0>(sum_dep) + f64x2_extract_lane::<1>(sum_dep)) * inv_n;
        ene_disc[d] = (f64x2_extract_lane::<0>(sum_den) + f64x2_extract_lane::<1>(sum_den)) * inv_n;
        col_disc[d] = (f64x2_extract_lane::<0>(sum_dcol) + f64x2_extract_lane::<1>(sum_dcol)) * inv_n;

        // Exact deterministic quantile sorting for PFE 95%, 97.5%, 99%
        sort_buf.sort_unstable_by(|a, b| a.total_cmp(b));
        let p95 = sort_buf[(NUM_PATHS * 95) / 100];
        let p975 = sort_buf[(NUM_PATHS * 975) / 1000];
        let p99 = sort_buf[(NUM_PATHS * 99) / 100];
        rep.pfe975_profile[d] = p975;
        if p95 > rep.peak_pfe_95 {
            rep.peak_pfe_95 = p95;
        }
        if p975 > rep.peak_pfe_975 {
            rep.peak_pfe_975 = p975;
        }
        if p99 > rep.peak_pfe_99 {
            rep.peak_pfe_99 = p99;
        }
    }

    // Step 2: Time-integrated EPE, ENE, Basel III Effective EPE (1Y horizon or full),
    // Unilateral/Bilateral CVA, DVA, FVA (FCA/FBA), ColVA
    let mut epe_acc = 0.0;
    let mut ene_acc = 0.0;
    let mut eff_ee_run = 0.0;
    let mut eff_epe_acc = 0.0;
    let total_horizon = SIM_DATES[NUM_DATES - 1];

    // Path-level cumulative stochastic hazard for Wrong-Way Risk (WWR) CVA
    let mut path_cum_h = [0.0f64; NUM_PATHS];
    let mut wwr_cva_acc = 0.0;

    for d in 1..NUM_DATES {
        let t0 = SIM_DATES[d - 1];
        let t1 = SIM_DATES[d];
        let dt = t1 - t0;
        let t_mid = 0.5 * (t0 + t1);

        epe_acc += 0.5 * (rep.ee_profile[d - 1] + rep.ee_profile[d]) * dt;
        ene_acc += 0.5 * (rep.ene_profile[d - 1] + rep.ene_profile[d]) * dt;

        // Effective EE is non-decreasing envelope over the exposure profile
        if rep.ee_profile[d] > eff_ee_run {
            eff_ee_run = rep.ee_profile[d];
        }
        eff_epe_acc += eff_ee_run * dt;

        let qc0 = cpty_credit.survival(t0);
        let qc1 = cpty_credit.survival(t1);
        let qb0 = bank_credit.survival(t0);
        let qb1 = bank_credit.survival(t1);
        let dpd_c = (qc0 - qc1).max(0.0);
        let dpd_b = (qb0 - qb1).max(0.0);
        let qb_mid = 0.5 * (qb0 + qb1);
        let qc_mid = 0.5 * (qc0 + qc1);

        let ee_mid = 0.5 * (ee_disc[d - 1] + ee_disc[d]);
        let ene_mid = 0.5 * (ene_disc[d - 1] + ene_disc[d]);
        let col_mid = 0.5 * (col_disc[d - 1] + col_disc[d]);

        rep.cva_unilateral += lgd_c * ee_mid * dpd_c;
        rep.cva_bilateral += lgd_c * ee_mid * qb_mid * dpd_c;
        rep.dva_bilateral += lgd_b * (-ene_mid) * qc_mid * dpd_b;

        // Funding Valuation Adjustment (FCA on positive exposure, FBA on negative exposure)
        let joint_surv = qc_mid * qb_mid;
        rep.fva_fca += fund_spread * ee_mid * joint_surv * dt;
        rep.fva_fba += fund_spread * (-ene_mid) * joint_surv * dt;
        rep.colva += col_spread * col_mid * joint_surv * dt;

        // Path-dependent Wrong-Way Risk CVA: λ_path(t, ω) = λ_0(t) * (1 + β*(wwr_fac - 1))
        let h_base = cpty_credit.hazard_at(t_mid);
        let beta = cpty_credit.wwr_beta;
        let row_prev = (d - 1) * NUM_PATHS;
        let row_curr = d * NUM_PATHS;
        let mut step_wwr = 0.0;
        for p in 0..NUM_PATHS {
            let mult = (1.0 + beta * (cube.wwr_fac[row_curr + p] - 1.0)).clamp(0.15, 6.0);
            let dh = h_base * mult * dt;
            let q_prev = exp(-path_cum_h[p]);
            path_cum_h[p] += dh;
            let q_curr = exp(-path_cum_h[p]);
            let dpd_p = q_prev - q_curr;
            let ep_mid_disc = 0.5
                * (ns.exp_p[row_prev + p] * cube.df_num[row_prev + p]
                    + ns.exp_p[row_curr + p] * cube.df_num[row_curr + p]);
            step_wwr += ep_mid_disc * dpd_p;
        }
        wwr_cva_acc += lgd_c * qb_mid * (step_wwr * inv_n);
    }

    rep.cva_wwr = wwr_cva_acc;
    rep.epe = epe_acc / total_horizon;
    rep.ene = ene_acc / total_horizon;
    rep.effective_epe = eff_epe_acc / total_horizon;
    rep
}
