///|
/// FpML Interest Rate Swap Valuator Entry Point.
/// Builds multi-currency dual curves (USD-SOFR, EUR-ESTR, GBP-SONIA, JPY-TONA),
/// historical overnight fixings, and a 28-swap institutional FpML book with
/// modified-following calendars, stubs, compounded SOFR-in-arrears, and key-rate DV01.

///|
fn fnv1a_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
/// Quantize monetary values to integer cents via saturating fp-to-int (`nontrapping-fptoint`).
fn mix_cents(h : UInt64, amount : Double) -> UInt64 {
  let q = (amount * 100.0).to_int64()
  fnv1a_mix(h, q.reinterpret_as_uint64())
}

///|
fn mix_bps(h : UInt64, rate : Double) -> UInt64 {
  let q = (rate * 1000000.0).to_int64()
  fnv1a_mix(h, q.reinterpret_as_uint64())
}

///|
fn build_curve_set(
  val_date : Date,
) -> (Array[YieldCurve], Array[YieldCurve], Array[FixingHistory]) {
  let disc_curves : Array[YieldCurve] = []
  let fwd_curves : Array[YieldCurve] = []
  let fixings : Array[FixingHistory] = []

  // 0: USD SOFR OIS discount + 3M Term SOFR forward
  disc_curves.push(
    YieldCurve::new("USD-SOFR", val_date, Act360, [
      { days: 30, zero_rate: 0.0435 },
      { days: 90, zero_rate: 0.0432 },
      { days: 180, zero_rate: 0.0424 },
      { days: 365, zero_rate: 0.0412 },
      { days: 730, zero_rate: 0.0396 },
      { days: 1825, zero_rate: 0.0388 },
      { days: 3650, zero_rate: 0.0402 },
      { days: 10950, zero_rate: 0.0418 },
    ]),
  )
  fwd_curves.push(
    YieldCurve::new("USD-SOFR-3M", val_date, Act360, [
      { days: 30, zero_rate: 0.0442 },
      { days: 90, zero_rate: 0.0440 },
      { days: 180, zero_rate: 0.0433 },
      { days: 365, zero_rate: 0.0421 },
      { days: 730, zero_rate: 0.0406 },
      { days: 1825, zero_rate: 0.0399 },
      { days: 3650, zero_rate: 0.0414 },
      { days: 10950, zero_rate: 0.0430 },
    ]),
  )
  fixings.push(
    FixingHistory::build_synthetic(
      Date::new(2024, 1, 1),
      800,
      0.0525,
      -90.0,
      0x517cc1b727220a95UL,
    ),
  )

  // 1: EUR ESTR OIS + 6M EURIBOR
  disc_curves.push(
    YieldCurve::new("EUR-ESTR", val_date, Act360, [
      { days: 30, zero_rate: 0.0290 },
      { days: 90, zero_rate: 0.0282 },
      { days: 180, zero_rate: 0.0271 },
      { days: 365, zero_rate: 0.0258 },
      { days: 730, zero_rate: 0.0249 },
      { days: 1825, zero_rate: 0.0255 },
      { days: 3650, zero_rate: 0.0272 },
      { days: 10950, zero_rate: 0.0288 },
    ]),
  )
  fwd_curves.push(
    YieldCurve::new("EUR-EURIBOR-6M", val_date, Act360, [
      { days: 30, zero_rate: 0.0305 },
      { days: 90, zero_rate: 0.0298 },
      { days: 180, zero_rate: 0.0288 },
      { days: 365, zero_rate: 0.0276 },
      { days: 730, zero_rate: 0.0268 },
      { days: 1825, zero_rate: 0.0274 },
      { days: 3650, zero_rate: 0.0291 },
      { days: 10950, zero_rate: 0.0306 },
    ]),
  )
  fixings.push(
    FixingHistory::build_synthetic(
      Date::new(2024, 1, 1),
      800,
      0.0390,
      -100.0,
      0x9e3779b97f4a7c15UL,
    ),
  )

  // 2: GBP SONIA
  disc_curves.push(
    YieldCurve::new("GBP-SONIA", val_date, Act365F, [
      { days: 30, zero_rate: 0.0468 },
      { days: 90, zero_rate: 0.0460 },
      { days: 180, zero_rate: 0.0450 },
      { days: 365, zero_rate: 0.0438 },
      { days: 730, zero_rate: 0.0422 },
      { days: 1825, zero_rate: 0.0414 },
      { days: 3650, zero_rate: 0.0426 },
      { days: 10950, zero_rate: 0.0435 },
    ]),
  )
  fwd_curves.push(
    YieldCurve::new("GBP-SONIA-FWD", val_date, Act365F, [
      { days: 30, zero_rate: 0.0470 },
      { days: 90, zero_rate: 0.0462 },
      { days: 180, zero_rate: 0.0452 },
      { days: 365, zero_rate: 0.0440 },
      { days: 730, zero_rate: 0.0425 },
      { days: 1825, zero_rate: 0.0417 },
      { days: 3650, zero_rate: 0.0429 },
      { days: 10950, zero_rate: 0.0438 },
    ]),
  )
  fixings.push(
    FixingHistory::build_synthetic(
      Date::new(2024, 1, 1),
      800,
      0.0518,
      -50.0,
      0xbf58476d1ce4e5b9UL,
    ),
  )

  // 3: JPY TONA
  disc_curves.push(
    YieldCurve::new("JPY-TONA", val_date, Act365F, [
      { days: 30, zero_rate: 0.0048 },
      { days: 90, zero_rate: 0.0056 },
      { days: 180, zero_rate: 0.0064 },
      { days: 365, zero_rate: 0.0076 },
      { days: 730, zero_rate: 0.0092 },
      { days: 1825, zero_rate: 0.0114 },
      { days: 3650, zero_rate: 0.0142 },
      { days: 10950, zero_rate: 0.0195 },
    ]),
  )
  fwd_curves.push(
    YieldCurve::new("JPY-TONA-FWD", val_date, Act365F, [
      { days: 30, zero_rate: 0.0050 },
      { days: 90, zero_rate: 0.0058 },
      { days: 180, zero_rate: 0.0066 },
      { days: 365, zero_rate: 0.0078 },
      { days: 730, zero_rate: 0.0095 },
      { days: 1825, zero_rate: 0.0118 },
      { days: 3650, zero_rate: 0.0146 },
      { days: 10950, zero_rate: 0.0199 },
    ]),
  )
  fixings.push(
    FixingHistory::build_synthetic(
      Date::new(2024, 1, 1),
      800,
      0.0025,
      25.0,
      0x94d049bb133111ebUL,
    ),
  )

  (disc_curves, fwd_curves, fixings)
}

