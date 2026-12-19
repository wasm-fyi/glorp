package main

MAX_SD_ELEMENTS :: 8
MAX_SD_PARAMS :: 32
MAX_UNESC_BUF :: 1024
MAX_ROUTES :: 12
NUM_FACILITIES :: 24
NUM_SEVERITIES :: 8

StrSlice :: struct {
	off: u16,
	len: u16,
}

SdParam :: struct {
	elem_idx: u8,
	name:     StrSlice,
	value:    StrSlice, // Points into SyslogMsg.unescaped_buf
}

SdElement :: struct {
	id:          StrSlice,
	param_start: u16,
	param_count: u16,
}

IsoTimestamp :: struct {
	valid:         bool,
	is_nil:        bool,
	year:          u16,
	month:         u8,
	day:           u8,
	hour:          u8,
	minute:        u8,
	second:        u8,
	microsec:      u32,
	tz_offset_min: i16,
}

SyslogMsg :: struct {
	valid:          bool,
	pri:            u8,
	facility:       u8,
	severity:       u8,
	version:        u8,
	ts:             IsoTimestamp,
	hostname:       StrSlice,
	app_name:       StrSlice,
	procid:         StrSlice,
	msgid:          StrSlice,
	sd_elem_count:  u16,
	sd_elems:       [MAX_SD_ELEMENTS]SdElement,
	sd_param_count: u16,
	sd_params:      [MAX_SD_PARAMS]SdParam,
	unescaped_buf:  [MAX_UNESC_BUF]u8,
	unescaped_len:  u16,
	has_bom:        bool,
	msg:            StrSlice,
}

RouteRule :: struct {
	facility:     u8, // 255 = wildcard '*'
	max_severity: u8, // match if severity <= max_severity
	bucket:       u8,
}

SyslogRouter :: struct {
	facility_counts: [NUM_FACILITIES]u32,
	severity_counts: [NUM_SEVERITIES]u32,
	pri_hist:        [NUM_FACILITIES * NUM_SEVERITIES]u32,
	rule_count:      u16,
	rules:           [MAX_ROUTES]RouteRule,
	bucket_counts:   [8]u32,
	invalid_count:   u32,
}

is_digit :: proc "contextless" (c: u8) -> bool {
	return c >= '0' && c <= '9'
}

parse_fixed_digits :: proc "contextless" (s: string, pos: int, count: int) -> (val: u32, ok: bool) {
	if pos + count > len(s) do return 0, false
	acc: u32 = 0
	for i := 0; i < count; i += 1 {
		c := s[pos + i]
		if !is_digit(c) do return 0, false
		acc = acc * 10 + u32(c - '0')
	}
	return acc, true
}

read_token_sp :: proc "contextless" (s: string, pos: ^int) -> (sl: StrSlice, ok: bool) {
	p := pos^
	if p >= len(s) do return {}, false
	start := p
	for p < len(s) && s[p] != ' ' {
		p += 1
	}
	if p == start do return {}, false
	sl = StrSlice{off = u16(start), len = u16(p - start)}
	if p < len(s) && s[p] == ' ' {
		p += 1
	}
	pos^ = p
	return sl, true
}

