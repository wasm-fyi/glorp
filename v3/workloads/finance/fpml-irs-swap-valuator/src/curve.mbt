///|
/// Dual-curve Discounting & Forward Rate Framework with Historical Compounded OIS Fixings.
/// Uses monotone-convex / log-linear discount-factor interpolation and @hashmap.HashMap
/// for O(1) historical daily overnight rate lookup.

///|
pub(all) struct CurveKnot {
  days : Int
  zero_rate : Double
}

///|
pub(all) struct YieldCurve {
  name : String
  val_date : Date
  dcc : DayCountConvention
  knots : Array[CurveKnot]
  bumped_bps : Double
}

///|
pub(all) struct FixingHistory {
  rates : @hashmap.HashMap[Int, Double]
  fallback_rate : Double
}

///|
pub fn YieldCurve::new(
  name : String,
  val_date : Date,
  dcc : DayCountConvention,
  knots : Array[CurveKnot],
) -> YieldCurve {
  { name, val_date, dcc, knots, bumped_bps: 0.0 }
}

///|
pub fn YieldCurve::with_parallel_bump(
  self : YieldCurve,
  bps : Double,
) -> YieldCurve {
  {
    name: self.name,
    val_date: self.val_date,
    dcc: self.dcc,
    knots: self.knots,
    bumped_bps: self.bumped_bps + bps,
  }
}

///|
pub fn YieldCurve::with_key_rate_bump(
  self : YieldCurve,
  target_days : Int,
  left_days : Int,
  right_days : Int,
  bps : Double,
) -> YieldCurve {
  let new_knots : Array[CurveKnot] = []
  let shift = bps * 0.0001
  for i = 0; i < self.knots.length(); i = i + 1 {
    let k = self.knots[i]
    let w = if k.days <= left_days || k.days >= right_days {
      if target_days == self.knots[0].days && k.days <= target_days {
        1.0
      } else if target_days == self.knots[self.knots.length() - 1].days &&
        k.days >= target_days {
        1.0
      } else {
        0.0
      }
    } else if k.days == target_days {
      1.0
    } else if k.days < target_days {
      (k.days - left_days).to_double() / (target_days - left_days).to_double()
    } else {
      (right_days - k.days).to_double() / (right_days - target_days).to_double()
    }
    new_knots.push({ days: k.days, zero_rate: k.zero_rate + w * shift })
  }
  {
    name: self.name,
    val_date: self.val_date,
    dcc: self.dcc,
    knots: new_knots,
    bumped_bps: self.bumped_bps,
  }
}

///|
fn YieldCurve::basis_denom(self : YieldCurve) -> Double {
  match self.dcc {
    Act365F => 365.0
    _ => 360.0
  }
}

///|
/// Continuously-compounded zero rate interpolated linearly in log-DF * t space (piecewise constant forward).
pub fn YieldCurve::df(self : YieldCurve, d : Date) -> Double {
  let dt = d.to_serial() - self.val_date.to_serial()
  if dt <= 0 {
    return 1.0
  }
  let n = self.knots.length()
  if n == 0 {
    return 1.0
  }
  let denom = self.basis_denom()
  let shift = self.bumped_bps * 0.0001
  let t = dt.to_double() / denom
  if dt <= self.knots[0].days {
    let r = self.knots[0].zero_rate + shift
    return @math.exp(-r * t)
  }
  if dt >= self.knots[n - 1].days {
    let r = self.knots[n - 1].zero_rate + shift
    return @math.exp(-r * t)
  }
  let mut idx = 0
  for i = 0; i < n - 1; i = i + 1 {
    if dt >= self.knots[i].days && dt <= self.knots[i + 1].days {
      idx = i
      break
    }
  }
  let k0 = self.knots[idx]
  let k1 = self.knots[idx + 1]
  let t0 = k0.days.to_double() / denom
  let t1 = k1.days.to_double() / denom
  let r0 = k0.zero_rate + shift
  let r1 = k1.zero_rate + shift
  let rt0 = r0 * t0
  let rt1 = r1 * t1
  let w = (dt - k0.days).to_double() / (k1.days - k0.days).to_double()
  let rt = rt0 + w * (rt1 - rt0)
  @math.exp(-rt)
}

///|
/// Simple forward rate over [start, end_d] under curve day count.
pub fn YieldCurve::forward_rate(
  self : YieldCurve,
  start : Date,
  end_d : Date,
  dcc : DayCountConvention,
) -> Double {
  let tau = year_fraction(start, end_d, dcc)
  if tau <= 1.0e-12 {
    return 0.0
  }
  let df_start = self.df(start)
  let df_end = self.df(end_d)
  (df_start / df_end - 1.0) / tau
}

