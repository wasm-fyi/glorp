///|
/// Basel III FRTB Standardized Approach (MAR20-MAR23) Core Types & Regulatory Tables.
/// Actively leverages WasmGC structs/arrays, typed function references (correlation
/// kernels & scenario transforms), multivalue tuple returns, and nontrapping fp-to-int.

///|
#derive(Eq)
pub(all) enum RiskClass {
  GIRR
  CSRNonSec
  CSRSecNonCTP
  CSRSecCTP
  Equity
  Commodity
  FX
}

///|
pub fn RiskClass::index(self : RiskClass) -> Int {
  match self {
    GIRR => 0
    CSRNonSec => 1
    CSRSecNonCTP => 2
    CSRSecCTP => 3
    Equity => 4
    Commodity => 5
    FX => 6
  }
}

///|
pub fn all_risk_classes() -> FixedArray[RiskClass] {
  [
    RiskClass::GIRR,
    RiskClass::CSRNonSec,
    RiskClass::CSRSecNonCTP,
    RiskClass::CSRSecCTP,
    RiskClass::Equity,
    RiskClass::Commodity,
    RiskClass::FX,
  ]
}

///|
#derive(Eq)
pub(all) enum CorrScenario {
  Low
  Medium
  High
}

///|
#derive(Eq)
pub(all) enum DrcBucket {
  Corporates
  Sovereigns
  LocalGovMuni
}

///|
#derive(Eq)
pub(all) enum Seniority {
  Covered      // LGD 25%
  Senior       // LGD 75%
  Subordinated // LGD 100%
  EquityPos    // LGD 100%
}

///|
pub fn Seniority::rank(self : Seniority) -> Int {
  match self {
    Covered => 3
    Senior => 2
    Subordinated => 1
    EquityPos => 0
  }
}

///|
pub fn Seniority::lgd(self : Seniority) -> Double {
  match self {
    Covered => 0.25
    Senior => 0.75
    Subordinated => 1.0
    EquityPos => 1.0
  }
}

///|
/// Single risk-factor sensitivity record for Delta, Vega, and Curvature.
pub(all) struct Sensitivity {
  risk_class : RiskClass
  bucket : Int
  factor_id : Int      // issuer / currency-pair / commodity-grade / curve ID
  tenor_idx : Int      // vertex index (GIRR 0..9, CSR 0..4, Vega 0..4)
  sub_type : Int       // 0=curve/spot/bond, 1=inflation/cds/repo, 2=xc_basis/location
  delta : Double       // raw delta sensitivity s_k
  vega : Double        // raw vega sensitivity (vol * dv/dvol)
  cvr_up_pnl : Double  // V(x_k + RW) - V(x_k)
  cvr_dn_pnl : Double  // V(x_k - RW) - V(x_k)
  opt_maturity_idx : Int // vega option maturity vertex 0..4
}

///|
/// Jump-to-Default (JTD) position for MAR22 Default Risk Charge.
pub(all) struct JtdPosition {
  drc_bucket : DrcBucket
  obligor_id : Int
  rating_idx : Int     // 0=AAA, 1=AA, 2=A, 3=BBB, 4=BB, 5=B, 6=CCC, 7=Unrated, 8=Defaulted
  seniority : Seniority
  notional : Double    // signed: >0 long credit risk, <0 short credit risk
  pnl : Double         // cumulative mark-to-market P&L
  maturity : Double    // remaining maturity in years
  is_cash_equity : Bool
  is_sec_non_ctp : Bool
  is_sec_ctp : Bool
  tranche_bucket : Int
}

///|
/// Residual Risk Add-On (MAR23) instrument record.
pub(all) struct RraoPosition {
  notional : Double
  is_exotic : Bool // true => 1.0% RW, false => 0.1% RW
}

///|
/// Desk trading portfolio containing sensitivities, JTD exposures, and RRAO records.
pub(all) struct TradingPortfolio {
  desk_id : Int
  sensitivities : Array[Sensitivity]
  jtd_positions : Array[JtdPosition]
  rrao_positions : Array[RraoPosition]
}

