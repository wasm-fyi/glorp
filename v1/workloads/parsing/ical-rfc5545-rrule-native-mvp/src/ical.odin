package ical

MAX_TIMEZONES :: 16
MAX_EVENTS    :: 128
MAX_EXDATES   :: 16
MAX_OCCS      :: 64

CompKind :: enum u8 {
	None = 0,
	VCalendar,
	VTimezone,
	Standard,
	Daylight,
	VEvent,
	VAlarm,
}

VTimezone :: struct {
	tzid:        Span,
	std_off_sec: i32,
	dst_off_sec: i32,
}

VEvent :: struct {
	uid:          Span,
	summary:      Span,
	tzid:         Span,
	dtstart:      DateTime,
	dtend:        DateTime,
	has_rrule:    bool,
	rrule:        RRule,
	ex_days:      [MAX_EXDATES]i32,
	ex_count:     i32,
	alarm_count:  i32,
	occ_days:     [MAX_OCCS]i32,
	occ_count:    i32,
}

ICalDoc :: struct {
	pool:      [16384]u8,
	pool_len:  u32,
	timezones: [MAX_TIMEZONES]VTimezone,
	tz_count:  i32,
	events:    [MAX_EVENTS]VEvent,
	ev_count:  i32,
}

g_doc: ICalDoc

intern_doc :: proc "contextless" (b: []u8) -> Span {
	if len(b) == 0 || g_doc.pool_len + u32(len(b)) > len(g_doc.pool) {
		return Span{0, 0}
	}
	off := g_doc.pool_len
	for i := 0; i < len(b); i += 1 {
		g_doc.pool[off + u32(i)] = b[i]
	}
	g_doc.pool_len += u32(len(b))
	return Span{off, u32(len(b))}
}

// Parses `+0200` / `-0500` timezone offset to seconds
parse_tz_offset :: proc "contextless" (s: []u8) -> i32 {
	if len(s) < 5 {
		return 0
	}
	sign: i32 = -1 if s[0] == '-' else 1
	hh, ok1 := parse_digits(s[1:3])
	mm, ok2 := parse_digits(s[3:5])
	if !ok1 || !ok2 {
		return 0
	}
	return sign * (hh * 3600 + mm * 60)
}

parse_comp_kind :: proc "contextless" (v: []u8) -> CompKind {
	if eq_fold_str(v, "VCALENDAR") { return .VCalendar }
	if eq_fold_str(v, "VTIMEZONE") { return .VTimezone }
	if eq_fold_str(v, "STANDARD")  { return .Standard }
	if eq_fold_str(v, "DAYLIGHT")  { return .Daylight }
	if eq_fold_str(v, "VEVENT")    { return .VEvent }
	if eq_fold_str(v, "VALARM")    { return .VAlarm }
	return .None
}

parse_ical_stream :: proc "contextless" (raw: []u8) -> bool {
	g_doc.pool_len = 0
	g_doc.tz_count = 0
	g_doc.ev_count = 0

	unfolded := unfold_ical_simd(raw)
	stack: [16]CompKind
	depth := 0
	cur_tz_idx := -1
	cur_ev_idx := -1

	pos := 0
	for pos < len(unfolded) {
		line_start := pos
		for pos < len(unfolded) && unfolded[pos] != '\n' {
			pos += 1
		}
		line := unfolded[line_start:pos]
		if pos < len(unfolded) && unfolded[pos] == '\n' {
			pos += 1
		}
		if len(line) == 0 {
			continue
		}

		cl, ok := parse_content_line(line)
		if !ok {
			continue
		}

		if eq_fold_str(cl.name, "BEGIN") {
			ck := parse_comp_kind(cl.value)
			if depth < len(stack) {
				stack[depth] = ck
				depth += 1
			}
			if ck == .VTimezone && g_doc.tz_count < MAX_TIMEZONES {
				cur_tz_idx = int(g_doc.tz_count)
				g_doc.timezones[cur_tz_idx] = VTimezone{}
				g_doc.tz_count += 1
			} else if ck == .VEvent && g_doc.ev_count < MAX_EVENTS {
				cur_ev_idx = int(g_doc.ev_count)
				g_doc.events[cur_ev_idx] = VEvent{}
				g_doc.ev_count += 1
			} else if ck == .VAlarm && cur_ev_idx >= 0 {
				g_doc.events[cur_ev_idx].alarm_count += 1
			}
			continue
		}

		if eq_fold_str(cl.name, "END") {
			ck := parse_comp_kind(cl.value)
			if depth > 0 {
				depth -= 1
			}
			if ck == .VEvent && cur_ev_idx >= 0 {
				ev := &g_doc.events[cur_ev_idx]
				if ev.has_rrule {
					ev.occ_count = i32(expand_rrule(
						ev.dtstart,
						&ev.rrule,
						ev.ex_days[:ev.ex_count],
						ev.occ_days[:],
					))
				} else {
					ev.occ_days[0] = ymd_to_days(ev.dtstart.year, ev.dtstart.month, ev.dtstart.day)
					ev.occ_count = 1
				}
				cur_ev_idx = -1
			} else if ck == .VTimezone {
				cur_tz_idx = -1
			}
			continue
		}

		top := stack[depth - 1] if depth > 0 else .None
		if top == .VTimezone && cur_tz_idx >= 0 {
			if eq_fold_str(cl.name, "TZID") {
				g_doc.timezones[cur_tz_idx].tzid = intern_doc(cl.value)
			}
		} else if top == .Standard && cur_tz_idx >= 0 {
			if eq_fold_str(cl.name, "TZOFFSETTO") {
				g_doc.timezones[cur_tz_idx].std_off_sec = parse_tz_offset(cl.value)
			}
		} else if top == .Daylight && cur_tz_idx >= 0 {
			if eq_fold_str(cl.name, "TZOFFSETTO") {
				g_doc.timezones[cur_tz_idx].dst_off_sec = parse_tz_offset(cl.value)
			}
		} else if top == .VEvent && cur_ev_idx >= 0 {
			ev := &g_doc.events[cur_ev_idx]
			if eq_fold_str(cl.name, "UID") {
				ev.uid = intern_doc(cl.value)
			} else if eq_fold_str(cl.name, "SUMMARY") {
				ev.summary = intern_doc(cl.value)
			} else if eq_fold_str(cl.name, "DTSTART") {
				if dt, dt_ok := parse_datetime(cl.value); dt_ok {
					ev.dtstart = dt
				}
				if len(cl.tzid) > 0 {
					ev.tzid = intern_doc(cl.tzid)
				}
			} else if eq_fold_str(cl.name, "DTEND") {
				if dt, dt_ok := parse_datetime(cl.value); dt_ok {
					ev.dtend = dt
				}
			} else if eq_fold_str(cl.name, "RRULE") {
				if rr, rr_ok := parse_rrule(cl.value); rr_ok {
					ev.has_rrule = true
					ev.rrule = rr
				}
			} else if eq_fold_str(cl.name, "EXDATE") {
				// Comma-separated exdates
				cp := 0
				for cp < len(cl.value) {
					cm := cp
					for cm < len(cl.value) && cl.value[cm] != ',' { cm += 1 }
					if dt, dt_ok := parse_datetime(cl.value[cp:cm]); dt_ok {
						if ev.ex_count < MAX_EXDATES {
							ev.ex_days[ev.ex_count] = ymd_to_days(dt.year, dt.month, dt.day)
							ev.ex_count += 1
						}
					}
					cp = cm + 1
				}
			}
		}
	}

	return depth == 0 && g_doc.ev_count > 0
}