///|
/// Build deterministic daily overnight fixings (SOFR/ESTR/SONIA/TONA) around valuation date.
pub fn FixingHistory::build_synthetic(
  start_date : Date,
  days_count : Int,
  base_rate : Double,
  slope_bps : Double,
  seed : UInt64,
) -> FixingHistory {
  let rates : @hashmap.HashMap[Int, Double] = @hashmap.new(
    capacity=days_count + 16,
  )
  let s0 = start_date.to_serial()
  let mut st = seed
  for i = 0; i < days_count; i = i + 1 {
    st = st ^ (st >> 12)
    st = st ^ (st << 25)
    st = st ^ (st >> 27)
    let rnd = ((st * 2685821657736338717UL) >> 40).to_int().to_double() /
      16777216.0
    // Quarter-end turn spikes + gentle drift + realistic daily noise (+/- 3 bps)
    let d = Date::from_serial(s0 + i)
    let turn_spike = if (d.month == 3 || d.month == 6 || d.month == 9 ||
      d.month == 12) &&
      d.day >= 28 {
      0.0008
    } else {
      0.0
    }
    let trend = slope_bps * 0.0001 * (i.to_double() / days_count.to_double())
    let noise = (rnd - 0.5) * 0.0006
    let r = base_rate + trend + noise + turn_spike
    rates.set(s0 + i, if r > 0.0 { r } else { 0.0001 })
  }
  { rates, fallback_rate: base_rate }
}

///|
pub fn FixingHistory::get_rate(self : FixingHistory, d : Date) -> Double {
  match self.rates.get(d.to_serial()) {
    Some(r) => r
    None => self.fallback_rate
  }
}

///|
/// Compounded SOFR-in-arrears with ISDA lookback / observation shift and lockout.
/// For past observation dates (<= val_date), pulls exact historical daily fixings;
/// for future observation dates (> val_date), projects overnight forward from the OIS curve.
pub fn compounded_ois_rate(
  accrual_start : Date,
  accrual_end : Date,
  val_date : Date,
  cal : HolidayCalendar,
  proj_curve : YieldCurve,
  fixings : FixingHistory,
  dcc : DayCountConvention,
  lookback_days : Int,
  observation_shift : Bool,
  lockout_days : Int,
) -> Double {
  let denom = match dcc {
    Act365F => 365.0
    _ => 360.0
  }
  let s_start = accrual_start.to_serial()
  let s_end = accrual_end.to_serial()
  if s_end <= s_start {
    return 0.0
  }

  // Determine lockout cutoff business day prior to accrual_end
  let lockout_cutoff = if lockout_days > 0 {
    cal.shift_business_days(accrual_end, -lockout_days).to_serial()
  } else {
    s_end + 100
  }
  let mut lockout_rate = -1.0

  let mut compound_factor = 1.0
  let mut cur_s = s_start
  let val_s = val_date.to_serial()

  while cur_s < s_end {
    let cur_d = Date::from_serial(cur_s)
    // Advance to next business day (or accrual_end if earlier) to compute n_i weight
    let next_bd = cal.shift_business_days(cur_d, 1)
    let next_s = if next_bd.to_serial() < s_end {
      next_bd.to_serial()
    } else {
      s_end
    }
    let ni = (next_s - cur_s).to_double()

    let obs_date = if lookback_days > 0 {
      cal.shift_business_days(cur_d, -lookback_days)
    } else {
      cur_d
    }
    let effective_obs = if observation_shift { obs_date } else { cur_d }
    let eff_next = cal.shift_business_days(effective_obs, 1)
    let obs_s = obs_date.to_serial()

    let daily_rate = if cur_s >= lockout_cutoff && lockout_rate >= 0.0 {
      lockout_rate
    } else {
      let r = if obs_s <= val_s {
        fixings.get_rate(obs_date)
      } else {
        let df0 = proj_curve.df(effective_obs)
        let df1 = proj_curve.df(eff_next)
        let d_obs = (eff_next.to_serial() - effective_obs.to_serial()).to_double()
        if d_obs > 0.0 {
          (df0 / df1 - 1.0) * (denom / d_obs)
        } else {
          0.0
        }
      }
      if cur_s >= lockout_cutoff - 1 {
        lockout_rate = r
      }
      r
    }

    compound_factor = compound_factor * (1.0 + daily_rate * (ni / denom))
    cur_s = next_s
  }

  let total_tau = year_fraction(accrual_start, accrual_end, dcc)
  if total_tau <= 1.0e-12 {
    0.0
  } else {
    (compound_factor - 1.0) / total_tau
  }
}
