//! ISDA SIMM v2.6 Risk-Class Delta, Vega, Curvature, and BaseCorr Calculators.
//!
//! Implements all 6 ISDA SIMM risk classes:
//!   0. Interest Rate (IR)
//!   1. Credit Qualifying (CreditQ)
//!   2. Credit Non-Qualifying (CreditNonQ)
//!   3. Equity (EQ)
//!   4. Commodity (CM)
//!   5. Foreign Exchange (FX)

use crate::crif::{CrifRecord, ProductClass, RiskType};
use crate::simd_agg::{m64_quadratic_form, simd_quad_form_local};
use crate::simm_params::*;
use smallvec::SmallVec;

#[derive(Clone, Copy, Debug, Default)]
pub struct RiskClassMargin {
    pub delta: f64,
    pub vega: f64,
    pub curvature: f64,
    pub base_corr: f64,
}

impl RiskClassMargin {
    #[inline]
    pub fn total(&self) -> f64 {
        self.delta + self.vega + self.curvature + self.base_corr
    }
}

/// Currency volatility tier for IR & FX
#[inline]
fn ccy_ir_rw(ccy_id: u16) -> &'static [f64; NUM_IR_TENORS] {
    match ccy_id {
        3 => &IR_RW_LOW,            // JPY
        7 | 8 | 9 => &IR_RW_HIGH,   // BRL, MXN, ZAR
        _ => &IR_RW_REGULAR,        // USD, EUR, GBP, CHF, AUD, CAD
    }
}

#[inline]
fn ccy_ir_delta_ct(ccy_id: u16) -> f64 {
    match ccy_id {
        0..=2 => IR_DELTA_CT_REGULAR_WELL_TRADED,
        3 => IR_DELTA_CT_LOW,
        4..=6 => IR_DELTA_CT_REGULAR_LESS_TRADED,
        _ => IR_DELTA_CT_HIGH,
    }
}

#[inline]
fn ccy_ir_vega_ct(ccy_id: u16) -> f64 {
    match ccy_id {
        0..=2 => IR_VEGA_CT_REGULAR_WELL_TRADED,
        3 => IR_VEGA_CT_LOW,
        4..=6 => IR_VEGA_CT_REGULAR_LESS_TRADED,
        _ => IR_VEGA_CT_HIGH,
    }
}

#[inline]
fn clamp_sb(sb: f64, kb: f64) -> f64 {
    if sb > kb {
        kb
    } else if sb < -kb {
        -kb
    } else {
        sb
    }
}

