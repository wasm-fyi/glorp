package ical

FreqKind :: enum u8 {
	None = 0,
	Daily,
	Weekly,
	Monthly,
	Yearly,
}

DateTime :: struct {
	year:   i32,
	month:  i32, // 1..12
	day:    i32, // 1..31
	hour:   i32, // 0..23
	min:    i32, // 0..59
	sec:    i32, // 0..59
	is_utc: bool,
	is_date: bool,
}

ByDaySpec :: struct {
	weekday: i8, // 0=SU, 1=MO, 2=TU, 3=WE, 4=TH, 5=FR, 6=SA
	ordinal: i8, // 0 = any occurrence, >0 = Nth, <0 = -Nth from end
}

RRule :: struct {
	freq:         FreqKind,
	interval:     i32,
	count:        i32, // 0 if unset
	has_until:    bool,
	until:        DateTime,
	wkst:         i8,  // default 1 (MO)
	byday:        [14]ByDaySpec,
	byday_count:  i32,
	byday_mask:   u8,  // bitmask of weekdays present
	bymonth_mask: u16, // bits 1..12
	bymday_pos:   u32, // bits 1..31
	bymday_neg:   u32, // bits 1..31 for -1..-31
}

is_leap_year :: proc "contextless" (y: i32) -> bool {
	return (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0)
}

days_in_month :: proc "contextless" (y: i32, m: i32) -> i32 {
	switch m {
	case 1, 3, 5, 7, 8, 10, 12:
		return 31
	case 4, 6, 9, 11:
		return 30
	case 2:
		return 29 if is_leap_year(y) else 28
	case:
		return 30
	}
}

// Howard Hinnant civil-from-days / days-from-civil (epoch 1970-01-01 = Thursday = 4)
ymd_to_days :: proc "contextless" (y0: i32, m0: i32, d: i32) -> i32 {
	y := y0 - (1 if m0 <= 2 else 0)
	era := (y if y >= 0 else y - 399) / 400
	yoe := y - era * 400
	m_adj := m0 + (-3 if m0 > 2 else 9)
	doy := (153 * m_adj + 2) / 5 + d - 1
	doe := yoe * 365 + yoe / 4 - yoe / 100 + doy
	return era * 146097 + doe - 719468
}

days_to_ymd :: proc "contextless" (z0: i32) -> (i32, i32, i32) {
	z := z0 + 719468
	era := (z if z >= 0 else z - 146096) / 146097
	doe := z - era * 146097
	yoe := (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
	y := yoe + era * 400
	doy := doe - (365 * yoe + yoe / 4 - yoe / 100)
	mp := (5 * doy + 2) / 153
	d := doy - (153 * mp + 2) / 5 + 1
	m := mp + (3 if mp < 10 else -9)
	y += (1 if m <= 2 else 0)
	return y, m, d
}

// 0=SU, 1=MO, 2=TU, 3=WE, 4=TH, 5=FR, 6=SA
day_of_week :: proc "contextless" (days: i32) -> i8 {
	w := (days + 4) % 7
	if w < 0 {
		w += 7
	}
	return i8(w)
}

dt_to_epoch_sec :: proc "contextless" (dt: DateTime) -> i64 {
	days := i64(ymd_to_days(dt.year, dt.month, dt.day))
	return days * 86400 + i64(dt.hour) * 3600 + i64(dt.min) * 60 + i64(dt.sec)
}

parse_digits :: proc "contextless" (s: []u8) -> (i32, bool) {
	if len(s) == 0 {
		return 0, false
	}
	v: i32 = 0
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c < '0' || c > '9' {
			return 0, false
		}
		v = v * 10 + i32(c - '0')
	}
	return v, true
}

parse_signed_int :: proc "contextless" (s: []u8) -> (i32, bool) {
	if len(s) == 0 {
		return 0, false
	}
	neg := false
	start := 0
	if s[0] == '-' {
		neg = true
		start = 1
	} else if s[0] == '+' {
		start = 1
	}
	v, ok := parse_digits(s[start:])
	if !ok {
		return 0, false
	}
	return -v if neg else v, true
}