///|
fn build_portfolio() -> Array[SwapTrade] {
  let usd_cal = HolidayCalendar::new([USNY, GBLO])
  let eur_cal = HolidayCalendar::new([EUTA])
  let gbp_cal = HolidayCalendar::new([GBLO])
  let jpy_cal = HolidayCalendar::new([JPTO, GBLO])

  let trades : Array[SwapTrade] = []
  let mut tid = 1

  // 28 realistic FpML swaps across currencies, maturities (2Y..30Y), stubs, OIS & dual-curve Term
  for i = 0; i < 28; i = i + 1 {
    let ccy_idx = i % 4
    let (ccy, cal, fix_dcc, flt_dcc) = match ccy_idx {
      0 => ("USD", usd_cal, Thirty360US, Act360)
      1 => ("EUR", eur_cal, ThirtyE360, Act360)
      2 => ("GBP", gbp_cal, Act365F, Act365F)
      _ => ("JPY", jpy_cal, Act365F, Act365F)
    }

    // Mix of seasoned swaps (starting in 2024/2025 with realized OIS fixings) and spot/forward-starting
    let start_year = 2024 + (i % 3)
    let start_month = 1 + ((i * 3) % 12)
    let start_day = if i % 5 == 0 { 15 } else if i % 5 == 1 { 28 } else { 20 }
    let eff = Date::new(start_year, start_month, start_day)
    let tenor_years = match i % 5 {
      0 => 2
      1 => 5
      2 => 7
      3 => 10
      _ => 15
    }
    let term_offset_days = if i % 4 == 0 { 14 } else { 0 }
    let term = eff.add_months(tenor_years * 12, true).add_days(term_offset_days)

    let stub = match i % 5 {
      0 => ShortInitial
      1 => LongInitial
      2 => ShortFinal
      3 => LongFinal
      _ => None
    }

    let is_payer_fixed = i % 2 == 0
    let notional = (10.0 + (i % 7).to_double() * 5.0) * 1_000_000.0
    let amort = if i % 6 == 0 { 0.015 } else { 0.0 }

    let fixed_rate = match ccy_idx {
      0 => 0.0385 + (i % 5).to_double() * 0.0015
      1 => 0.0245 + (i % 5).to_double() * 0.0012
      2 => 0.0410 + (i % 5).to_double() * 0.0014
      _ => 0.0095 + (i % 5).to_double() * 0.0010
    }

    let fix_freq = if ccy_idx == 0 { 6 } else { 12 }
    let flt_freq = if i % 3 == 0 { 12 } else if ccy_idx == 1 { 6 } else { 3 }

    let flt_index = if i % 3 == 0 || ccy_idx >= 2 {
      CompoundedOIS(2, i % 2 == 0, if i % 4 == 0 { 2 } else { 0 })
    } else {
      TermIndex
    }
    let spread = if i % 4 == 0 { 0.0005 } else { 0.0 }

    let fix_sched : ScheduleSpec = {
      effective_date: eff,
      termination_date: term,
      freq_months: fix_freq,
      roll_conv: ModifiedFollowing,
      pay_conv: ModifiedFollowing,
      dcc: fix_dcc,
      stub_type: stub,
      preserve_eom: true,
      fixing_offset_days: 0,
      payment_lag_days: 2,
      cal,
      fixing_cal: cal,
    }
    let flt_sched : ScheduleSpec = {
      effective_date: eff,
      termination_date: term,
      freq_months: flt_freq,
      roll_conv: ModifiedFollowing,
      pay_conv: ModifiedFollowing,
      dcc: flt_dcc,
      stub_type: stub,
      preserve_eom: true,
      fixing_offset_days: if flt_index is TermIndex { -2 } else { 0 },
      payment_lag_days: 2,
      cal,
      fixing_cal: cal,
    }

    trades.push({
      trade_id: tid,
      currency: ccy,
      disc_curve_idx: ccy_idx,
      fwd_curve_idx: ccy_idx,
      fixing_hist_idx: ccy_idx,
      fixed_leg: {
        leg_id: tid * 10 + 1,
        is_payer: is_payer_fixed,
        notional,
        amort_step_pct: amort,
        schedule: fix_sched,
        kind: Fixed(fixed_rate),
      },
      float_leg: {
        leg_id: tid * 10 + 2,
        is_payer: !is_payer_fixed,
        notional,
        amort_step_pct: amort,
        schedule: flt_sched,
        kind: Floating(flt_index, spread),
      },
    })
    tid = tid + 1
  }
  trades
}

