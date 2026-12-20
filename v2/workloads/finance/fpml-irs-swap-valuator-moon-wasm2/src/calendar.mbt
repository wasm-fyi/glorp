///|
/// Gregorian calendar arithmetic, multi-center financial holiday calendars,
/// ISDA Business Day Roll Conventions, and Day Count Fraction evaluators.

///|
pub(all) struct Date {
  year : Int
  month : Int
  day : Int
}

///|
pub(all) enum BusinessCenter {
  USNY
  GBLO
  EUTA
  JPTO
}

///|
pub(all) enum BusinessDayConvention {
  Unadjusted
  Following
  ModifiedFollowing
  Preceding
  ModifiedPreceding
}

///|
pub(all) enum DayCountConvention {
  Act360
  Act365F
  Thirty360US
  ThirtyE360
  ActActISDA
}

///|
pub fn Date::new(year : Int, month : Int, day : Int) -> Date {
  { year, month, day }
}

///|
pub fn is_leap_year(year : Int) -> Bool {
  (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
}

///|
pub fn days_in_month(year : Int, month : Int) -> Int {
  match month {
    1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
    4 | 6 | 9 | 11 => 30
    2 => if is_leap_year(year) { 29 } else { 28 }
    _ => 30
  }
}

///|
/// Howard Hinnant civil-to-days algorithm (days since 1970-01-01).
pub fn Date::to_serial(self : Date) -> Int {
  let y = if self.month <= 2 { self.year - 1 } else { self.year }
  let era = if y >= 0 { y / 400 } else { (y - 399) / 400 }
  let yoe = y - era * 400
  let m_adj = if self.month > 2 { self.month - 3 } else { self.month + 9 }
  let doy = (153 * m_adj + 2) / 5 + self.day - 1
  let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
  era * 146097 + doe - 719468
}

///|
/// Howard Hinnant days-to-civil algorithm.
pub fn Date::from_serial(serial : Int) -> Date {
  let z = serial + 719468
  let era = if z >= 0 { z / 146097 } else { (z - 146096) / 146097 }
  let doe = z - era * 146097
  let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
  let y = yoe + era * 400
  let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
  let mp = (5 * doy + 2) / 153
  let d = doy - (153 * mp + 2) / 5 + 1
  let m = if mp < 10 { mp + 3 } else { mp - 9 }
  let year = if m <= 2 { y + 1 } else { y }
  { year, month: m, day: d }
}

///|
/// Day of week: 0 = Monday .. 5 = Saturday, 6 = Sunday (1970-01-01 was Thursday = 3).
pub fn Date::weekday(self : Date) -> Int {
  let s = self.to_serial()
  ((s + 3) % 7 + 7) % 7
}

///|
pub fn Date::is_weekend(self : Date) -> Bool {
  let w = self.weekday()
  w == 5 || w == 6
}

///|
pub fn Date::add_days(self : Date, delta : Int) -> Date {
  Date::from_serial(self.to_serial() + delta)
}

///|
pub fn Date::add_months(self : Date, months : Int, preserve_eom : Bool) -> Date {
  let total_months = self.year * 12 + (self.month - 1) + months
  let new_year = if total_months >= 0 {
    total_months / 12
  } else {
    (total_months - 11) / 12
  }
  let new_month = total_months - new_year * 12 + 1
  let max_d = days_in_month(new_year, new_month)
  let orig_max = days_in_month(self.year, self.month)
  let new_day = if preserve_eom && self.day == orig_max {
    max_d
  } else if self.day > max_d {
    max_d
  } else {
    self.day
  }
  { year: new_year, month: new_month, day: new_day }
}

///|
/// Computus (Anonymous Gregorian algorithm) for Good Friday / Easter Monday.
fn easter_serial(year : Int) -> Int {
  let a = year % 19
  let b = year / 100
  let c = year % 100
  let d = b / 4
  let e = b % 4
  let f = (b + 8) / 25
  let g = (b - f + 1) / 3
  let h = (19 * a + b - d - g + 15) % 30
  let i = c / 4
  let k = c % 4
  let l = (32 + 2 * e + 2 * i - h - k) % 7
  let m = (a + 11 * h + 22 * l) / 451
  let month = (h + l - 7 * m + 114) / 31
  let day = (h + l - 7 * m + 114) % 31 + 1
  Date::new(year, month, day).to_serial()
}

///|
fn nth_weekday_of_month(year : Int, month : Int, target_wd : Int, nth : Int) -> Int {
  let first = Date::new(year, month, 1)
  let first_wd = first.weekday()
  let offset = (target_wd - first_wd + 7) % 7
  1 + offset + (nth - 1) * 7
}

///|
fn last_weekday_of_month(year : Int, month : Int, target_wd : Int) -> Int {
  let last_day = days_in_month(year, month)
  let last_wd = Date::new(year, month, last_day).weekday()
  let back = (last_wd - target_wd + 7) % 7
  last_day - back
}

///|
fn is_observed_us_holiday(d : Date, mon : Int, day : Int) -> Bool {
  let h = Date::new(d.year, mon, day)
  let wd = h.weekday()
  if wd == 5 {
    // Saturday -> observed Friday
    d.to_serial() == h.to_serial() - 1
  } else if wd == 6 {
    // Sunday -> observed Monday
    d.to_serial() == h.to_serial() + 1
  } else {
    d.month == mon && d.day == day
  }
}

///|
fn is_usny_holiday(d : Date) -> Bool {
  let s = d.to_serial()
  // New Year's Day (observed), Juneteenth, Independence Day, Veterans, Christmas
  if is_observed_us_holiday(d, 1, 1) ||
    (d.year >= 2021 && is_observed_us_holiday(d, 6, 19)) ||
    is_observed_us_holiday(d, 7, 4) ||
    is_observed_us_holiday(d, 11, 11) ||
    is_observed_us_holiday(d, 12, 25) {
    return true
  }
  // MLK (3rd Mon Jan), Presidents (3rd Mon Feb), Memorial (last Mon May),
  // Labor (1st Mon Sep), Columbus (2nd Mon Oct), Thanksgiving (4th Thu Nov)
  if d.month == 1 && d.day == nth_weekday_of_month(d.year, 1, 0, 3) {
    return true
  }
  if d.month == 2 && d.day == nth_weekday_of_month(d.year, 2, 0, 3) {
    return true
  }
  if d.month == 5 && d.day == last_weekday_of_month(d.year, 5, 0) {
    return true
  }
  if d.month == 9 && d.day == nth_weekday_of_month(d.year, 9, 0, 1) {
    return true
  }
  if d.month == 10 && d.day == nth_weekday_of_month(d.year, 10, 0, 2) {
    return true
  }
  if d.month == 11 && d.day == nth_weekday_of_month(d.year, 11, 3, 4) {
    return true
  }
  let _ = s
  false
}

///|
fn is_gblo_holiday(d : Date) -> Bool {
  let s = d.to_serial()
  let easter = easter_serial(d.year)
  // Good Friday (-2) & Easter Monday (+1)
  if s == easter - 2 || s == easter + 1 {
    return true
  }
  // New Year's Day (substitute Mon if Sat/Sun)
  let ny = Date::new(d.year, 1, 1)
  let ny_wd = ny.weekday()
  let ny_obs = if ny_wd == 5 {
    ny.to_serial() + 2
  } else if ny_wd == 6 {
    ny.to_serial() + 1
  } else {
    ny.to_serial()
  }
  if s == ny_obs {
    return true
  }
  // Early May (1st Mon May), Spring (last Mon May), Summer (last Mon Aug)
  if d.month == 5 && d.day == nth_weekday_of_month(d.year, 5, 0, 1) {
    return true
  }
  if d.month == 5 && d.day == last_weekday_of_month(d.year, 5, 0) {
    return true
  }
  if d.month == 8 && d.day == last_weekday_of_month(d.year, 8, 0) {
    return true
  }
  // Christmas & Boxing Day (with weekend substitution)
  let xmas = Date::new(d.year, 12, 25).to_serial()
  let xmas_wd = Date::new(d.year, 12, 25).weekday()
  if xmas_wd == 5 {
    if s == xmas + 2 || s == xmas + 3 {
      return true
    }
  } else if xmas_wd == 6 {
    if s == xmas + 1 || s == xmas + 2 {
      return true
    }
  } else if xmas_wd == 4 {
    // Friday Dec 25 -> Dec 25 & Monday Dec 28
    if s == xmas || s == xmas + 3 {
      return true
    }
  } else if s == xmas || s == xmas + 1 {
    return true
  }
  false
}

///|
fn is_euta_holiday(d : Date) -> Bool {
  let s = d.to_serial()
  let easter = easter_serial(d.year)
  if s == easter - 2 || s == easter + 1 {
    return true
  }
  (d.month == 1 && d.day == 1) ||
  (d.month == 5 && d.day == 1) ||
  (d.month == 12 && (d.day == 25 || d.day == 26))
}

///|
fn is_jpto_holiday(d : Date) -> Bool {
  // Japanese bank holidays (fixed + substitute Mondays + equinox approximations)
  if (d.month == 1 && (d.day == 1 || d.day == 2 || d.day == 3)) ||
    (d.month == 2 && (d.day == 11 || d.day == 23)) ||
    (d.month == 4 && d.day == 29) ||
    (d.month == 5 && (d.day == 3 || d.day == 4 || d.day == 5)) ||
    (d.month == 8 && d.day == 11) ||
    (d.month == 11 && (d.day == 3 || d.day == 23)) ||
    (d.month == 12 && d.day == 31) {
    return true
  }
  // Happy Mondays: Coming of Age (2nd Mon Jan), Marine (3rd Mon Jul),
  // Respect for Aged (3rd Mon Sep), Sports (2nd Mon Oct)
  if (d.month == 1 && d.day == nth_weekday_of_month(d.year, 1, 0, 2)) ||
    (d.month == 7 && d.day == nth_weekday_of_month(d.year, 7, 0, 3)) ||
    (d.month == 9 && d.day == nth_weekday_of_month(d.year, 9, 0, 3)) ||
    (d.month == 10 && d.day == nth_weekday_of_month(d.year, 10, 0, 2)) {
    return true
  }
  // Vernal (Mar 20/21) & Autumnal (Sep 22/23) equinoxes
  let vernal = (20.8431 + 0.242194 * (d.year - 1980).to_double()).to_int() -
    (d.year - 1980) / 4
  let autumn = (23.2488 + 0.242194 * (d.year - 1980).to_double()).to_int() -
    (d.year - 1980) / 4
  (d.month == 3 && d.day == vernal) || (d.month == 9 && d.day == autumn)
}

///|
pub(all) struct HolidayCalendar {
  centers : Array[BusinessCenter]
}

///|
pub fn HolidayCalendar::new(centers : Array[BusinessCenter]) -> HolidayCalendar {
  { centers, }
}

///|
pub fn HolidayCalendar::is_holiday(self : HolidayCalendar, d : Date) -> Bool {
  for i = 0; i < self.centers.length(); i = i + 1 {
    let hit = match self.centers[i] {
      USNY => is_usny_holiday(d)
      GBLO => is_gblo_holiday(d)
      EUTA => is_euta_holiday(d)
      JPTO => is_jpto_holiday(d)
    }
    if hit {
      return true
    }
  }
  false
}

///|
pub fn HolidayCalendar::is_business_day(self : HolidayCalendar, d : Date) -> Bool {
  !d.is_weekend() && !self.is_holiday(d)
}

///|
pub fn HolidayCalendar::adjust(
  self : HolidayCalendar,
  d : Date,
  conv : BusinessDayConvention,
) -> Date {
  match conv {
    Unadjusted => d
    Following => {
      let mut cur = d
      while !self.is_business_day(cur) {
        cur = cur.add_days(1)
      }
      cur
    }
    ModifiedFollowing => {
      let mut cur = d
      while !self.is_business_day(cur) {
        cur = cur.add_days(1)
      }
      if cur.month != d.month {
        cur = d
        while !self.is_business_day(cur) {
          cur = cur.add_days(-1)
        }
      }
      cur
    }
    Preceding => {
      let mut cur = d
      while !self.is_business_day(cur) {
        cur = cur.add_days(-1)
      }
      cur
    }
    ModifiedPreceding => {
      let mut cur = d
      while !self.is_business_day(cur) {
        cur = cur.add_days(-1)
      }
      if cur.month != d.month {
        cur = d
        while !self.is_business_day(cur) {
          cur = cur.add_days(1)
        }
      }
      cur
    }
  }
}

///|
pub fn HolidayCalendar::shift_business_days(
  self : HolidayCalendar,
  d : Date,
  offset : Int,
) -> Date {
  let mut cur = d
  let mut rem = if offset >= 0 { offset } else { -offset }
  let step = if offset >= 0 { 1 } else { -1 }
  while rem > 0 {
    cur = cur.add_days(step)
    if self.is_business_day(cur) {
      rem = rem - 1
    }
  }
  cur
}

///|
/// ISDA 2006 / 2021 Day Count Fractions.
pub fn year_fraction(
  start : Date,
  end_d : Date,
  dcc : DayCountConvention,
) -> Double {
  let s1 = start.to_serial()
  let s2 = end_d.to_serial()
  if s2 <= s1 {
    return 0.0
  }
  match dcc {
    Act360 => (s2 - s1).to_double() / 360.0
    Act365F => (s2 - s1).to_double() / 365.0
    Thirty360US => {
      let mut d1 = start.day
      let mut d2 = end_d.day
      if d1 == 31 {
        d1 = 30
      }
      if d2 == 31 && d1 == 30 {
        d2 = 30
      }
      let num = 360 * (end_d.year - start.year) +
        30 * (end_d.month - start.month) +
        (d2 - d1)
      num.to_double() / 360.0
    }
    ThirtyE360 => {
      let d1 = if start.day == 31 { 30 } else { start.day }
      let d2 = if end_d.day == 31 { 30 } else { end_d.day }
      let num = 360 * (end_d.year - start.year) +
        30 * (end_d.month - start.month) +
        (d2 - d1)
      num.to_double() / 360.0
    }
    ActActISDA => {
      if start.year == end_d.year {
        let denom = if is_leap_year(start.year) { 366.0 } else { 365.0 }
        (s2 - s1).to_double() / denom
      } else {
        let y1_end = Date::new(start.year + 1, 1, 1).to_serial()
        let y2_start = Date::new(end_d.year, 1, 1).to_serial()
        let d1 = if is_leap_year(start.year) { 366.0 } else { 365.0 }
        let d2 = if is_leap_year(end_d.year) { 366.0 } else { 365.0 }
        let mid_years = (end_d.year - start.year - 1).to_double()
        (y1_end - s1).to_double() / d1 +
        mid_years +
        (s2 - y2_start).to_double() / d2
      }
    }
  }
}
