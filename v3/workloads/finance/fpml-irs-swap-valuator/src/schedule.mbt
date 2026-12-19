///|
/// FpML Schedule Generator: CalculationPeriodDates, Stub Periods, Roll Conventions,
/// Fixing Dates, and Payment Dates.

///|
pub(all) enum StubType {
  None
  ShortInitial
  LongInitial
  ShortFinal
  LongFinal
}

///|
pub(all) struct CalculationPeriod {
  unadj_start : Date
  unadj_end : Date
  adj_start : Date
  adj_end : Date
  fixing_date : Date
  payment_date : Date
  year_frac : Double
  is_stub : Bool
}

///|
pub(all) struct ScheduleSpec {
  effective_date : Date
  termination_date : Date
  freq_months : Int
  roll_conv : BusinessDayConvention
  pay_conv : BusinessDayConvention
  dcc : DayCountConvention
  stub_type : StubType
  preserve_eom : Bool
  fixing_offset_days : Int
  payment_lag_days : Int
  cal : HolidayCalendar
  fixing_cal : HolidayCalendar
}

///|
fn build_unadjusted_boundaries(spec : ScheduleSpec) -> Array[(Date, Date, Bool)] {
  let eff = spec.effective_date
  let term = spec.termination_date
  let eff_s = eff.to_serial()
  let term_s = term.to_serial()
  let step = spec.freq_months
  let periods : Array[(Date, Date, Bool)] = []

  if term_s <= eff_s || step <= 0 {
    return periods
  }

  match spec.stub_type {
    ShortInitial | LongInitial => {
      // Backward generation from termination date
      let rev_dates : Array[Date] = [term]
      let mut k = 1
      while true {
        let cand = term.add_months(-k * step, spec.preserve_eom)
        if cand.to_serial() <= eff_s {
          break
        }
        rev_dates.push(cand)
        k = k + 1
      }
      if spec.stub_type is LongInitial && rev_dates.length() >= 2 {
        // Merge the short initial stub into the adjacent period
        let _ = rev_dates.pop()
      }
      rev_dates.push(eff)
      let len = rev_dates.length()
      for i = len - 1; i > 0; i = i - 1 {
        let d0 = rev_dates[i]
        let d1 = rev_dates[i - 1]
        let is_stub = i == len - 1 &&
          (d1.to_serial() - d0.to_serial() < step * 25 ||
            d1.to_serial() - d0.to_serial() > step * 35)
        periods.push((d0, d1, is_stub))
      }
    }
    _ => {
      // Forward generation from effective date (None / ShortFinal / LongFinal)
      let fwd_dates : Array[Date] = [eff]
      let mut k = 1
      while true {
        let cand = eff.add_months(k * step, spec.preserve_eom)
        if cand.to_serial() >= term_s {
          break
        }
        fwd_dates.push(cand)
        k = k + 1
      }
      if spec.stub_type is LongFinal && fwd_dates.length() >= 2 {
        let _ = fwd_dates.pop()
      }
      fwd_dates.push(term)
      for i = 0; i < fwd_dates.length() - 1; i = i + 1 {
        let d0 = fwd_dates[i]
        let d1 = fwd_dates[i + 1]
        let is_stub = i == fwd_dates.length() - 2 &&
          (d1.to_serial() - d0.to_serial() < step * 25 ||
            d1.to_serial() - d0.to_serial() > step * 35)
        periods.push((d0, d1, is_stub))
      }
    }
  }
  periods
}

///|
pub fn generate_schedule(spec : ScheduleSpec) -> Array[CalculationPeriod] {
  let raw = build_unadjusted_boundaries(spec)
  let out : Array[CalculationPeriod] = []
  for i = 0; i < raw.length(); i = i + 1 {
    let (u0, u1, is_stub) = raw[i]
    let a0 = spec.cal.adjust(u0, spec.roll_conv)
    let a1 = spec.cal.adjust(u1, spec.roll_conv)
    let fixing_date = if spec.fixing_offset_days == 0 {
      a0
    } else {
      spec.fixing_cal.shift_business_days(a0, spec.fixing_offset_days)
    }
    let payment_date = if spec.payment_lag_days == 0 {
      a1
    } else {
      spec.cal.shift_business_days(a1, spec.payment_lag_days)
    }
    let yf = year_fraction(a0, a1, spec.dcc)
    out.push({
      unadj_start: u0,
      unadj_end: u1,
      adj_start: a0,
      adj_end: a1,
      fixing_date,
      payment_date,
      year_frac: yf,
      is_stub,
    })
  }
  out
}