///|
/// Typed function-reference descriptor for a risk class's regulatory calibration.
/// Exercises Wasm 3.0 `typed-function-references` via first-class closures in GC structs.
pub(all) struct RiskClassKernel {
  risk_class : RiskClass
  delta_rw : (Int, Int, Int) -> Double
  vega_rw : (Int) -> Double
  intra_corr : (Sensitivity, Sensitivity) -> Double
  inter_corr : (Int, Int) -> Double
  vega_intra_corr : (Sensitivity, Sensitivity) -> Double
}

///|
/// GIRR regulatory vertices in years (MAR21.42)
pub fn girr_tenor_years(idx : Int) -> Double {
  match idx {
    0 => 0.25
    1 => 0.5
    2 => 1.0
    3 => 2.0
    4 => 3.0
    5 => 5.0
    6 => 10.0
    7 => 15.0
    8 => 20.0
    _ => 30.0
  }
}

///|
/// GIRR Delta risk weights (MAR21.41, in decimal; divided by sqrt(2) for liquid currencies)
pub fn girr_delta_rw(bucket : Int, tenor_idx : Int, sub_type : Int) -> Double {
  let base = if sub_type == 1 {
    0.016 // inflation RW = 1.6%
  } else if sub_type == 2 {
    0.016 // cross-currency basis RW = 1.6%
  } else {
    match tenor_idx {
      0 => 0.017
      1 => 0.017
      2 => 0.016
      3 => 0.013
      4 => 0.012
      5 => 0.011
      6 => 0.011
      7 => 0.011
      8 => 0.011
      _ => 0.011
    }
  }
  // Buckets 0..6 are major liquid currencies (USD, EUR, GBP, JPY, AUD, CAD, SEK)
  if bucket < 7 {
    base / 1.4142135623730951
  } else {
    base
  }
}

///|
/// CSR Non-Securitisation Delta risk weights by bucket 1..16 (MAR21.53)
pub fn csr_nonsec_delta_rw(bucket : Int, _tenor_idx : Int, _sub_type : Int) -> Double {
  match bucket {
    0 => 0.005  // IG sovereigns
    1 => 0.010  // IG local gov / muni
    2 => 0.050  // IG financials
    3 => 0.030  // IG basic materials / energy / industrials
    4 => 0.030  // IG consumer goods
    5 => 0.020  // IG tech / telecom
    6 => 0.015  // IG health / utilities
    7 => 0.025  // IG covered bonds
    8 => 0.020  // HY sovereigns
    9 => 0.040  // HY local gov
    10 => 0.120 // HY financials
    11 => 0.070 // HY industrials / energy
    12 => 0.085 // HY consumer
    13 => 0.055 // HY tech / telecom
    14 => 0.050 // HY health / utilities
    _ => 0.050  // Other sector
  }
}

///|
/// CSR Securitisation Non-CTP Delta risk weights (MAR21.68)
pub fn csr_sec_nonctp_delta_rw(bucket : Int, _tenor_idx : Int, _sub_type : Int) -> Double {
  if bucket < 8 {
    // Senior IG tranches (RMBS, CMBS, Auto ABS, CLO, Student, Credit Card)
    0.009 + bucket.to_double() * 0.0025
  } else if bucket < 16 {
    // Non-senior IG tranches
    0.01125 + (bucket - 8).to_double() * 0.0035
  } else {
    // HY & unrated tranches
    0.025 + (bucket - 16).to_double() * 0.0045
  }
}

///|
/// CSR Securitisation CTP Delta risk weights (MAR21.59)
pub fn csr_sec_ctp_delta_rw(bucket : Int, _tenor_idx : Int, _sub_type : Int) -> Double {
  match bucket % 8 {
    0 => 0.040
    1 => 0.040
    2 => 0.080
    3 => 0.050
    4 => 0.040
    5 => 0.030
    6 => 0.020
    _ => 0.060
  }
}

///|
/// Equity Delta risk weights across 13 Basel III buckets (MAR21.77)
pub fn equity_delta_rw(bucket : Int, _tenor_idx : Int, sub_type : Int) -> Double {
  let spot_rw = match bucket {
    0 => 0.55  // Large cap EM consumer/services
    1 => 0.60  // Large cap EM telecom/industrials
    2 => 0.45  // Large cap EM basic materials/energy
    3 => 0.55  // Large cap EM financials/tech
    4 => 0.30  // Large cap DM consumer/services
    5 => 0.35  // Large cap DM telecom/industrials
    6 => 0.40  // Large cap DM basic materials/energy
    7 => 0.50  // Large cap DM financials/tech
    8 => 0.70  // Small cap EM
    9 => 0.50  // Small cap DM
    10 => 0.70 // Other sector
    11 => 0.15 // Large cap broad indices
    _ => 0.25  // Other indices
  }
  if sub_type == 1 {
    spot_rw * 0.01 // repo rate RW = 1% of spot RW
  } else {
    spot_rw
  }
}