// =============================================================================
// 1. INTEREST RATE (Delta + Vega + Curvature)
// =============================================================================
pub fn calc_ir_margin(records: &[CrifRecord], pc: ProductClass) -> RiskClassMargin {
    const MAX_CCY: usize = 10;
    const NUM_SUB: usize = 6;
    // Per-currency: 12 tenors x 6 subcurves + 1 inflation + 1 xccy_basis
    const IR_NODES: usize = NUM_IR_TENORS * NUM_SUB + 2;

    let mut present_ccy = [false; MAX_CCY];
    let mut delta_s = [[0.0f64; IR_NODES]; MAX_CCY];
    let mut vega_s = [[0.0f64; NUM_IR_TENORS]; MAX_CCY];
    let mut has_vega = [false; MAX_CCY];

    for r in records {
        if r.product_class != pc {
            continue;
        }
        let c = (r.qualifier_id as usize).min(MAX_CCY - 1);
        match r.risk_type {
            RiskType::IRCurve => {
                let t = (r.tenor_idx as usize).min(NUM_IR_TENORS - 1);
                let sc = (r.sub_curve as usize).min(NUM_SUB - 1);
                delta_s[c][sc * NUM_IR_TENORS + t] += r.amount_usd;
                present_ccy[c] = true;
            }
            RiskType::Inflation => {
                delta_s[c][NUM_IR_TENORS * NUM_SUB] += r.amount_usd;
                present_ccy[c] = true;
            }
            RiskType::XCcyBasis => {
                delta_s[c][NUM_IR_TENORS * NUM_SUB + 1] += r.amount_usd;
                present_ccy[c] = true;
            }
            RiskType::IRVol | RiskType::InflationVol => {
                let t = (r.tenor_idx as usize).min(NUM_IR_TENORS - 1);
                vega_s[c][t] += r.amount_usd;
                has_vega[c] = true;
            }
            _ => {}
        }
    }

    // --- IR Delta ---
    let mut kb_list: SmallVec<[f64; MAX_CCY]> = SmallVec::new();
    let mut sb_list: SmallVec<[f64; MAX_CCY]> = SmallVec::new();
    let mut cr_list: SmallVec<[f64; MAX_CCY]> = SmallVec::new();

    for c in 0..MAX_CCY {
        if !present_ccy[c] {
            continue;
        }
        // Compact non-zero nodes for this currency
        let mut active_idx: SmallVec<[usize; 64]> = SmallVec::new();
        let mut raw_sum = 0.0f64;
        for idx in 0..IR_NODES {
            let v = delta_s[c][idx];
            if v != 0.0 {
                active_idx.push(idx);
                // XCCY basis is excluded from IR delta concentration sum per ISDA SIMM
                if idx != NUM_IR_TENORS * NUM_SUB + 1 {
                    raw_sum += v;
                }
            }
        }
        let cr = concentration_factor(libm::fabs(raw_sum), ccy_ir_delta_ct(c as u16));
        let rw_curve = ccy_ir_rw(c as u16);

        let m = active_idx.len();
        let mut ws = Vec::with_capacity(m);
        let mut sum_ws = 0.0f64;
        for &idx in &active_idx {
            let w = if idx < NUM_IR_TENORS * NUM_SUB {
                let t = idx % NUM_IR_TENORS;
                delta_s[c][idx] * rw_curve[t] * cr
            } else if idx == NUM_IR_TENORS * NUM_SUB {
                delta_s[c][idx] * IR_INFLATION_RW * cr
            } else {
                // XCCY basis has no concentration scaling
                delta_s[c][idx] * IR_XCCY_BASIS_RW
            };
            ws.push(w);
            sum_ws += w;
        }

        // Build intra-currency correlation matrix (m x m)
        let mut corr = vec![0.0f64; m * m];
        for i in 0..m {
            let ni = active_idx[i];
            for j in 0..m {
                if i == j {
                    corr[i * m + j] = 1.0;
                    continue;
                }
                let nj = active_idx[j];
                let inf_idx = NUM_IR_TENORS * NUM_SUB;
                let xccy_idx = NUM_IR_TENORS * NUM_SUB + 1;
                let rho = if ni == xccy_idx || nj == xccy_idx {
                    IR_XCCY_CORR
                } else if ni == inf_idx || nj == inf_idx {
                    IR_INFLATION_CORR
                } else {
                    let ti = ni % NUM_IR_TENORS;
                    let sci = ni / NUM_IR_TENORS;
                    let tj = nj % NUM_IR_TENORS;
                    let scj = nj / NUM_IR_TENORS;
                    let phi = if sci == scj { 1.0 } else { IR_SUBCURVE_CORR };
                    IR_TENOR_CORR[ti][tj] * phi
                };
                corr[i * m + j] = rho;
            }
        }

        // Evaluate K_b^2 = ws^T * corr * ws inside Wasm 3.0 Memory64 arena
        let kb_sq = if m <= 64 {
            m64_quadratic_form(0, 0, &ws, &corr)
        } else {
            simd_quad_form_local(&ws, &corr, m)
        };
        let kb = libm::sqrt(if kb_sq > 0.0 { kb_sq } else { 0.0 });
        kb_list.push(kb);
        sb_list.push(clamp_sb(sum_ws, kb));
        cr_list.push(cr);
    }

    // Cross-currency IR delta aggregation in Memory64
    let nc = kb_list.len();
    let delta_im = if nc == 0 {
        0.0
    } else {
        let mut mat = vec![0.0f64; nc * nc];
        for i in 0..nc {
            for j in 0..nc {
                mat[i * nc + j] = if i == j {
                    0.0
                } else {
                    IR_CROSS_CCY_GAMMA * conc_ratio(cr_list[i], cr_list[j])
                };
            }
        }
        let mut diag_sum = 0.0f64;
        for &kb in &kb_list {
            diag_sum += kb * kb;
        }
        let cross = m64_quadratic_form(1, 1, &sb_list, &mat);
        let tot = diag_sum + cross;
        libm::sqrt(if tot > 0.0 { tot } else { 0.0 })
    };

    // --- IR Vega & Curvature ---
    let mut v_kb: SmallVec<[f64; MAX_CCY]> = SmallVec::new();
    let mut v_sb: SmallVec<[f64; MAX_CCY]> = SmallVec::new();
    let mut v_cr: SmallVec<[f64; MAX_CCY]> = SmallVec::new();

    let mut c_kb: SmallVec<[f64; MAX_CCY]> = SmallVec::new();
    let mut c_sb: SmallVec<[f64; MAX_CCY]> = SmallVec::new();
    let mut sum_cvr_all = 0.0f64;
    let mut sum_abs_cvr_all = 0.0f64;

    // Pre-flatten 12x12 IR tenor correlation matrix and squared matrix for curvature
    let mut tenor_mat = [0.0f64; NUM_IR_TENORS * NUM_IR_TENORS];
    let mut tenor_mat_sq = [0.0f64; NUM_IR_TENORS * NUM_IR_TENORS];
    for i in 0..NUM_IR_TENORS {
        for j in 0..NUM_IR_TENORS {
            let r = IR_TENOR_CORR[i][j];
            tenor_mat[i * NUM_IR_TENORS + j] = r;
            tenor_mat_sq[i * NUM_IR_TENORS + j] = r * r;
        }
    }

    for c in 0..MAX_CCY {
        if !has_vega[c] {
            continue;
        }
        let mut sum_v_raw = 0.0f64;
        for t in 0..NUM_IR_TENORS {
            sum_v_raw += vega_s[c][t];
        }
        let vcr = concentration_factor(libm::fabs(sum_v_raw), ccy_ir_vega_ct(c as u16));

        let mut vr = [0.0f64; NUM_IR_TENORS];
        let mut cvr = [0.0f64; NUM_IR_TENORS];
        let mut sum_vr = 0.0f64;
        let mut sum_cvr_c = 0.0f64;
        for t in 0..NUM_IR_TENORS {
            vr[t] = IR_VEGA_RW * vega_s[c][t] * vcr;
            sum_vr += vr[t];
            let cv = curvature_sf(t) * vega_s[c][t];
            cvr[t] = cv;
            sum_cvr_c += cv;
            sum_cvr_all += cv;
            sum_abs_cvr_all += libm::fabs(cv);
        }

        let v_sq = m64_quadratic_form(2, 2, &vr, &tenor_mat);
        let kb_v = libm::sqrt(if v_sq > 0.0 { v_sq } else { 0.0 });
        v_kb.push(kb_v);
        v_sb.push(clamp_sb(sum_vr, kb_v));
        v_cr.push(vcr);

        let c_sq = m64_quadratic_form(3, 3, &cvr, &tenor_mat_sq);
        let kb_c = libm::sqrt(if c_sq > 0.0 { c_sq } else { 0.0 });
        c_kb.push(kb_c);
        c_sb.push(clamp_sb(sum_cvr_c, kb_c));
    }

    let nv = v_kb.len();
    let vega_im = if nv == 0 {
        0.0
    } else {
        let mut mat = vec![0.0f64; nv * nv];
        let mut diag = 0.0f64;
        for i in 0..nv {
            diag += v_kb[i] * v_kb[i];
            for j in 0..nv {
                mat[i * nv + j] = if i == j {
                    0.0
                } else {
                    IR_CROSS_CCY_GAMMA * conc_ratio(v_cr[i], v_cr[j])
                };
            }
        }
        let tot = diag + m64_quadratic_form(4, 4, &v_sb, &mat);
        libm::sqrt(if tot > 0.0 { tot } else { 0.0 })
    };

    let curv_im = if nv == 0 {
        0.0
    } else {
        let mut mat = vec![0.0f64; nv * nv];
        let mut diag = 0.0f64;
        let g2 = IR_CROSS_CCY_GAMMA * IR_CROSS_CCY_GAMMA;
        for i in 0..nv {
            diag += c_kb[i] * c_kb[i];
            for j in 0..nv {
                mat[i * nv + j] = if i == j { 0.0 } else { g2 };
            }
        }
        let k_tot = libm::sqrt((diag + m64_quadratic_form(5, 5, &c_sb, &mat)).max(0.0));
        let lam = curvature_lambda(sum_cvr_all, sum_abs_cvr_all);
        let raw = sum_cvr_all + lam * k_tot;
        let pos = if raw > 0.0 { raw } else { 0.0 };
        pos / (IR_HVR * IR_HVR)
    };

    RiskClassMargin {
        delta: delta_im,
        vega: vega_im,
        curvature: curv_im,
        base_corr: 0.0,
    }
}

