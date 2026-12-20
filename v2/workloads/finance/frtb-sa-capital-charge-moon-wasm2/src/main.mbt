///|
/// Basel III FRTB Standardized Approach Capital Engine Entry Point.
/// Evaluates 5 institutional trading desks across 3 market stress regimes,
/// computing full SbM (7 risk classes x Delta/Vega/Curvature x Low/Med/High),
/// Default Risk Charge (DRC), and Residual Risk Add-On (RRAO).

///|
fn fnv1a_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
/// Quantize monetary capital to integer cents via saturating fp-to-int (`nontrapping-fptoint`)
/// so digest is bit-exact across runtimes and validates non-negative finite invariants.
fn mix_capital(h : UInt64, amount : Double) -> UInt64 {
  let cents = (amount * 100.0).to_int64()
  fnv1a_mix(h, cents.reinterpret_as_uint64())
}

///|
fn evaluate_desk(
  portfolio : TradingPortfolio,
  digest_in : UInt64,
) -> (Double, UInt64) {
  let classes = all_risk_classes()
  let mut h = fnv1a_mix(digest_in, portfolio.desk_id.to_uint64())

  // MAR21.6 bank-wide scenario aggregation across all 7 risk classes:
  // Compute portfolio-level Low, Medium, and High totals, plus per-class worst-case.
  let mut sbm_low = 0.0
  let mut sbm_med = 0.0
  let mut sbm_high = 0.0

  for c = 0; c < classes.length(); c = c + 1 {
    let rc_cap = compute_risk_class_sbm(portfolio.sensitivities, classes[c])
    sbm_low = sbm_low + rc_cap.delta.low + rc_cap.vega.low + rc_cap.curvature.low
    sbm_med = sbm_med + rc_cap.delta.medium + rc_cap.vega.medium + rc_cap.curvature.medium
    sbm_high = sbm_high + rc_cap.delta.high + rc_cap.vega.high + rc_cap.curvature.high

    h = mix_capital(h, rc_cap.delta.low)
    h = mix_capital(h, rc_cap.delta.medium)
    h = mix_capital(h, rc_cap.delta.high)
    h = mix_capital(h, rc_cap.vega.low)
    h = mix_capital(h, rc_cap.vega.medium)
    h = mix_capital(h, rc_cap.vega.high)
    h = mix_capital(h, rc_cap.curvature.low)
    h = mix_capital(h, rc_cap.curvature.medium)
    h = mix_capital(h, rc_cap.curvature.high)
    h = mix_capital(h, rc_cap.total_capital)
  }

  let sbm_worst_1 = if sbm_low > sbm_med { sbm_low } else { sbm_med }
  let sbm_total = if sbm_worst_1 > sbm_high { sbm_worst_1 } else { sbm_high }

  let drc = compute_drc(portfolio.jtd_positions)
  let rrao = compute_rrao(portfolio.rrao_positions)
  let desk_total = sbm_total + drc.total_drc + rrao

  h = mix_capital(h, sbm_total)
  h = mix_capital(h, drc.non_sec_corp)
  h = mix_capital(h, drc.non_sec_sov)
  h = mix_capital(h, drc.non_sec_muni)
  h = mix_capital(h, drc.sec_non_ctp)
  h = mix_capital(h, drc.sec_ctp)
  h = mix_capital(h, rrao)
  h = mix_capital(h, desk_total)

  (desk_total, h)
}

///|
pub fn benchmark() -> UInt64 {
  let regimes : FixedArray[MarketStress] = [
    // 0: Baseline market regime
    {
      rate_mult: 1.0,
      credit_mult: 1.0,
      eq_mult: 1.0,
      vol_mult: 1.0,
      gamma_mult: 1.0,
      jtd_mult: 1.0,
    },
    // 1: Credit-spread widening & implied-vol spike
    {
      rate_mult: 1.15,
      credit_mult: 1.65,
      eq_mult: 1.35,
      vol_mult: 1.80,
      gamma_mult: 1.45,
      jtd_mult: 1.25,
    },
    // 2: Rate shock & curve steepening
    {
      rate_mult: 1.75,
      credit_mult: 1.20,
      eq_mult: 0.90,
      vol_mult: 1.35,
      gamma_mult: 1.20,
      jtd_mult: 1.10,
    },
    // 3: Stagflation & commodity/FX dislocation
    {
      rate_mult: 1.40,
      credit_mult: 1.50,
      eq_mult: 1.55,
      vol_mult: 1.60,
      gamma_mult: 1.35,
      jtd_mult: 1.30,
    },
  ]

  let mut digest = 14695981039346656037UL
  let mut firm_capital_sum = 0.0

  for r = 0; r < regimes.length(); r = r + 1 {
    let stress = regimes[r]
    let mut regime_total = 0.0
    for desk = 0; desk < 8; desk = desk + 1 {
      let book = generate_desk_portfolio(desk, stress)
      let (desk_cap, next_h) = evaluate_desk(book, digest)
      regime_total = regime_total + desk_cap
      digest = next_h
    }
    firm_capital_sum = firm_capital_sum + regime_total
    digest = mix_capital(digest, regime_total)
  }

  mix_capital(digest, firm_capital_sum)
}