// Parses `YYYYMMDD` or `YYYYMMDDTHHMMSS[Z]`
parse_datetime :: proc "contextless" (s: []u8) -> (DateTime, bool) {
	dt: DateTime
	if len(s) < 8 {
		return dt, false
	}
	y, ok1 := parse_digits(s[0:4])
	m, ok2 := parse_digits(s[4:6])
	d, ok3 := parse_digits(s[6:8])
	if !(ok1 && ok2 && ok3) || m < 1 || m > 12 || d < 1 || d > 31 {
		return dt, false
	}
	dt.year = y
	dt.month = m
	dt.day = d
	if len(s) == 8 {
		dt.is_date = true
		return dt, true
	}
	if len(s) < 15 || (s[8] != 'T' && s[8] != 't') {
		return dt, false
	}
	hr, ok4 := parse_digits(s[9:11])
	mn, ok5 := parse_digits(s[11:13])
	sc, ok6 := parse_digits(s[13:15])
	if !(ok4 && ok5 && ok6) {
		return dt, false
	}
	dt.hour = hr
	dt.min = mn
	dt.sec = sc
	if len(s) >= 16 && (s[15] == 'Z' || s[15] == 'z') {
		dt.is_utc = true
	}
	return dt, true
}

parse_weekday_code :: proc "contextless" (s: []u8) -> (i8, bool) {
	if len(s) != 2 {
		return 0, false
	}
	a := to_upper_ascii(s[0])
	b := to_upper_ascii(s[1])
	if a == 'S' && b == 'U' { return 0, true }
	if a == 'M' && b == 'O' { return 1, true }
	if a == 'T' && b == 'U' { return 2, true }
	if a == 'W' && b == 'E' { return 3, true }
	if a == 'T' && b == 'H' { return 4, true }
	if a == 'F' && b == 'R' { return 5, true }
	if a == 'S' && b == 'A' { return 6, true }
	return 0, false
}

parse_rrule :: proc "contextless" (val: []u8) -> (RRule, bool) {
	r: RRule
	r.interval = 1
	r.wkst = 1 // MO

	p := 0
	for p < len(val) {
		semi := p
		for semi < len(val) && val[semi] != ';' {
			semi += 1
		}
		part := val[p:semi]
		p = semi + 1

		eq := -1
		for k := 0; k < len(part); k += 1 {
			if part[k] == '=' {
				eq = k
				break
			}
		}
		if eq <= 0 {
			continue
		}
		k := part[:eq]
		v := part[eq + 1:]

		if eq_fold_str(k, "FREQ") {
			if eq_fold_str(v, "DAILY") { r.freq = .Daily }
			else if eq_fold_str(v, "WEEKLY") { r.freq = .Weekly }
			else if eq_fold_str(v, "MONTHLY") { r.freq = .Monthly }
			else if eq_fold_str(v, "YEARLY") { r.freq = .Yearly }
			else { return r, false }
		} else if eq_fold_str(k, "INTERVAL") {
			iv, ok := parse_digits(v)
			if !ok || iv <= 0 { return r, false }
			r.interval = iv
		} else if eq_fold_str(k, "COUNT") {
			cnt, ok := parse_digits(v)
			if !ok { return r, false }
			r.count = cnt
		} else if eq_fold_str(k, "UNTIL") {
			u, ok := parse_datetime(v)
			if !ok { return r, false }
			r.has_until = true
			r.until = u
		} else if eq_fold_str(k, "WKST") {
			wd, ok := parse_weekday_code(v)
			if ok { r.wkst = wd }
		} else if eq_fold_str(k, "BYMONTH") {
			cp := 0
			for cp < len(v) {
				cm := cp
				for cm < len(v) && v[cm] != ',' { cm += 1 }
				m, ok := parse_digits(v[cp:cm])
				if ok && m >= 1 && m <= 12 {
					r.bymonth_mask |= u16(1) << u16(m)
				}
				cp = cm + 1
			}
		} else if eq_fold_str(k, "BYMONTHDAY") {
			cp := 0
			for cp < len(v) {
				cm := cp
				for cm < len(v) && v[cm] != ',' { cm += 1 }
				md, ok := parse_signed_int(v[cp:cm])
				if ok && md != 0 && md >= -31 && md <= 31 {
					if md > 0 {
						r.bymday_pos |= u32(1) << u32(md)
					} else {
						r.bymday_neg |= u32(1) << u32(-md)
					}
				}
				cp = cm + 1
			}
		} else if eq_fold_str(k, "BYDAY") {
			cp := 0
			for cp < len(v) {
				cm := cp
				for cm < len(v) && v[cm] != ',' { cm += 1 }
				item := v[cp:cm]
				cp = cm + 1
				if len(item) < 2 { continue }
				wd, ok := parse_weekday_code(item[len(item)-2:])
				if !ok { continue }
				ord: i32 = 0
				if len(item) > 2 {
					ov, ok_o := parse_signed_int(item[:len(item)-2])
					if !ok_o { continue }
					ord = ov
				}
				if r.byday_count < len(r.byday) {
					r.byday[r.byday_count] = ByDaySpec{weekday = wd, ordinal = i8(ord)}
					r.byday_count += 1
					r.byday_mask |= u8(1) << u8(wd)
				}
			}
		}
	}
	return r, r.freq != .None
}

