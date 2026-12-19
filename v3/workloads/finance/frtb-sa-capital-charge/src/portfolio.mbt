///|
/// Deterministic Multi-Desk Trading Book Generator for Basel III FRTB SA.
/// Produces realistic Delta, Vega, Curvature (+/- shock P&L), JTD, and RRAO
/// exposures across all 7 FRTB risk classes and 5 institutional trading desks.

///|
pub(all) struct Rng {
  mut state : UInt64
}

///|
pub fn Rng::new(seed : UInt64) -> Rng {
  { state: seed }
}

///|
pub fn Rng::next_u64(self : Rng) -> UInt64 {
  self.state = self.state + 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

///|
/// Uniform [0, 1)
pub fn Rng::next_f64(self : Rng) -> Double {
  let u = self.next_u64() >> 11
  u.to_double() * (1.0 / 9007199254740992.0)
}

///|
/// Signed uniform [-1, 1)
pub fn Rng::next_signed(self : Rng) -> Double {
  self.next_f64() * 2.0 - 1.0
}

///|
pub fn Rng::next_int(self : Rng, bound : Int) -> Int {
  (self.next_u64() % bound.to_uint64()).to_int()
}

///|
/// Approximate Gaussian via Bates/Irwin-Hall sum of 6 uniforms (fast, bit-exact)
pub fn Rng::next_gauss(self : Rng) -> Double {
  let s = self.next_f64() + self.next_f64() + self.next_f64() +
    self.next_f64() + self.next_f64() + self.next_f64()
  (s - 3.0) * 1.4142135623730951
}

///|
/// Stress shift parameters applied to a desk portfolio for scenario analysis.
pub(all) struct MarketStress {
  rate_mult : Double
  credit_mult : Double
  eq_mult : Double
  vol_mult : Double
  gamma_mult : Double
  jtd_mult : Double
}

///|
fn make_cvr_pnls(
  delta : Double,
  gamma_scale : Double,
  rw : Double,
  skew : Double,
) -> (Double, Double) {
  // Taylor expansion with asymmetric skewness/convexity:
  // V(x + rw) - V(x) = delta * rw + 0.5 * gamma * rw^2 * (1 + skew)
  // V(x - rw) - V(x) = -delta * rw + 0.5 * gamma * rw^2 * (1 - skew)
  let lin = delta * rw
  let quad = 0.5 * gamma_scale * rw * rw
  let up = lin + quad * (1.0 + skew)
  let dn = -lin + quad * (1.0 - skew)
  (up, dn)
}

///|
/// Synthesize a rich institutional desk trading book spanning all 7 FRTB risk classes.
pub fn generate_desk_portfolio(
  desk_id : Int,
  stress : MarketStress,
) -> TradingPortfolio {
  let rng = Rng::new(0xF87B_2026_0001UL ^ (desk_id.to_uint64() * 0x9E3779B97F4A7C15UL))
  let sens : Array[Sensitivity] = []
  let jtds : Array[JtdPosition] = []
  let rraos : Array[RraoPosition] = []

  // Desk specialization multipliers so each desk has distinct risk dominance
  let girr_w = if desk_id == 0 { 2.4 } else { 0.85 }
  let csr_w = if desk_id == 1 || desk_id == 4 { 2.2 } else { 0.70 }
  let eq_w = if desk_id == 2 { 2.5 } else { 0.65 }
  let cty_fx_w = if desk_id == 3 { 2.3 } else { 0.75 }

  // 1. GIRR: 9 currencies x multiple tenors, curves, inflation & xc-basis
  let n_girr = 128
  for i = 0; i < n_girr; i = i + 1 {
    let bucket = rng.next_int(9)
    let tenor = rng.next_int(10)
    let sub_type = if i % 11 == 0 { 1 } else if i % 13 == 0 { 2 } else { 0 }
    let factor_id = bucket * 4 + rng.next_int(3)
    let rw = girr_delta_rw(bucket, tenor, sub_type)
    let delta = rng.next_gauss() * 14_500_000.0 * girr_w * stress.rate_mult
    let vega = if i % 3 == 0 {
      rng.next_gauss() * 420_000.0 * girr_w * stress.vol_mult
    } else {
      0.0
    }
    let gamma_s = rng.next_gauss() * 220_000_000.0 * girr_w * stress.gamma_mult
    let (up, dn) = make_cvr_pnls(delta, gamma_s, rw, 0.12 * rng.next_signed())
    sens.push({
      risk_class: RiskClass::GIRR,
      bucket,
      factor_id,
      tenor_idx: tenor,
      sub_type,
      delta,
      vega,
      cvr_up_pnl: up,
      cvr_dn_pnl: dn,
      opt_maturity_idx: rng.next_int(5),
    })
  }

  // 2. CSR Non-Securitisation: 16 IG/HY sector buckets, bonds + CDS across 5 tenors
  let n_csr = 112
  for i = 0; i < n_csr; i = i + 1 {
    let bucket = rng.next_int(16)
    let tenor = rng.next_int(5)
    let sub_type = i % 2 // 0=bond, 1=CDS
    let factor_id = bucket * 8 + rng.next_int(6)
    let rw = csr_nonsec_delta_rw(bucket, tenor, sub_type)
    let delta = rng.next_gauss() * 4_200_000.0 * csr_w * stress.credit_mult
    let vega = if i % 4 == 0 {
      rng.next_gauss() * 185_000.0 * csr_w * stress.vol_mult
    } else {
      0.0
    }
    let gamma_s = rng.next_gauss() * 32_000_000.0 * csr_w * stress.gamma_mult
    let (up, dn) = make_cvr_pnls(delta, gamma_s, rw, -0.18 * rng.next_f64())
    sens.push({
      risk_class: RiskClass::CSRNonSec,
      bucket,
      factor_id,
      tenor_idx: tenor,
      sub_type,
      delta,
      vega,
      cvr_up_pnl: up,
      cvr_dn_pnl: dn,
      opt_maturity_idx: rng.next_int(5),
    })
  }

  // 3. CSR Securitisation Non-CTP (ABS/RMBS/CLO tranches)
  let n_sec_nonctp = 64
  for i = 0; i < n_sec_nonctp; i = i + 1 {
    let bucket = rng.next_int(20)
    let tenor = rng.next_int(5)
    let sub_type = i % 2
    let factor_id = bucket * 5 + rng.next_int(4)
    let rw = csr_sec_nonctp_delta_rw(bucket, tenor, sub_type)
    let delta = rng.next_gauss() * 2_400_000.0 * csr_w * stress.credit_mult
    let vega = if i % 5 == 0 {
      rng.next_gauss() * 95_000.0 * csr_w * stress.vol_mult
    } else {
      0.0
    }
    let gamma_s = rng.next_gauss() * 18_000_000.0 * csr_w * stress.gamma_mult
    let (up, dn) = make_cvr_pnls(delta, gamma_s, rw, -0.22 * rng.next_f64())
    sens.push({
      risk_class: RiskClass::CSRSecNonCTP,
      bucket,
      factor_id,
      tenor_idx: tenor,
      sub_type,
      delta,
      vega,
      cvr_up_pnl: up,
      cvr_dn_pnl: dn,
      opt_maturity_idx: rng.next_int(5),
    })
  }

  // 4. CSR Securitisation CTP (CDX / iTraxx correlation tranches)
  let n_sec_ctp = 56
  for i = 0; i < n_sec_ctp; i = i + 1 {
    let bucket = rng.next_int(14)
    let tenor = rng.next_int(5)
    let sub_type = i % 2
    let factor_id = bucket * 4 + rng.next_int(3)
    let rw = csr_sec_ctp_delta_rw(bucket, tenor, sub_type)
    let delta = rng.next_gauss() * 2_800_000.0 * csr_w * stress.credit_mult
    let vega = if i % 3 == 0 {
      rng.next_gauss() * 140_000.0 * csr_w * stress.vol_mult
    } else {
      0.0
    }
    let gamma_s = rng.next_gauss() * 24_000_000.0 * csr_w * stress.gamma_mult
    let (up, dn) = make_cvr_pnls(delta, gamma_s, rw, -0.15 * rng.next_signed())
    sens.push({
      risk_class: RiskClass::CSRSecCTP,
      bucket,
      factor_id,
      tenor_idx: tenor,
      sub_type,
      delta,
      vega,
      cvr_up_pnl: up,
      cvr_dn_pnl: dn,
      opt_maturity_idx: rng.next_int(5),
    })
  }

  // 5. Equity (13 Basel buckets: EM/DM large/small cap, indices, spot + repo)
  let n_eq = 96
  for i = 0; i < n_eq; i = i + 1 {
    let bucket = rng.next_int(13)
    let sub_type = if i % 7 == 0 { 1 } else { 0 }
    let factor_id = bucket * 10 + rng.next_int(7)
    let rw = equity_delta_rw(bucket, 0, sub_type)
    let delta = rng.next_gauss() * 1_650_000.0 * eq_w * stress.eq_mult
    let vega = if sub_type == 0 && i % 2 == 0 {
      rng.next_gauss() * 280_000.0 * eq_w * stress.vol_mult
    } else {
      0.0
    }
    let gamma_s = if sub_type == 0 {
      rng.next_gauss() * 4_800_000.0 * eq_w * stress.gamma_mult
    } else {
      0.0
    }
    let (up, dn) = make_cvr_pnls(delta, gamma_s, rw, -0.25 * rng.next_f64())
    sens.push({
      risk_class: RiskClass::Equity,
      bucket,
      factor_id,
      tenor_idx: 0,
      sub_type,
      delta,
      vega,
      cvr_up_pnl: up,
      cvr_dn_pnl: dn,
      opt_maturity_idx: rng.next_int(5),
    })
  }

  // 6. Commodity (11 buckets: crude, natgas, power, freight, metals, grains, livestock)
  let n_cty = 72
  for i = 0; i < n_cty; i = i + 1 {
    let bucket = rng.next_int(11)
    let tenor = rng.next_int(5)
    let sub_type = i % 3
    let factor_id = bucket * 4 + rng.next_int(3)
    let rw = commodity_delta_rw(bucket, tenor, sub_type)
    let delta = rng.next_gauss() * 1_350_000.0 * cty_fx_w
    let vega = if i % 3 == 0 {
      rng.next_gauss() * 165_000.0 * cty_fx_w * stress.vol_mult
    } else {
      0.0
    }
    let gamma_s = rng.next_gauss() * 3_900_000.0 * cty_fx_w * stress.gamma_mult
    let (up, dn) = make_cvr_pnls(delta, gamma_s, rw, 0.20 * rng.next_signed())
    sens.push({
      risk_class: RiskClass::Commodity,
      bucket,
      factor_id,
      tenor_idx: tenor,
      sub_type,
      delta,
      vega,
      cvr_up_pnl: up,
      cvr_dn_pnl: dn,
      opt_maturity_idx: rng.next_int(5),
    })
  }

  // 7. FX (12 currency pair buckets: 8 liquid G10 + 4 EM pairs)
  let n_fx = 64
  for i = 0; i < n_fx; i = i + 1 {
    let bucket = rng.next_int(12)
    let factor_id = bucket * 2 + (i % 2)
    let rw = fx_delta_rw(bucket, 0, 0)
    let delta = rng.next_gauss() * 3_400_000.0 * cty_fx_w
    let vega = if i % 2 == 0 {
      rng.next_gauss() * 210_000.0 * cty_fx_w * stress.vol_mult
    } else {
      0.0
    }
    let gamma_s = rng.next_gauss() * 14_000_000.0 * cty_fx_w * stress.gamma_mult
    let (up, dn) = make_cvr_pnls(delta, gamma_s, rw, 0.08 * rng.next_signed())
    sens.push({
      risk_class: RiskClass::FX,
      bucket,
      factor_id,
      tenor_idx: 0,
      sub_type: 0,
      delta,
      vega,
      cvr_up_pnl: up,
      cvr_dn_pnl: dn,
      opt_maturity_idx: rng.next_int(5),
    })
  }

  // 8. Jump-to-Default (JTD) positions across obligors, seniorities, and securitisations
  // Multiple instruments per obligor to exercise seniority-aware long/short netting!
  let n_jtd = 220
  for i = 0; i < n_jtd; i = i + 1 {
    let obligor_id = rng.next_int(42)
    let drc_bucket = if obligor_id < 28 {
      DrcBucket::Corporates
    } else if obligor_id < 36 {
      DrcBucket::Sovereigns
    } else {
      DrcBucket::LocalGovMuni
    }
    let rating_idx = (obligor_id * 7 + desk_id) % 9
    let sen_roll = rng.next_int(4)
    let seniority = match sen_roll {
      0 => Seniority::Covered
      1 => Seniority::Senior
      2 => Seniority::Subordinated
      _ => Seniority::EquityPos
    }
    let is_cash_equity = sen_roll == 3 && i % 2 == 0
    let is_sec_non_ctp = i >= 100 && i < 120
    let is_sec_ctp = i >= 120
    let notional = rng.next_gauss() * 4_500_000.0 * stress.jtd_mult
    let pnl = rng.next_gauss() * 380_000.0
    let maturity = 0.15 + rng.next_f64() * 4.5
    jtds.push({
      drc_bucket,
      obligor_id,
      rating_idx,
      seniority,
      notional,
      pnl,
      maturity,
      is_cash_equity,
      is_sec_non_ctp,
      is_sec_ctp,
      tranche_bucket: rng.next_int(12),
    })
  }

  // 9. RRAO positions (exotic derivatives: variance swaps, cliquets, weather, correlation)
  let n_rrao = 24
  for i = 0; i < n_rrao; i = i + 1 {
    let is_exotic = i % 3 == 0
    let notional = (2_000_000.0 + rng.next_f64() * 28_000_000.0) * stress.vol_mult
    rraos.push({ notional, is_exotic })
  }

  { desk_id, sensitivities: sens, jtd_positions: jtds, rrao_positions: rraos }
}