///|
/// Commodity Delta risk weights across 11 Basel III buckets (MAR21.82)
pub fn commodity_delta_rw(bucket : Int, _tenor_idx : Int, _sub_type : Int) -> Double {
  match bucket {
    0 => 0.30 // Energy - solid combustibles
    1 => 0.35 // Energy - liquid combustibles (crude/refined)
    2 => 0.60 // Energy - electricity & carbon trading
    3 => 0.80 // Freight
    4 => 0.40 // Metals - non-precious
    5 => 0.45 // Gaseous combustibles (natgas)
    6 => 0.20 // Precious metals (gold/silver)
    7 => 0.35 // Grains & oilseed
    8 => 0.25 // Livestock & dairy
    9 => 0.35 // Softs & other agriculturals
    _ => 0.50 // Other commodities
  }
}

///|
/// FX Delta risk weights (MAR21.88: 15%, divided by sqrt(2) for selected liquid pairs)
pub fn fx_delta_rw(bucket : Int, _tenor_idx : Int, _sub_type : Int) -> Double {
  if bucket < 8 {
    0.15 / 1.4142135623730951
  } else {
    0.15
  }
}

///|
/// Vega risk weights per risk class (MAR21.92: RW_k = min(RW_sigma * sqrt(LH / 10), 1.0))
pub fn vega_rw_for_lh(lh_days : Double) -> Double {
  let rw = 0.55 * (lh_days / 10.0).sqrt()
  if rw > 1.0 { 1.0 } else { rw }
}

///|
/// Vega option maturity in years (0.5Y, 1Y, 3Y, 5Y, 10Y)
pub fn vega_opt_maturity(idx : Int) -> Double {
  match idx {
    0 => 0.5
    1 => 1.0
    2 => 3.0
    3 => 5.0
    _ => 10.0
  }
}

///|
/// Basel III MAR21.6 correlation scenario transform returning (low, med, high) via multivalue.
pub fn scenario_scale_corr(rho : Double, scen : CorrScenario) -> Double {
  match scen {
    Medium => rho
    High => {
      let v = 1.25 * rho
      if v > 1.0 { 1.0 } else { v }
    }
    Low => {
      let a = 2.0 * rho - 1.0
      let b = 0.75 * rho
      if a > b { a } else { b }
    }
  }
}

