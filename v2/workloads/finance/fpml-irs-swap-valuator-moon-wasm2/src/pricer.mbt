///|
/// FpML InterestRateStream Legs & Dual-Curve Swap Valuation Engine.

///|
pub(all) enum FloatingRateIndex {
  TermIndex
  CompoundedOIS(Int, Bool, Int) // lookback_days, observation_shift, lockout_days
}

///|
pub(all) enum LegKind {
  Fixed(Double) // fixed_rate
  Floating(FloatingRateIndex, Double) // index_kind, spread
}

///|
pub(all) struct SwapLegSpec {
  leg_id : Int
  is_payer : Bool // true = pay this leg (-1), false = receive (+1)
  notional : Double
  amort_step_pct : Double // per-period amortization (e.g. 0.02 = 2% linear step-down)
  schedule : ScheduleSpec
  kind : LegKind
}

///|
pub(all) struct SwapTrade {
  trade_id : Int
  currency : String
  disc_curve_idx : Int
  fwd_curve_idx : Int
  fixing_hist_idx : Int
  fixed_leg : SwapLegSpec
  float_leg : SwapLegSpec
}

///|
pub(all) struct LegValuation {
  pv : Double
  annuity_bp : Double
  cashflow_count : Int
  accrued_interest : Double
}

///|
pub(all) struct SwapValuation {
  trade_id : Int
  npv : Double
  fixed_pv : Double
  float_pv : Double
  par_rate : Double
  dv01 : Double
  key_rate_dv01_2y : Double
  key_rate_dv01_5y : Double
  key_rate_dv01_10y : Double
}

///|
fn period_notional(base_notional : Double, amort_pct : Double, idx : Int) -> Double {
  let factor = 1.0 - amort_pct * idx.to_double()
  if factor > 0.1 {
    base_notional * factor
  } else {
    base_notional * 0.1
  }
}

///|
pub fn value_leg(
  leg : SwapLegSpec,
  disc_curve : YieldCurve,
  fwd_curve : YieldCurve,
  fixings : FixingHistory,
) -> LegValuation {
  let periods = generate_schedule(leg.schedule)
  let val_s = disc_curve.val_date.to_serial()
  let sign = if leg.is_payer { -1.0 } else { 1.0 }

  let mut pv = 0.0
  let mut annuity_bp = 0.0
  let mut accrued = 0.0
  let mut cf_count = 0

  for i = 0; i < periods.length(); i = i + 1 {
    let p = periods[i]
    let pay_s = p.payment_date.to_serial()
    if pay_s <= val_s {
      continue
    }
    cf_count = cf_count + 1
    let notional = period_notional(leg.notional, leg.amort_step_pct, i)
    let df_pay = disc_curve.df(p.payment_date)
    annuity_bp = annuity_bp + notional * p.year_frac * df_pay * 0.0001

    let coupon_rate = match leg.kind {
      Fixed(r) => r
      Floating(idx_kind, spread) => {
        let base_r = match idx_kind {
          TermIndex => {
            if p.fixing_date.to_serial() <= val_s {
              // Realized historical term fixing + term-OIS basis proxy
              fixings.get_rate(p.fixing_date) + 0.0012
            } else {
              fwd_curve.forward_rate(
                p.adj_start,
                p.adj_end,
                leg.schedule.dcc,
              )
            }
          }
          CompoundedOIS(lookback, obs_shift, lockout) =>
            compounded_ois_rate(
              p.adj_start,
              p.adj_end,
              disc_curve.val_date,
              leg.schedule.cal,
              fwd_curve,
              fixings,
              leg.schedule.dcc,
              lookback,
              obs_shift,
              lockout,
            )
        }
        base_r + spread
      }
    }

    let cf = notional * coupon_rate * p.year_frac
    pv = pv + sign * cf * df_pay

    // Accrued interest for the current live accrual period
    let a0_s = p.adj_start.to_serial()
    let a1_s = p.adj_end.to_serial()
    if a0_s <= val_s && val_s < a1_s {
      let elapsed_yf = year_fraction(
        p.adj_start,
        disc_curve.val_date,
        leg.schedule.dcc,
      )
      accrued = accrued + sign * notional * coupon_rate * elapsed_yf
    }
  }

  { pv, annuity_bp, cashflow_count: cf_count, accrued_interest: accrued }
}

///|
fn swap_npv_only(
  trade : SwapTrade,
  disc_curve : YieldCurve,
  fwd_curve : YieldCurve,
  fixings : FixingHistory,
) -> (Double, LegValuation, LegValuation) {
  let fixed_val = value_leg(trade.fixed_leg, disc_curve, fwd_curve, fixings)
  let float_val = value_leg(trade.float_leg, disc_curve, fwd_curve, fixings)
  (fixed_val.pv + float_val.pv, fixed_val, float_val)
}

///|
pub fn value_swap_with_risk(
  trade : SwapTrade,
  disc_curve : YieldCurve,
  fwd_curve : YieldCurve,
  fixings : FixingHistory,
) -> SwapValuation {
  let (base_npv, fixed_val, float_val) = swap_npv_only(
    trade, disc_curve, fwd_curve, fixings,
  )

  // Par rate: fixed rate that sets NPV to 0
  let par_rate = if fixed_val.annuity_bp > 1.0e-9 {
    let abs_float = if float_val.pv >= 0.0 {
      float_val.pv
    } else {
      -float_val.pv
    }
    (abs_float / fixed_val.annuity_bp) * 0.0001
  } else {
    0.0
  }

  // Parallel +1bp/-1bp central-difference DV01 across both dual curves
  let disc_up = disc_curve.with_parallel_bump(1.0)
  let fwd_up = fwd_curve.with_parallel_bump(1.0)
  let disc_dn = disc_curve.with_parallel_bump(-1.0)
  let fwd_dn = fwd_curve.with_parallel_bump(-1.0)
  let (npv_up, _, _) = swap_npv_only(trade, disc_up, fwd_up, fixings)
  let (npv_dn, _, _) = swap_npv_only(trade, disc_dn, fwd_dn, fixings)
  let dv01 = (npv_up - npv_dn) * 0.5

  // Key-rate DV01 at 2Y (730d), 5Y (1825d), 10Y (3650d) pillars
  let d_2y = disc_curve.with_key_rate_bump(730, 365, 1825, 1.0)
  let f_2y = fwd_curve.with_key_rate_bump(730, 365, 1825, 1.0)
  let (npv_2y, _, _) = swap_npv_only(trade, d_2y, f_2y, fixings)

  let d_5y = disc_curve.with_key_rate_bump(1825, 730, 3650, 1.0)
  let f_5y = fwd_curve.with_key_rate_bump(1825, 730, 3650, 1.0)
  let (npv_5y, _, _) = swap_npv_only(trade, d_5y, f_5y, fixings)

  let d_10y = disc_curve.with_key_rate_bump(3650, 1825, 10950, 1.0)
  let f_10y = fwd_curve.with_key_rate_bump(3650, 1825, 10950, 1.0)
  let (npv_10y, _, _) = swap_npv_only(trade, d_10y, f_10y, fixings)

  {
    trade_id: trade.trade_id,
    npv: base_npv,
    fixed_pv: fixed_val.pv,
    float_pv: float_val.pv,
    par_rate,
    dv01,
    key_rate_dv01_2y: npv_2y - base_npv,
    key_rate_dv01_5y: npv_5y - base_npv,
    key_rate_dv01_10y: npv_10y - base_npv,
  }
}