matches_bymonthday :: proc "contextless" (r: ^RRule, y: i32, m: i32, d: i32) -> bool {
	if r.bymday_pos == 0 && r.bymday_neg == 0 {
		return true
	}
	if (r.bymday_pos & (u32(1) << u32(d))) != 0 {
		return true
	}
	dim := days_in_month(y, m)
	neg_d := dim - d + 1
	if neg_d >= 1 && neg_d <= 31 && (r.bymday_neg & (u32(1) << u32(neg_d))) != 0 {
		return true
	}
	return false
}

matches_byday_in_month :: proc "contextless" (r: ^RRule, y: i32, m: i32, d: i32, days: i32) -> bool {
	if r.byday_count == 0 {
		return true
	}
	wd := day_of_week(days)
	if (r.byday_mask & (u8(1) << u8(wd))) == 0 {
		return false
	}
	dim := days_in_month(y, m)
	pos_ord := (d - 1) / 7 + 1
	neg_ord := -((dim - d) / 7 + 1)
	for i := i32(0); i < r.byday_count; i += 1 {
		sp := r.byday[i]
		if sp.weekday != wd {
			continue
		}
		if sp.ordinal == 0 || i32(sp.ordinal) == pos_ord || i32(sp.ordinal) == neg_ord {
			return true
		}
	}
	return false
}

is_excluded :: proc "contextless" (occ_days: i32, ex_days: []i32) -> bool {
	for i := 0; i < len(ex_days); i += 1 {
		if ex_days[i] == occ_days {
			return true
		}
	}
	return false
}