parse_iso_timestamp :: proc "contextless" (s: string, sl: StrSlice) -> IsoTimestamp {
	if sl.len == 1 && s[sl.off] == '-' {
		return IsoTimestamp{valid = true, is_nil = true}
	}
	start := int(sl.off)
	end := start + int(sl.len)
	if int(sl.len) < 20 do return IsoTimestamp{valid = false}

	sub := s[start:end]
	yr, ok1 := parse_fixed_digits(sub, 0, 4)
	mo, ok2 := parse_fixed_digits(sub, 5, 2)
	dy, ok3 := parse_fixed_digits(sub, 8, 2)
	hr, ok4 := parse_fixed_digits(sub, 11, 2)
	mn, ok5 := parse_fixed_digits(sub, 14, 2)
	sc, ok6 := parse_fixed_digits(sub, 17, 2)
	if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 || !ok6 do return IsoTimestamp{valid = false}
	if sub[4] != '-' || sub[7] != '-' || (sub[10] != 'T' && sub[10] != 't') || sub[13] != ':' || sub[16] != ':' {
		return IsoTimestamp{valid = false}
	}
	if mo < 1 || mo > 12 || dy < 1 || dy > 31 || hr > 23 || mn > 59 || sc > 60 {
		return IsoTimestamp{valid = false}
	}

	p := 19
	us: u32 = 0
	if p < len(sub) && sub[p] == '.' {
		p += 1
		frac_digits := 0
		mult: u32 = 100000
		for p < len(sub) && is_digit(sub[p]) {
			if mult > 0 {
				us += u32(sub[p] - '0') * mult
				mult /= 10
			}
			frac_digits += 1
			p += 1
		}
		if frac_digits == 0 do return IsoTimestamp{valid = false}
	}

	if p >= len(sub) do return IsoTimestamp{valid = false}
	tz_min: i16 = 0
	if sub[p] == 'Z' || sub[p] == 'z' {
		p += 1
	} else if sub[p] == '+' || sub[p] == '-' {
		sign: i16 = 1 if sub[p] == '+' else -1
		p += 1
		if p + 5 != len(sub) || sub[p + 2] != ':' do return IsoTimestamp{valid = false}
		tzh, okh := parse_fixed_digits(sub, p, 2)
		tzm, okm := parse_fixed_digits(sub, p + 3, 2)
		if !okh || !okm || tzh > 23 || tzm > 59 do return IsoTimestamp{valid = false}
		tz_min = sign * i16(tzh * 60 + tzm)
		p += 5
	} else {
		return IsoTimestamp{valid = false}
	}

	if p != len(sub) do return IsoTimestamp{valid = false}

	return IsoTimestamp{
		valid         = true,
		is_nil        = false,
		year          = u16(yr),
		month         = u8(mo),
		day           = u8(dy),
		hour          = u8(hr),
		minute        = u8(mn),
		second        = u8(sc),
		microsec      = us,
		tz_offset_min = tz_min,
	}
}

parse_syslog_rfc5424 :: proc "contextless" (raw: string, out: ^SyslogMsg) -> bool {
	out.valid = false
	out.sd_elem_count = 0
	out.sd_param_count = 0
	out.unescaped_len = 0
	out.has_bom = false
	out.msg = StrSlice{}

	n := len(raw)
	if n < 8 || raw[0] != '<' do return false

	// 1. PRI: <0..191>
	pos := 1
	pri_val: u32 = 0
	pri_digits := 0
	for pos < n && is_digit(raw[pos]) {
		pri_val = pri_val * 10 + u32(raw[pos] - '0')
		pri_digits += 1
		pos += 1
		if pri_digits > 3 do return false
	}
	if pri_digits == 0 || pos >= n || raw[pos] != '>' || pri_val > 191 {
		return false
	}
	pos += 1

	out.pri = u8(pri_val)
	out.facility = u8(pri_val >> 3)
	out.severity = u8(pri_val & 7)

	// 2. VERSION (must be 1 followed by SP)
	ver_val: u32 = 0
	ver_digits := 0
	for pos < n && is_digit(raw[pos]) {
		ver_val = ver_val * 10 + u32(raw[pos] - '0')
		ver_digits += 1
		pos += 1
		if ver_digits > 2 do return false
	}
	if ver_digits == 0 || ver_val != 1 || pos >= n || raw[pos] != ' ' {
		return false
	}
	out.version = u8(ver_val)
	pos += 1

	// 3. TIMESTAMP SP HOSTNAME SP APP-NAME SP PROCID SP MSGID SP
	ts_tok, ok_ts := read_token_sp(raw, &pos)
	if !ok_ts do return false
	out.ts = parse_iso_timestamp(raw, ts_tok)
	if !out.ts.valid do return false

	host_tok, ok_h := read_token_sp(raw, &pos)
	if !ok_h do return false
	out.hostname = host_tok

	app_tok, ok_a := read_token_sp(raw, &pos)
	if !ok_a do return false
	out.app_name = app_tok

	proc_tok, ok_p := read_token_sp(raw, &pos)
	if !ok_p do return false
	out.procid = proc_tok

	msg_tok, ok_m := read_token_sp(raw, &pos)
	if !ok_m do return false
	out.msgid = msg_tok

	// 4. STRUCTURED-DATA: "-" or 1*SD-ELEMENT
	if pos >= n do return false
	if raw[pos] == '-' {
		pos += 1
		if pos < n && raw[pos] != ' ' do return false
	} else if raw[pos] == '[' {
		for pos < n && raw[pos] == '[' {
			if out.sd_elem_count >= MAX_SD_ELEMENTS do return false
			pos += 1 // skip '['
			id_start := pos
			for pos < n && raw[pos] != ' ' && raw[pos] != ']' {
				pos += 1
			}
			if pos == id_start || pos >= n do return false

			elem_idx := out.sd_elem_count
			out.sd_elems[elem_idx] = SdElement{
				id          = StrSlice{off = u16(id_start), len = u16(pos - id_start)},
				param_start = out.sd_param_count,
				param_count = 0,
			}

			for pos < n && raw[pos] == ' ' {
				pos += 1
				if pos >= n || raw[pos] == ']' do break
				pname_start := pos
				for pos < n && raw[pos] != '=' && raw[pos] != ' ' && raw[pos] != ']' {
					pos += 1
				}
				if pos == pname_start || pos + 1 >= n || raw[pos] != '=' || raw[pos + 1] != '"' {
					return false
				}
				pname_len := pos - pname_start
				pos += 2 // skip '="'

				val_out_start := out.unescaped_len
				closed := false
				for pos < n {
					c := raw[pos]
					if c == '"' {
						pos += 1
						closed = true
						break
					}
					if c == '\\' {
						pos += 1
						if pos >= n do return false
						esc := raw[pos]
						pos += 1
						if int(out.unescaped_len) < MAX_UNESC_BUF {
							out.unescaped_buf[out.unescaped_len] = esc
							out.unescaped_len += 1
						}
					} else {
						pos += 1
						if int(out.unescaped_len) < MAX_UNESC_BUF {
							out.unescaped_buf[out.unescaped_len] = c
							out.unescaped_len += 1
						}
					}
				}
				if !closed do return false

				if out.sd_param_count >= MAX_SD_PARAMS do return false
				pidx := out.sd_param_count
				out.sd_params[pidx] = SdParam{
					elem_idx = u8(elem_idx),
					name     = StrSlice{off = u16(pname_start), len = u16(pname_len)},
					value    = StrSlice{off = val_out_start, len = out.unescaped_len - val_out_start},
				}
				out.sd_param_count += 1
				out.sd_elems[elem_idx].param_count += 1
			}

			if pos >= n || raw[pos] != ']' do return false
			pos += 1 // skip ']'
			out.sd_elem_count += 1
		}
		if pos < n && raw[pos] != ' ' do return false
	} else {
		return false
	}

	// 5. Optional SP MSG (with optional UTF-8 BOM \xEF\xBB\xBF)
	if pos < n {
		if raw[pos] != ' ' do return false
		pos += 1
		if pos + 3 <= n && raw[pos] == 0xEF && raw[pos + 1] == 0xBB && raw[pos + 2] == 0xBF {
			out.has_bom = true
			pos += 3
		}
		out.msg = StrSlice{off = u16(pos), len = u16(n - pos)}
	}

	out.valid = true
	return true
}