// =============================================================================
// 2. CREDIT QUALIFYING (Delta + Vega + Curvature + BaseCorr)
// =============================================================================
#[derive(Clone, Copy)]
struct CreditEntry {
    issuer: u16,
    tenor: u8,
    amt: f64,
}

fn aggregate_credit_q_bucket(
    entries: &[CreditEntry],
    rw: f64,
    ct: f64,
    same_rho: f64,
    diff_rho: f64,
    is_curvature: bool,
) -> (f64, f64, f64, f64) {
    if entries.is_empty() {
        return (0.0, 0.0, 0.0, 0.0);
    }
    // Group issuer totals for concentration risk
    let mut issuers: SmallVec<[(u16, f64); 16]> = SmallVec::new();
    for e in entries {
        if let Some(slot) = issuers.iter_mut().find(|x| x.0 == e.issuer) {
            slot.1 += e.amt;
        } else {
            issuers.push((e.issuer, e.amt));
        }
    }

    let m = entries.len();
    let mut ws = Vec::with_capacity(m);
    let mut crs = Vec::with_capacity(m);
    let mut sum_ws = 0.0f64;
    let mut sum_abs = 0.0f64;
    for e in entries {
        let iss_sum = issuers.iter().find(|x| x.0 == e.issuer).map(|x| x.1).unwrap_or(e.amt);
        let cr = if is_curvature {
            1.0
        } else {
            concentration_factor(libm::fabs(iss_sum), ct)
        };
        let w = if is_curvature {
            curvature_sf(e.tenor as usize) * e.amt
        } else {
            e.amt * rw * cr
        };
        ws.push(w);
        crs.push(cr);
        sum_ws += w;
        sum_abs += libm::fabs(w);
    }

    let mut corr = vec![0.0f64; m * m];
    for i in 0..m {
        for j in 0..m {
            if i == j {
                corr[i * m + j] = 1.0;
            } else {
                let base = if entries[i].issuer == entries[j].issuer {
                    same_rho
                } else {
                    diff_rho
                };
                let r = if is_curvature {
                    base * base
                } else {
                    base * conc_ratio(crs[i], crs[j])
                };
                corr[i * m + j] = r;
            }
        }
    }
    let sq = if m <= 64 {
        m64_quadratic_form(6, 6, &ws, &corr)
    } else {
        simd_quad_form_local(&ws, &corr, m)
    };
    let kb = libm::sqrt(if sq > 0.0 { sq } else { 0.0 });
    (kb, clamp_sb(sum_ws, kb), sum_ws, sum_abs)
}