///|
/// Build typed-function-reference kernel for a given Basel III FRTB risk class.
pub fn make_risk_kernel(rc : RiskClass) -> RiskClassKernel {
  match rc {
    GIRR =>
      {
        risk_class: GIRR,
        delta_rw: girr_delta_rw,
        vega_rw: fn(_b : Int) -> Double { vega_rw_for_lh(60.0) },
        intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          if a.sub_type == 2 || b.sub_type == 2 {
            // Cross-currency basis vs anything else = 0.0
            if a.sub_type == 2 && b.sub_type == 2 { 1.0 } else { 0.0 }
          } else if a.sub_type == 1 || b.sub_type == 1 {
            if a.sub_type == 1 && b.sub_type == 1 { 1.0 } else { 0.40 }
          } else {
            let ta = girr_tenor_years(a.tenor_idx)
            let tb = girr_tenor_years(b.tenor_idx)
            let tmin = if ta < tb { ta } else { tb }
            let diff = (ta - tb).abs()
            let tenor_rho = @math.exp(-0.03 * diff / tmin)
            let clamped = if tenor_rho < 0.40 { 0.40 } else { tenor_rho }
            let curve_rho = if a.factor_id == b.factor_id { 1.0 } else { 0.999 }
            clamped * curve_rho
          }
        },
        inter_corr: fn(_b1 : Int, _b2 : Int) -> Double { 0.50 },
        vega_intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          let ma = vega_opt_maturity(a.opt_maturity_idx)
          let mb = vega_opt_maturity(b.opt_maturity_idx)
          let mmin = if ma < mb { ma } else { mb }
          let rho_opt = @math.exp(-0.01 * (ma - mb).abs() / mmin)
          let ta = girr_tenor_years(a.tenor_idx)
          let tb = girr_tenor_years(b.tenor_idx)
          let tmin = if ta < tb { ta } else { tb }
          let rho_und = @math.exp(-0.01 * (ta - tb).abs() / tmin)
          let r = rho_opt * rho_und
          if r > 1.0 { 1.0 } else { r }
        },
      }
    CSRNonSec =>
      {
        risk_class: CSRNonSec,
        delta_rw: csr_nonsec_delta_rw,
        vega_rw: fn(_b : Int) -> Double { vega_rw_for_lh(120.0) },
        intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          let r_name = if a.factor_id == b.factor_id { 1.0 } else { 0.35 }
          let r_tenor = if a.tenor_idx == b.tenor_idx { 1.0 } else { 0.65 }
          let r_basis = if a.sub_type == b.sub_type { 1.0 } else { 0.999 }
          r_name * r_tenor * r_basis
        },
        inter_corr: fn(b1 : Int, b2 : Int) -> Double {
          // MAR21.56: gamma_rating (0.50 across IG/HY) * gamma_sector
          let ig1 = b1 < 8
          let ig2 = b2 < 8
          let g_rating = if ig1 == ig2 { 1.0 } else { 0.50 }
          let s1 = b1 % 8
          let s2 = b2 % 8
          let g_sector = if s1 == s2 {
            1.0
          } else if (s1 <= 1 && s2 <= 1) {
            0.75
          } else if (s1 >= 2 && s2 >= 2) {
            0.40
          } else {
            0.25
          }
          g_rating * g_sector
        },
        vega_intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          let r_name = if a.factor_id == b.factor_id { 1.0 } else { 0.35 }
          let ma = vega_opt_maturity(a.opt_maturity_idx)
          let mb = vega_opt_maturity(b.opt_maturity_idx)
          let mmin = if ma < mb { ma } else { mb }
          r_name * @math.exp(-0.01 * (ma - mb).abs() / mmin)
        },
      }
    CSRSecNonCTP =>
      {
        risk_class: CSRSecNonCTP,
        delta_rw: csr_sec_nonctp_delta_rw,
        vega_rw: fn(_b : Int) -> Double { vega_rw_for_lh(120.0) },
        intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          let r_tranche = if a.factor_id == b.factor_id { 1.0 } else { 0.40 }
          let r_tenor = if a.tenor_idx == b.tenor_idx { 1.0 } else { 0.80 }
          let r_basis = if a.sub_type == b.sub_type { 1.0 } else { 0.999 }
          r_tranche * r_tenor * r_basis
        },
        inter_corr: fn(_b1 : Int, _b2 : Int) -> Double { 0.0 }, // MAR21.71: 0% inter-bucket
        vega_intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          let r_tranche = if a.factor_id == b.factor_id { 1.0 } else { 0.40 }
          let ma = vega_opt_maturity(a.opt_maturity_idx)
          let mb = vega_opt_maturity(b.opt_maturity_idx)
          let mmin = if ma < mb { ma } else { mb }
          r_tranche * @math.exp(-0.01 * (ma - mb).abs() / mmin)
        },
      }
    CSRSecCTP =>
      {
        risk_class: CSRSecCTP,
        delta_rw: csr_sec_ctp_delta_rw,
        vega_rw: fn(_b : Int) -> Double { vega_rw_for_lh(120.0) },
        intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          let r_name = if a.factor_id == b.factor_id { 1.0 } else { 0.35 }
          let r_tenor = if a.tenor_idx == b.tenor_idx { 1.0 } else { 0.65 }
          let r_basis = if a.sub_type == b.sub_type { 1.0 } else { 0.999 }
          r_name * r_tenor * r_basis
        },
        inter_corr: fn(b1 : Int, b2 : Int) -> Double {
          let same_tier = (b1 < 8) == (b2 < 8)
          if same_tier { 0.45 } else { 0.25 }
        },
        vega_intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          let r_name = if a.factor_id == b.factor_id { 1.0 } else { 0.35 }
          let ma = vega_opt_maturity(a.opt_maturity_idx)
          let mb = vega_opt_maturity(b.opt_maturity_idx)
          let mmin = if ma < mb { ma } else { mb }
          r_name * @math.exp(-0.01 * (ma - mb).abs() / mmin)
        },
      }
    Equity =>
      {
        risk_class: Equity,
        delta_rw: equity_delta_rw,
        vega_rw: fn(b : Int) -> Double {
          if b < 8 || b >= 11 { vega_rw_for_lh(20.0) } else { vega_rw_for_lh(60.0) }
        },
        intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          let base = if a.bucket <= 3 {
            0.15
          } else if a.bucket <= 7 {
            0.25
          } else if a.bucket == 8 {
            0.075
          } else if a.bucket == 9 {
            0.125
          } else if a.bucket == 11 || a.bucket == 12 {
            0.80
          } else {
            0.0 // bucket 10 other sector
          }
          if a.factor_id == b.factor_id {
            if a.sub_type == b.sub_type { 1.0 } else { 0.999 }
          } else if a.sub_type == b.sub_type {
            base
          } else {
            base * 0.999
          }
        },
        inter_corr: fn(b1 : Int, b2 : Int) -> Double {
          if b1 == 10 || b2 == 10 {
            0.0
          } else if (b1 == 11 && b2 == 12) || (b1 == 12 && b2 == 11) {
            0.75
          } else if b1 >= 11 || b2 >= 11 {
            0.45
          } else {
            0.15
          }
        },
        vega_intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          let base = if a.factor_id == b.factor_id { 1.0 } else { 0.25 }
          let ma = vega_opt_maturity(a.opt_maturity_idx)
          let mb = vega_opt_maturity(b.opt_maturity_idx)
          let mmin = if ma < mb { ma } else { mb }
          base * @math.exp(-0.01 * (ma - mb).abs() / mmin)
        },
      }
    Commodity =>
      {
        risk_class: Commodity,
        delta_rw: commodity_delta_rw,
        vega_rw: fn(_b : Int) -> Double { vega_rw_for_lh(120.0) },
        intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          let r_cty = if a.factor_id == b.factor_id {
            1.0
          } else {
            match a.bucket {
              0 => 0.55
              1 => 0.95
              2 => 0.40
              3 => 0.80
              4 => 0.60
              5 => 0.65
              6 => 0.55
              7 => 0.45
              8 => 0.15
              9 => 0.40
              _ => 0.15
            }
          }
          let r_tenor = if a.tenor_idx == b.tenor_idx { 1.0 } else { 0.99 }
          let r_basis = if a.sub_type == b.sub_type { 1.0 } else { 0.999 }
          r_cty * r_tenor * r_basis
        },
        inter_corr: fn(b1 : Int, b2 : Int) -> Double {
          if b1 == 10 || b2 == 10 { 0.0 } else { 0.20 }
        },
        vega_intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          let r_cty = if a.factor_id == b.factor_id { 1.0 } else { 0.55 }
          let ma = vega_opt_maturity(a.opt_maturity_idx)
          let mb = vega_opt_maturity(b.opt_maturity_idx)
          let mmin = if ma < mb { ma } else { mb }
          r_cty * @math.exp(-0.01 * (ma - mb).abs() / mmin)
        },
      }
    FX =>
      {
        risk_class: FX,
        delta_rw: fx_delta_rw,
        vega_rw: fn(_b : Int) -> Double { vega_rw_for_lh(40.0) },
        intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          if a.factor_id == b.factor_id { 1.0 } else { 0.60 }
        },
        inter_corr: fn(_b1 : Int, _b2 : Int) -> Double { 0.60 },
        vega_intra_corr: fn(a : Sensitivity, b : Sensitivity) -> Double {
          let ma = vega_opt_maturity(a.opt_maturity_idx)
          let mb = vega_opt_maturity(b.opt_maturity_idx)
          let mmin = if ma < mb { ma } else { mb }
          @math.exp(-0.01 * (ma - mb).abs() / mmin)
        },
      }
  }
}

///|
/// Basel III MAR22.24 Default Risk Weights by credit rating bucket.
pub fn drc_rating_rw(rating_idx : Int) -> Double {
  match rating_idx {
    0 => 0.005  // AAA
    1 => 0.020  // AA
    2 => 0.030  // A
    3 => 0.060  // BBB
    4 => 0.150  // BB
    5 => 0.300  // B
    6 => 0.500  // CCC
    7 => 0.150  // Unrated
    _ => 1.000  // Defaulted
  }
}
