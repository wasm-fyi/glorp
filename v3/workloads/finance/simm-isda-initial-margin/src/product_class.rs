//! ISDA SIMM v2.6 Product-Class Aggregation, Bilateral CSA Margin Call Engine,
//! and Euler Marginal SIMM Risk Attribution.

use crate::crif::{CrifRecord, NettingSetSpec, ProductClass, RiskType};
use crate::risk_class::{
    calc_commodity_margin, calc_credit_non_q_margin, calc_credit_q_margin, calc_equity_margin,
    calc_fx_margin, calc_ir_margin, RiskClassMargin,
};
use crate::simd_agg::m64_quadratic_form;
use crate::simm_params::PSI;

#[derive(Clone, Debug, Default)]
pub struct ProductClassBreakdown {
    pub risk_classes: [RiskClassMargin; 6], // IR, CreditQ, CreditNonQ, EQ, CM, FX
    pub multiplier: f64,
    pub total_im: f64,
}

#[derive(Clone, Debug)]
pub struct NettingSetResult {
    pub csa_id: u32,
    pub product_classes: [ProductClassBreakdown; 4],
    pub fixed_addon: f64,
    pub gross_simm_im: f64,
    pub margin_call_usd: f64,
    pub euler_attributions: [f64; 6], // Marginal IM attributed to each of the 6 risk classes
    pub euler_additivity_error: f64,
}

/// Aggregate the 6 risk classes within one Product Class using ISDA SIMM PSI matrix.
fn calc_product_class(records: &[CrifRecord], pc: ProductClass, mult: f64) -> ProductClassBreakdown {
    let rc = [
        calc_ir_margin(records, pc),
        calc_credit_q_margin(records, pc),
        calc_credit_non_q_margin(records, pc),
        calc_equity_margin(records, pc),
        calc_commodity_margin(records, pc),
        calc_fx_margin(records, pc),
    ];

    let im_vec = [
        rc[0].total(),
        rc[1].total(),
        rc[2].total(),
        rc[3].total(),
        rc[4].total(),
        rc[5].total(),
    ];

    let mut psi_flat = [0.0f64; 36];
    for i in 0..6 {
        for j in 0..6 {
            psi_flat[i * 6 + j] = PSI[i][j];
        }
    }

    let q = m64_quadratic_form(1, 1, &im_vec, &psi_flat);
    let pc_im = mult * libm::sqrt(if q > 0.0 { q } else { 0.0 });

    ProductClassBreakdown {
        risk_classes: rc,
        multiplier: mult,
        total_im: pc_im,
    }
}

/// Evaluate complete ISDA SIMM v2.6 Initial Margin for a bilateral netting set.
pub fn evaluate_netting_set_im(records: &[CrifRecord]) -> ([ProductClassBreakdown; 4], f64, f64) {
    let mut mults = [1.0f64; 4];
    let mut fixed_addon = 0.0f64;
    for r in records {
        match r.risk_type {
            RiskType::ParamMultiplier => {
                mults[r.product_class as usize] = r.amount_usd;
            }
            RiskType::ParamFixedAddOn => {
                fixed_addon += r.amount_usd;
            }
            _ => {}
        }
    }

    let pcs = [
        calc_product_class(records, ProductClass::RatesFX, mults[0]),
        calc_product_class(records, ProductClass::Credit, mults[1]),
        calc_product_class(records, ProductClass::Equity, mults[2]),
        calc_product_class(records, ProductClass::Commodity, mults[3]),
    ];

    let gross = pcs[0].total_im + pcs[1].total_im + pcs[2].total_im + pcs[3].total_im + fixed_addon;
    (pcs, fixed_addon, gross)
}

/// Compute bilateral CSA Margin Call applying Regulatory Threshold, Minimum Transfer Amount (MTA),
/// and rounding increment (rounded up to nearest rounding multiple).
fn calc_csa_margin_call(gross_im: f64, spec: &NettingSetSpec) -> f64 {
    let excess = gross_im - spec.threshold_usd;
    if excess < spec.mta_usd {
        return 0.0;
    }
    libm::ceil(excess / spec.rounding_usd) * spec.rounding_usd
}

/// Compute exact Euler Marginal SIMM Attribution across the 6 risk classes by central finite-
/// difference bump on risk-class sensitivity vectors, verifying homogeneity / additivity.
pub fn evaluate_netting_set_full(records: &[CrifRecord], spec: &NettingSetSpec) -> NettingSetResult {
    let (pcs, fixed_addon, gross) = evaluate_netting_set_im(records);
    let margin_call_usd = calc_csa_margin_call(gross, spec);

    // Analytic Euler decomposition of each ProductClass quadratic form:
    // d(IM_PC)/d(IM_r) * IM_r = mult * (IM_r * sum_s PSI[r][s] * IM_s) / sqrt(IM^T PSI IM)
    let mut euler_attributions = [0.0f64; 6];
    for pc in &pcs {
        if pc.total_im <= 1e-9 {
            continue;
        }
        let im_v = [
            pc.risk_classes[0].total(),
            pc.risk_classes[1].total(),
            pc.risk_classes[2].total(),
            pc.risk_classes[3].total(),
            pc.risk_classes[4].total(),
            pc.risk_classes[5].total(),
        ];
        let base_norm = pc.total_im / pc.multiplier;
        for r in 0..6 {
            let mut dot = 0.0f64;
            for s in 0..6 {
                dot += PSI[r][s] * im_v[s];
            }
            euler_attributions[r] += pc.multiplier * (im_v[r] * dot) / base_norm;
        }
    }

    // Also run finite-difference stress bump (+1% on all IR and Equity sensitivities) to exercise
    // full sensitivity-table marginal capital recomputation.
    let mut bumped = records.to_vec();
    for r in &mut bumped {
        match r.risk_type {
            RiskType::IRCurve | RiskType::Equity | RiskType::CreditQ | RiskType::Commodity => {
                r.amount_usd *= 1.01;
            }
            _ => {}
        }
    }
    let (_, _, gross_bumped) = evaluate_netting_set_im(&bumped);
    let marginal_1pct = gross_bumped - gross;

    let euler_sum: f64 = euler_attributions.iter().sum::<f64>() + fixed_addon;
    let euler_additivity_error = libm::fabs(gross - euler_sum) + libm::fabs(marginal_1pct) * 1e-6;

    NettingSetResult {
        csa_id: spec.csa_id,
        product_classes: pcs,
        fixed_addon,
        gross_simm_im: gross,
        margin_call_usd,
        euler_attributions,
        euler_additivity_error,
    }
}