///|
pub fn benchmark() -> UInt64 {
  let val_date = Date::new(2025, 11, 17)
  let (disc_curves, fwd_curves, fixings) = build_curve_set(val_date)
  let portfolio = build_portfolio()

  let mut digest = 14695981039346656037UL
  let mut total_npv = 0.0
  let mut total_dv01 = 0.0

  for i = 0; i < portfolio.length(); i = i + 1 {
    let tr = portfolio[i]
    let res = value_swap_with_risk(
      tr,
      disc_curves[tr.disc_curve_idx],
      fwd_curves[tr.fwd_curve_idx],
      fixings[tr.fixing_hist_idx],
    )
    total_npv = total_npv + res.npv
    total_dv01 = total_dv01 + res.dv01

    digest = fnv1a_mix(digest, res.trade_id.to_uint64())
    digest = mix_cents(digest, res.npv)
    digest = mix_cents(digest, res.fixed_pv)
    digest = mix_cents(digest, res.float_pv)
    digest = mix_bps(digest, res.par_rate)
    digest = mix_cents(digest, res.dv01)
    digest = mix_cents(digest, res.key_rate_dv01_2y)
    digest = mix_cents(digest, res.key_rate_dv01_5y)
    digest = mix_cents(digest, res.key_rate_dv01_10y)
  }

  digest = mix_cents(digest, total_npv)
  digest = mix_cents(digest, total_dv01)
  digest
}