// Expands RRULE starting from dtstart into `out_days` (epoch day indices) + time-of-day from dtstart.
// Returns count of occurrences generated.
expand_rrule :: proc "contextless" (
	dtstart: DateTime,
	r: ^RRule,
	ex_days: []i32,
	out_days: []i32,
) -> int {
	if r.freq == .None || len(out_days) == 0 {
		return 0
	}
	start_days := ymd_to_days(dtstart.year, dtstart.month, dtstart.day)
	until_sec := dt_to_epoch_sec(r.until) if r.has_until else max(i64)
	tod_sec := i64(dtstart.hour) * 3600 + i64(dtstart.min) * 60 + i64(dtstart.sec)
	max_out := len(out_days)
	if r.count > 0 && int(r.count) < max_out {
		max_out = int(r.count)
	}

	cnt := 0
	max_scan_days := 365 * 20 // guard against unsatisfiable rules (e.g. Feb 29 count)

	emit_if_valid :: proc "contextless" (
		cand_days: i32,
		start_days: i32,
		tod_sec: i64,
		has_until: bool,
		until_sec: i64,
		ex_days: []i32,
		out_days: []i32,
		cnt: ^int,
		max_out: int,
	) -> bool {
		if cand_days < start_days {
			return true
		}
		if has_until && (i64(cand_days) * 86400 + tod_sec) > until_sec {
			return false
		}
		if !is_excluded(cand_days, ex_days) {
			if cnt^ < max_out {
				out_days[cnt^] = cand_days
				cnt^ += 1
			}
		}
		return cnt^ < max_out
	}

	switch r.freq {
	case .Daily:
		for step := i32(0); step < i32(max_scan_days) && cnt < max_out; step += r.interval {
			d := start_days + step
			y, m, dom := days_to_ymd(d)
			if r.bymonth_mask != 0 && (r.bymonth_mask & (u16(1) << u16(m))) == 0 {
				continue
			}
			if !matches_bymonthday(r, y, m, dom) {
				continue
			}
			if r.byday_count > 0 && (r.byday_mask & (u8(1) << u8(day_of_week(d)))) == 0 {
				continue
			}
			if !emit_if_valid(d, start_days, tod_sec, r.has_until, until_sec, ex_days, out_days, &cnt, max_out) {
				break
			}
		}

	case .Weekly:
		start_wd := i32(day_of_week(start_days))
		wkst := i32(r.wkst)
		offset_from_wkst := (start_wd - wkst + 7) % 7
		week_start := start_days - offset_from_wkst
		eff_mask := r.byday_mask if r.byday_count > 0 else (u8(1) << u8(start_wd))

		for wk := i32(0); wk < 1040 && cnt < max_out; wk += r.interval {
			base := week_start + wk * 7
			for off := i32(0); off < 7 && cnt < max_out; off += 1 {
				d := base + off
				if d < start_days {
					continue
				}
				wd := day_of_week(d)
				if (eff_mask & (u8(1) << u8(wd))) == 0 {
					continue
				}
				y, m, dom := days_to_ymd(d)
				if r.bymonth_mask != 0 && (r.bymonth_mask & (u16(1) << u16(m))) == 0 {
					continue
				}
				if !matches_bymonthday(r, y, m, dom) {
					continue
				}
				if !emit_if_valid(d, start_days, tod_sec, r.has_until, until_sec, ex_days, out_days, &cnt, max_out) {
					return cnt
				}
			}
		}

	case .Monthly:
		total_m := dtstart.year * 12 + (dtstart.month - 1)
		for step := i32(0); step < 240 && cnt < max_out; step += r.interval {
			cur_m_idx := total_m + step
			y := cur_m_idx / 12
			m := (cur_m_idx % 12) + 1
			if r.bymonth_mask != 0 && (r.bymonth_mask & (u16(1) << u16(m))) == 0 {
				continue
			}
			dim := days_in_month(y, m)
			if r.bymday_pos == 0 && r.bymday_neg == 0 && r.byday_count == 0 {
				// Same day of month as dtstart
				if dtstart.day <= dim {
					d := ymd_to_days(y, m, dtstart.day)
					if !emit_if_valid(d, start_days, tod_sec, r.has_until, until_sec, ex_days, out_days, &cnt, max_out) {
						return cnt
					}
				}
			} else {
				for dom := i32(1); dom <= dim && cnt < max_out; dom += 1 {
					d := ymd_to_days(y, m, dom)
					if !matches_bymonthday(r, y, m, dom) {
						continue
					}
					if !matches_byday_in_month(r, y, m, dom, d) {
						continue
					}
					if !emit_if_valid(d, start_days, tod_sec, r.has_until, until_sec, ex_days, out_days, &cnt, max_out) {
						return cnt
					}
				}
			}
		}

	case .Yearly:
		for step := i32(0); step < 60 && cnt < max_out; step += r.interval {
			y := dtstart.year + step
			m_mask := r.bymonth_mask if r.bymonth_mask != 0 else (u16(1) << u16(dtstart.month))
			for m := i32(1); m <= 12 && cnt < max_out; m += 1 {
				if (m_mask & (u16(1) << u16(m))) == 0 {
					continue
				}
				dim := days_in_month(y, m)
				if r.bymday_pos == 0 && r.bymday_neg == 0 && r.byday_count == 0 {
					if dtstart.day <= dim {
						d := ymd_to_days(y, m, dtstart.day)
						if !emit_if_valid(d, start_days, tod_sec, r.has_until, until_sec, ex_days, out_days, &cnt, max_out) {
							return cnt
						}
					}
				} else {
					for dom := i32(1); dom <= dim && cnt < max_out; dom += 1 {
						d := ymd_to_days(y, m, dom)
						if !matches_bymonthday(r, y, m, dom) {
							continue
						}
						if !matches_byday_in_month(r, y, m, dom, d) {
							continue
						}
						if !emit_if_valid(d, start_days, tod_sec, r.has_until, until_sec, ex_days, out_days, &cnt, max_out) {
							return cnt
						}
					}
				}
			}
		}

	case .None:
	}

	return cnt
}