pub fn calc_credit_q_margin(records: &[CrifRecord], pc: ProductClass) -> RiskClassMargin {
    // Buckets 1..=12 at indices 0..12, Residual at index 12
    let mut delta_b: [Vec<CreditEntry>; NUM_CQ_BUCKETS + 1] = Default::default();
    let mut vega_b: [Vec<CreditEntry>; NUM_CQ_BUCKETS + 1] = Default::default();
    let mut base_corr_entries: SmallVec<[f64; 16]> = SmallVec::new();

    for r in records {
        if r.product_class != pc {
            continue;
        }
        let b_idx = if r.bucket == 0 || (r.bucket as usize) > NUM_CQ_BUCKETS {
            NUM_CQ_BUCKETS
        } else {
            (r.bucket as usize) - 1
        };
        match r.risk_type {
            RiskType::CreditQ => {
                delta_b[b_idx].push(CreditEntry {
                    issuer: r.qualifier_id,
                    tenor: r.tenor_idx,
                    amt: r.amount_usd,
                });
            }
            RiskType::CreditVol => {
                vega_b[b_idx].push(CreditEntry {
                    issuer: r.qualifier_id,
                    tenor: r.tenor_idx,
                    amt: r.amount_usd,
                });
            }
            RiskType::BaseCorr => {
                base_corr_entries.push(r.amount_usd * CQ_BASE_CORR_RW);
            }
            _ => {}
        }
    }

    // Delta across buckets 1..=12 + Residual
    let mut k_b = [0.0f64; NUM_CQ_BUCKETS];
    let mut s_b = [0.0f64; NUM_CQ_BUCKETS];
    for b in 0..NUM_CQ_BUCKETS {
        let ct = if b < 6 { CQ_DELTA_CT_IG } else { CQ_DELTA_CT_HY };
        let (kb, sb, _, _) = aggregate_credit_q_bucket(
            &delta_b[b],
            CQ_DELTA_RW[b],
            ct,
            CQ_INTRA_SAME_ISSUER,
            CQ_INTRA_DIFF_ISSUER,
            false,
        );
        k_b[b] = kb;
        s_b[b] = sb;
    }
    let (k_res, _, _, _) = aggregate_credit_q_bucket(
        &delta_b[NUM_CQ_BUCKETS],
        CQ_RESIDUAL_RW,
        CQ_DELTA_CT_HY,
        CQ_RESIDUAL_RHO,
        CQ_RESIDUAL_RHO,
        false,
    );

    let mut gamma_off = [0.0f64; NUM_CQ_BUCKETS * NUM_CQ_BUCKETS];
    let mut diag = 0.0f64;
    for i in 0..NUM_CQ_BUCKETS {
        diag += k_b[i] * k_b[i];
        for j in 0..NUM_CQ_BUCKETS {
            gamma_off[i * NUM_CQ_BUCKETS + j] = if i == j { 0.0 } else { CQ_GAMMA[i][j] };
        }
    }
    let cross = m64_quadratic_form(7, 7, &s_b, &gamma_off);
    let delta_im = libm::sqrt((diag + cross).max(0.0)) + k_res;

    // Vega & Curvature
    let mut vk_b = [0.0f64; NUM_CQ_BUCKETS];
    let mut vs_b = [0.0f64; NUM_CQ_BUCKETS];
    let mut ck_b = [0.0f64; NUM_CQ_BUCKETS];
    let mut cs_b = [0.0f64; NUM_CQ_BUCKETS];
    let mut sum_cvr = 0.0f64;
    let mut sum_abs_cvr = 0.0f64;

    for b in 0..NUM_CQ_BUCKETS {
        let (kb, sb, _, _) = aggregate_credit_q_bucket(
            &vega_b[b],
            CQ_VEGA_RW,
            CQ_VEGA_CT,
            CQ_INTRA_SAME_ISSUER,
            CQ_INTRA_DIFF_ISSUER,
            false,
        );
        vk_b[b] = kb;
        vs_b[b] = sb;

        let (ckb, csb, sc, sac) = aggregate_credit_q_bucket(
            &vega_b[b],
            1.0,
            CQ_VEGA_CT,
            CQ_INTRA_SAME_ISSUER,
            CQ_INTRA_DIFF_ISSUER,
            true,
        );
        ck_b[b] = ckb;
        cs_b[b] = csb;
        sum_cvr += sc;
        sum_abs_cvr += sac;
    }
    let (vk_res, _, _, _) = aggregate_credit_q_bucket(
        &vega_b[NUM_CQ_BUCKETS],
        CQ_VEGA_RW,
        CQ_VEGA_CT,
        CQ_RESIDUAL_RHO,
        CQ_RESIDUAL_RHO,
        false,
    );
    let (ck_res, _, sc_r, sac_r) = aggregate_credit_q_bucket(
        &vega_b[NUM_CQ_BUCKETS],
        1.0,
        CQ_VEGA_CT,
        CQ_RESIDUAL_RHO,
        CQ_RESIDUAL_RHO,
        true,
    );

    let mut vdiag = 0.0f64;
    let mut cdiag = 0.0f64;
    let mut gamma_sq = [0.0f64; NUM_CQ_BUCKETS * NUM_CQ_BUCKETS];
    for i in 0..NUM_CQ_BUCKETS {
        vdiag += vk_b[i] * vk_b[i];
        cdiag += ck_b[i] * ck_b[i];
        for j in 0..NUM_CQ_BUCKETS {
            let g = CQ_GAMMA[i][j];
            gamma_sq[i * NUM_CQ_BUCKETS + j] = if i == j { 0.0 } else { g * g };
        }
    }
    let vega_im = libm::sqrt((vdiag + m64_quadratic_form(8, 7, &vs_b, &gamma_off)).max(0.0)) + vk_res;

    let c_main = libm::sqrt((cdiag + m64_quadratic_form(9, 8, &cs_b, &gamma_sq)).max(0.0));
    let lam_main = curvature_lambda(sum_cvr, sum_abs_cvr);
    let curv_main = (sum_cvr + lam_main * c_main).max(0.0);
    let lam_res = curvature_lambda(sc_r, sac_r);
    let curv_res = (sc_r + lam_res * ck_res).max(0.0);

    // BaseCorr
    let bc_im = if base_corr_entries.is_empty() {
        0.0
    } else {
        let mut s2 = 0.0f64;
        let mut cross_bc = 0.0f64;
        for i in 0..base_corr_entries.len() {
            s2 += base_corr_entries[i] * base_corr_entries[i];
            for j in 0..base_corr_entries.len() {
                if i != j {
                    cross_bc += CQ_BASE_CORR_RHO * base_corr_entries[i] * base_corr_entries[j];
                }
            }
        }
        libm::sqrt((s2 + cross_bc).max(0.0))
    };

    RiskClassMargin {
        delta: delta_im,
        vega: vega_im,
        curvature: curv_main + curv_res,
        base_corr: bc_im,
    }
}