router_init :: proc "contextless" (r: ^SyslogRouter) {
	for i := 0; i < NUM_FACILITIES; i += 1 {
		r.facility_counts[i] = 0
	}
	for i := 0; i < NUM_SEVERITIES; i += 1 {
		r.severity_counts[i] = 0
	}
	for i := 0; i < NUM_FACILITIES * NUM_SEVERITIES; i += 1 {
		r.pri_hist[i] = 0
	}
	for i := 0; i < 8; i += 1 {
		r.bucket_counts[i] = 0
	}
	r.rule_count = 0
	r.invalid_count = 0
}

router_add_rule :: proc "contextless" (r: ^SyslogRouter, facility: u8, max_severity: u8, bucket: u8) {
	if r.rule_count >= MAX_ROUTES || bucket >= 8 do return
	r.rules[r.rule_count] = RouteRule{
		facility     = facility,
		max_severity = max_severity,
		bucket       = bucket,
	}
	r.rule_count += 1
}

router_process :: proc "contextless" (r: ^SyslogRouter, msg: ^SyslogMsg) -> u8 {
	if !msg.valid {
		r.invalid_count += 1
		return 0
	}
	if int(msg.facility) < NUM_FACILITIES && int(msg.severity) < NUM_SEVERITIES {
		r.facility_counts[msg.facility] += 1
		r.severity_counts[msg.severity] += 1
		r.pri_hist[msg.pri] += 1
	}

	matched_mask: u8 = 0
	for i: u16 = 0; i < r.rule_count; i += 1 {
		rule := r.rules[i]
		if (rule.facility == 255 || rule.facility == msg.facility) && msg.severity <= rule.max_severity {
			bit := u8(1) << rule.bucket
			if (matched_mask & bit) == 0 {
				r.bucket_counts[rule.bucket] += 1
				matched_mask |= bit
			}
		}
	}
	return matched_mask
}
