package ical

fnv1a64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	res := h
	for s := u32(0); s < 64; s += 8 {
		res ~= (v >> s) & 0xFF
		res *= 1099511628211
	}
	return res
}

fnv_span :: proc "contextless" (h: u64, sp: Span) -> u64 {
	res := fnv1a64(h, u64(sp.len))
	for i := u32(0); i < sp.len; i += 1 {
		res ~= u64(g_doc.pool[sp.off + i])
		res *= 1099511628211
	}
	return res
}

run_ical_kat :: proc "contextless" () -> u64 {
	raw := build_kat_ics()
	if !parse_ical_stream(raw) {
		return 0xDEAD0001
	}
	if g_doc.ev_count != 3 {
		return 0xDEAD0002
	}

	// Event 0: Monthly -1FR from 2024-02-01 -> Feb 23, Mar 29, Apr 26, May 31
	ev0 := &g_doc.events[0]
	if ev0.occ_count != 4 {
		return 0xDEAD0003
	}
	y0, m0, d0 := days_to_ymd(ev0.occ_days[0])
	y1, m1, d1 := days_to_ymd(ev0.occ_days[1])
	if y0 != 2024 || m0 != 2 || d0 != 23 || y1 != 2024 || m1 != 3 || d1 != 29 {
		return 0xDEAD0004
	}
	// Verify unfolded SUMMARY length ("Monthly Release Train Folded Across Multiple Lines" = 50 bytes)
	if ev0.summary.len != 50 {
		return 0xDEAD0005
	}

	// Event 1: Bi-weekly MO,WE,FR starting 2026-01-05 (Monday) with EXDATE 2026-01-07 (Wed)
	// Expected: 2026-01-05, (skip 07), 2026-01-09, 2026-01-19, 2026-01-21
	ev1 := &g_doc.events[1]
	if ev1.occ_count != 4 {
		return 0xDEAD0006
	}
	_, _, d1_1 := days_to_ymd(ev1.occ_days[1])
	_, _, d1_2 := days_to_ymd(ev1.occ_days[2])
	if d1_1 != 9 || d1_2 != 19 {
		return 0xDEAD0007
	}

	// Event 2: Leap year Feb 29 -> 2024-02-29, 2028-02-29
	ev2 := &g_doc.events[2]
	if ev2.occ_count != 2 {
		return 0xDEAD0008
	}
	ly1, lm1, ld1 := days_to_ymd(ev2.occ_days[1])
	if ly1 != 2028 || lm1 != 2 || ld1 != 29 {
		return 0xDEAD0009
	}

	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	if kat := run_ical_kat(); kat != 0 {
		return kat
	}

	h: u64 = 14695981039346656037
	for round := 0; round < 20; round += 1 {
		raw := build_corp_ics()
		if !parse_ical_stream(raw) {
			return 0xDEAD0010
		}
		h = fnv1a64(h, u64(g_doc.tz_count))
		h = fnv1a64(h, u64(g_doc.ev_count))
		for t := i32(0); t < g_doc.tz_count; t += 1 {
			tz := &g_doc.timezones[t]
			h = fnv_span(h, tz.tzid)
			h = fnv1a64(h, u64(tz.std_off_sec))
			h = fnv1a64(h, u64(tz.dst_off_sec))
		}
		for e := i32(0); e < g_doc.ev_count; e += 1 {
			ev := &g_doc.events[e]
			h = fnv_span(h, ev.uid)
			h = fnv_span(h, ev.summary)
			h = fnv_span(h, ev.tzid)
			h = fnv1a64(h, u64(ev.alarm_count))
			h = fnv1a64(h, u64(ev.occ_count))
			for o := i32(0); o < ev.occ_count; o += 1 {
				y, m, d := days_to_ymd(ev.occ_days[o])
				h = fnv1a64(h, (u64(y) << 16) | (u64(m) << 8) | u64(d))
			}
		}
	}
	return h
}