// =============================================================================
// 3. CREDIT NON-QUALIFYING (Delta + Vega + Curvature)
// =============================================================================
pub fn calc_credit_non_q_margin(records: &[CrifRecord], pc: ProductClass) -> RiskClassMargin {
    let mut db: [Vec<CreditEntry>; 3] = Default::default();
    let mut vb: [Vec<CreditEntry>; 3] = Default::default();

    for r in records {
        if r.product_class != pc {
            continue;
        }
        let idx = match r.bucket {
            1 => 0,
            2 => 1,
            _ => 2,
        };
        match r.risk_type {
            RiskType::CreditNonQ => db[idx].push(CreditEntry {
                issuer: r.qualifier_id,
                tenor: r.tenor_idx,
                amt: r.amount_usd,
            }),
            RiskType::CreditVolNonQ => vb[idx].push(CreditEntry {
                issuer: r.qualifier_id,
                tenor: r.tenor_idx,
                amt: r.amount_usd,
            }),
            _ => {}
        }
    }

    let (k0, s0, _, _) = aggregate_credit_q_bucket(&db[0], CNQ_DELTA_RW[0], CNQ_DELTA_CT[0], CNQ_INTRA_SAME, CNQ_INTRA_DIFF, false);
    let (k1, s1, _, _) = aggregate_credit_q_bucket(&db[1], CNQ_DELTA_RW[1], CNQ_DELTA_CT[1], CNQ_INTRA_SAME, CNQ_INTRA_DIFF, false);
    let (kr, _, _, _) = aggregate_credit_q_bucket(&db[2], CNQ_RESIDUAL_RW, CNQ_DELTA_CT[1], 0.50, 0.50, false);
    let delta_im = libm::sqrt((k0 * k0 + k1 * k1 + 2.0 * CNQ_GAMMA_12 * s0 * s1).max(0.0)) + kr;

    let (vk0, vs0, _, _) = aggregate_credit_q_bucket(&vb[0], CNQ_VEGA_RW, CNQ_VEGA_CT, CNQ_INTRA_SAME, CNQ_INTRA_DIFF, false);
    let (vk1, vs1, _, _) = aggregate_credit_q_bucket(&vb[1], CNQ_VEGA_RW, CNQ_VEGA_CT, CNQ_INTRA_SAME, CNQ_INTRA_DIFF, false);
    let (vkr, _, _, _) = aggregate_credit_q_bucket(&vb[2], CNQ_VEGA_RW, CNQ_VEGA_CT, 0.50, 0.50, false);
    let vega_im = libm::sqrt((vk0 * vk0 + vk1 * vk1 + 2.0 * CNQ_GAMMA_12 * vs0 * vs1).max(0.0)) + vkr;

    let (ck0, cs0, sc0, sac0) = aggregate_credit_q_bucket(&vb[0], 1.0, CNQ_VEGA_CT, CNQ_INTRA_SAME, CNQ_INTRA_DIFF, true);
    let (ck1, cs1, sc1, sac1) = aggregate_credit_q_bucket(&vb[1], 1.0, CNQ_VEGA_CT, CNQ_INTRA_SAME, CNQ_INTRA_DIFF, true);
    let (ckr, _, scr, sacr) = aggregate_credit_q_bucket(&vb[2], 1.0, CNQ_VEGA_CT, 0.50, 0.50, true);
    let c_tot = libm::sqrt((ck0 * ck0 + ck1 * ck1 + 2.0 * CNQ_GAMMA_12 * CNQ_GAMMA_12 * cs0 * cs1).max(0.0));
    let curv_main = ((sc0 + sc1) + curvature_lambda(sc0 + sc1, sac0 + sac1) * c_tot).max(0.0);
    let curv_res = (scr + curvature_lambda(scr, sacr) * ckr).max(0.0);

    RiskClassMargin {
        delta: delta_im,
        vega: vega_im,
        curvature: curv_main + curv_res,
        base_corr: 0.0,
    }
}

// =============================================================================
// 4. EQUITY (Delta + Vega + Curvature)
// =============================================================================
fn aggregate_single_factor_bucket(
    items: &[(u16, u8, f64)],
    rw: f64,
    ct: f64,
    rho: f64,
    is_curvature: bool,
) -> (f64, f64, f64, f64) {
    if items.is_empty() {
        return (0.0, 0.0, 0.0, 0.0);
    }
    // Net by qualifier first
    let mut netted: SmallVec<[(u16, u8, f64); 24]> = SmallVec::new();
    for &(q, t, amt) in items {
        if let Some(slot) = netted.iter_mut().find(|x| x.0 == q && (!is_curvature || x.1 == t)) {
            slot.2 += amt;
        } else {
            netted.push((q, t, amt));
        }
    }

    let m = netted.len();
    let mut ws = Vec::with_capacity(m);
    let mut crs = Vec::with_capacity(m);
    let mut sum_ws = 0.0f64;
    let mut sum_abs = 0.0f64;
    for &(_, t, amt) in &netted {
        let cr = if is_curvature {
            1.0
        } else {
            concentration_factor(libm::fabs(amt), ct)
        };
        let w = if is_curvature {
            curvature_sf(t as usize) * amt
        } else {
            amt * rw * cr
        };
        ws.push(w);
        crs.push(cr);
        sum_ws += w;
        sum_abs += libm::fabs(w);
    }

    let mut corr = vec![0.0f64; m * m];
    for i in 0..m {
        for j in 0..m {
            corr[i * m + j] = if i == j {
                1.0
            } else if is_curvature {
                rho * rho
            } else {
                rho * conc_ratio(crs[i], crs[j])
            };
        }
    }
    let sq = if m <= 64 {
        m64_quadratic_form(10, 9, &ws, &corr)
    } else {
        simd_quad_form_local(&ws, &corr, m)
    };
    let kb = libm::sqrt(if sq > 0.0 { sq } else { 0.0 });
    (kb, clamp_sb(sum_ws, kb), sum_ws, sum_abs)
}

pub fn calc_equity_margin(records: &[CrifRecord], pc: ProductClass) -> RiskClassMargin {
    let mut db: [Vec<(u16, u8, f64)>; NUM_EQ_BUCKETS + 1] = Default::default();
    let mut vb: [Vec<(u16, u8, f64)>; NUM_EQ_BUCKETS + 1] = Default::default();

    for r in records {
        if r.product_class != pc {
            continue;
        }
        let idx = if r.bucket == 0 || (r.bucket as usize) > NUM_EQ_BUCKETS {
            NUM_EQ_BUCKETS
        } else {
            (r.bucket as usize) - 1
        };
        match r.risk_type {
            RiskType::Equity => db[idx].push((r.qualifier_id, r.tenor_idx, r.amount_usd)),
            RiskType::EquityVol => vb[idx].push((r.qualifier_id, r.tenor_idx, r.amount_usd)),
            _ => {}
        }
    }

    let mut kb = [0.0f64; NUM_EQ_BUCKETS];
    let mut sb = [0.0f64; NUM_EQ_BUCKETS];
    let mut vkb = [0.0f64; NUM_EQ_BUCKETS];
    let mut vsb = [0.0f64; NUM_EQ_BUCKETS];
    let mut ckb = [0.0f64; NUM_EQ_BUCKETS];
    let mut csb = [0.0f64; NUM_EQ_BUCKETS];
    let mut sum_cvr = 0.0f64;
    let mut sum_abs_cvr = 0.0f64;

    for b in 0..NUM_EQ_BUCKETS {
        let (k, s, _, _) = aggregate_single_factor_bucket(
            &db[b],
            EQ_DELTA_RW[b] * 0.01,
            EQ_DELTA_CT[b],
            EQ_INTRA_RHO[b],
            false,
        );
        kb[b] = k;
        sb[b] = s;

        let vrw = if b == 11 { EQ_VEGA_RW_VOL_INDEX } else { EQ_VEGA_RW_STD };
        let (vk, vs, _, _) = aggregate_single_factor_bucket(
            &vb[b],
            vrw * EQ_HVR,
            EQ_VEGA_CT,
            EQ_INTRA_RHO[b],
            false,
        );
        vkb[b] = vk;
        vsb[b] = vs;

        let (ck, cs, sc, sac) = aggregate_single_factor_bucket(
            &vb[b],
            1.0,
            EQ_VEGA_CT,
            EQ_INTRA_RHO[b],
            true,
        );
        ckb[b] = ck;
        csb[b] = cs;
        sum_cvr += sc;
        sum_abs_cvr += sac;
    }

    let (k_res, _, _, _) = aggregate_single_factor_bucket(&db[NUM_EQ_BUCKETS], EQ_RESIDUAL_RW * 0.01, EQ_DELTA_CT[8], 0.0, false);
    let (vk_res, _, _, _) = aggregate_single_factor_bucket(&vb[NUM_EQ_BUCKETS], EQ_VEGA_RW_STD * EQ_HVR, EQ_VEGA_CT, 0.0, false);
    let (ck_res, _, sc_r, sac_r) = aggregate_single_factor_bucket(&vb[NUM_EQ_BUCKETS], 1.0, EQ_VEGA_CT, 0.0, true);

    let mut gamma_off = [0.0f64; NUM_EQ_BUCKETS * NUM_EQ_BUCKETS];
    let mut gamma_sq = [0.0f64; NUM_EQ_BUCKETS * NUM_EQ_BUCKETS];
    let mut diag = 0.0f64;
    let mut vdiag = 0.0f64;
    let mut cdiag = 0.0f64;
    for i in 0..NUM_EQ_BUCKETS {
        diag += kb[i] * kb[i];
        vdiag += vkb[i] * vkb[i];
        cdiag += ckb[i] * ckb[i];
        for j in 0..NUM_EQ_BUCKETS {
            let g = EQ_GAMMA[i][j];
            gamma_off[i * NUM_EQ_BUCKETS + j] = if i == j { 0.0 } else { g };
            gamma_sq[i * NUM_EQ_BUCKETS + j] = if i == j { 0.0 } else { g * g };
        }
    }
    let delta_im = libm::sqrt((diag + m64_quadratic_form(11, 10, &sb, &gamma_off)).max(0.0)) + k_res;
    let vega_im = libm::sqrt((vdiag + m64_quadratic_form(12, 10, &vsb, &gamma_off)).max(0.0)) + vk_res;
    let c_main = libm::sqrt((cdiag + m64_quadratic_form(13, 11, &csb, &gamma_sq)).max(0.0));
    let curv_im = (sum_cvr + curvature_lambda(sum_cvr, sum_abs_cvr) * c_main).max(0.0)
        + (sc_r + curvature_lambda(sc_r, sac_r) * ck_res).max(0.0);

    RiskClassMargin {
        delta: delta_im,
        vega: vega_im,
        curvature: curv_im,
        base_corr: 0.0,
    }
}

// =============================================================================
// 5. COMMODITY (17 Buckets: Delta + Vega + Curvature)
// =============================================================================
pub fn calc_commodity_margin(records: &[CrifRecord], pc: ProductClass) -> RiskClassMargin {
    let mut db: [Vec<(u16, u8, f64)>; NUM_CM_BUCKETS] = Default::default();
    let mut vb: [Vec<(u16, u8, f64)>; NUM_CM_BUCKETS] = Default::default();

    for r in records {
        if r.product_class != pc {
            continue;
        }
        let idx = if r.bucket == 0 {
            0
        } else {
            ((r.bucket as usize) - 1).min(NUM_CM_BUCKETS - 1)
        };
        match r.risk_type {
            RiskType::Commodity => db[idx].push((r.qualifier_id, r.tenor_idx, r.amount_usd)),
            RiskType::CommodityVol => vb[idx].push((r.qualifier_id, r.tenor_idx, r.amount_usd)),
            _ => {}
        }
    }

    let mut kb = [0.0f64; NUM_CM_BUCKETS];
    let mut sb = [0.0f64; NUM_CM_BUCKETS];
    let mut vkb = [0.0f64; NUM_CM_BUCKETS];
    let mut vsb = [0.0f64; NUM_CM_BUCKETS];
    let mut ckb = [0.0f64; NUM_CM_BUCKETS];
    let mut csb = [0.0f64; NUM_CM_BUCKETS];
    let mut sum_cvr = 0.0f64;
    let mut sum_abs_cvr = 0.0f64;

    for b in 0..NUM_CM_BUCKETS {
        let (k, s, _, _) = aggregate_single_factor_bucket(
            &db[b],
            CM_DELTA_RW[b] * 0.01,
            CM_DELTA_CT[b],
            CM_INTRA_RHO[b],
            false,
        );
        kb[b] = k;
        sb[b] = s;

        let (vk, vs, _, _) = aggregate_single_factor_bucket(
            &vb[b],
            CM_VEGA_RW * CM_HVR,
            CM_VEGA_CT,
            CM_INTRA_RHO[b],
            false,
        );
        vkb[b] = vk;
        vsb[b] = vs;

        let (ck, cs, sc, sac) = aggregate_single_factor_bucket(
            &vb[b],
            1.0,
            CM_VEGA_CT,
            CM_INTRA_RHO[b],
            true,
        );
        ckb[b] = ck;
        csb[b] = cs;
        sum_cvr += sc;
        sum_abs_cvr += sac;
    }

    let mut gamma_off = [0.0f64; NUM_CM_BUCKETS * NUM_CM_BUCKETS];
    let mut gamma_sq = [0.0f64; NUM_CM_BUCKETS * NUM_CM_BUCKETS];
    let mut diag = 0.0f64;
    let mut vdiag = 0.0f64;
    let mut cdiag = 0.0f64;
    for i in 0..NUM_CM_BUCKETS {
        diag += kb[i] * kb[i];
        vdiag += vkb[i] * vkb[i];
        cdiag += ckb[i] * ckb[i];
        for j in 0..NUM_CM_BUCKETS {
            let g = cm_gamma(i, j);
            gamma_off[i * NUM_CM_BUCKETS + j] = if i == j { 0.0 } else { g };
            gamma_sq[i * NUM_CM_BUCKETS + j] = if i == j { 0.0 } else { g * g };
        }
    }
    let delta_im = libm::sqrt((diag + m64_quadratic_form(14, 12, &sb, &gamma_off)).max(0.0));
    let vega_im = libm::sqrt((vdiag + m64_quadratic_form(15, 12, &vsb, &gamma_off)).max(0.0));
    let c_main = libm::sqrt((cdiag + m64_quadratic_form(14, 13, &csb, &gamma_sq)).max(0.0));
    let curv_im = (sum_cvr + curvature_lambda(sum_cvr, sum_abs_cvr) * c_main).max(0.0);

    RiskClassMargin {
        delta: delta_im,
        vega: vega_im,
        curvature: curv_im,
        base_corr: 0.0,
    }
}

// =============================================================================
// 6. FOREIGN EXCHANGE (Delta + Vega + Curvature)
// =============================================================================
pub fn calc_fx_margin(records: &[CrifRecord], pc: ProductClass) -> RiskClassMargin {
    const MAX_CCY: usize = 10;
    let mut fx_delta = [0.0f64; MAX_CCY];
    let mut fx_vol: Vec<(u16, u8, f64)> = Vec::new();

    for r in records {
        if r.product_class != pc {
            continue;
        }
        let c = (r.qualifier_id as usize).min(MAX_CCY - 1);
        match r.risk_type {
            RiskType::FX => fx_delta[c] += r.amount_usd,
            RiskType::FXVol => fx_vol.push((r.qualifier_id, r.tenor_idx, r.amount_usd)),
            _ => {}
        }
    }

    // FX Delta
    let mut ws: SmallVec<[f64; MAX_CCY]> = SmallVec::new();
    let mut crs: SmallVec<[f64; MAX_CCY]> = SmallVec::new();
    for c in 1..MAX_CCY {
        if fx_delta[c] == 0.0 {
            continue;
        }
        let (rw, ct) = if c <= 6 {
            (FX_DELTA_RW_REGULAR * 0.01, FX_DELTA_CT_CAT1)
        } else if c <= 8 {
            (FX_DELTA_RW_HIGH_VOL * 0.01, FX_DELTA_CT_CAT2)
        } else {
            (FX_DELTA_RW_HIGH_HIGH * 0.01, FX_DELTA_CT_CAT3)
        };
        let cr = concentration_factor(libm::fabs(fx_delta[c]), ct);
        ws.push(fx_delta[c] * rw * cr);
        crs.push(cr);
    }

    let delta_im = if ws.is_empty() {
        0.0
    } else {
        let m = ws.len();
        let mut corr = vec![0.0f64; m * m];
        for i in 0..m {
            for j in 0..m {
                corr[i * m + j] = if i == j {
                    1.0
                } else {
                    FX_CROSS_CCY_RHO * conc_ratio(crs[i], crs[j])
                };
            }
        }
        libm::sqrt(m64_quadratic_form(0, 0, &ws, &corr).max(0.0))
    };

    // FX Vega & Curvature
    let (vega_im, _, _, _) =
        aggregate_single_factor_bucket(&fx_vol, FX_VEGA_RW * FX_HVR, FX_VEGA_CT, FX_CROSS_CCY_RHO, false);
    let (ck, _, sc, sac) =
        aggregate_single_factor_bucket(&fx_vol, 1.0, FX_VEGA_CT, FX_CROSS_CCY_RHO, true);
    let curv_im = (sc + curvature_lambda(sc, sac) * ck).max(0.0);

    RiskClassMargin {
        delta: delta_im,
        vega: vega_im,
        curvature: curv_im,
        base_corr: 0.0,
    }
}
