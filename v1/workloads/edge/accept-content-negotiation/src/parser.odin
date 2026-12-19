package main

to_lower_ascii :: proc "contextless" (c: u8) -> u8 {
	if c >= 'A' && c <= 'Z' {
		return c + 32
	}
	return c
}

is_ows :: proc "contextless" (c: u8) -> bool {
	return c == ' ' || c == '\t'
}

trim_slice :: proc "contextless" (s: string, start: u16, end: u16) -> Slice {
	a := int(start)
	b := int(end)
	for a < b && is_ows(s[a]) {
		a += 1
	}
	for b > a && is_ows(s[b - 1]) {
		b -= 1
	}
	return Slice{off = u16(a), len = u16(b - a)}
}

slice_eq_ci :: proc "contextless" (a_str: string, a: Slice, b_str: string, b: Slice) -> bool {
	if a.len != b.len do return false
	n := int(a.len)
	ao := int(a.off)
	bo := int(b.off)
	for i := 0; i < n; i += 1 {
		if to_lower_ascii(a_str[ao + i]) != to_lower_ascii(b_str[bo + i]) {
			return false
		}
	}
	return true
}

slice_eq_lit_ci :: proc "contextless" (s: string, sl: Slice, lit: string) -> bool {
	if int(sl.len) != len(lit) do return false
	o := int(sl.off)
	for i := 0; i < len(lit); i += 1 {
		if to_lower_ascii(s[o + i]) != to_lower_ascii(lit[i]) {
			return false
		}
	}
	return true
}

// Parse RFC 9110 qvalue: "0".."1" with up to 3 decimal digits -> 0..1000.
// Returns (q_milli, ok).
parse_qvalue :: proc "contextless" (s: string, sl: Slice) -> (u16, bool) {
	if sl.len == 0 do return 0, false
	o := int(sl.off)
	n := int(sl.len)
	first := s[o]
	if first == '1' {
		if n == 1 do return 1000, true
		if s[o + 1] != '.' do return 0, false
		if n > 5 do return 0, false
		for i := 2; i < n; i += 1 {
			if s[o + i] != '0' do return 0, false
		}
		return 1000, true
	}
	if first == '0' {
		if n == 1 do return 0, true
		if s[o + 1] != '.' do return 0, false
		if n > 5 do return 0, false
		val: u16 = 0
		mult: u16 = 100
		for i := 2; i < n; i += 1 {
			c := s[o + i]
			if c < '0' || c > '9' do return 0, false
			val += u16(c - '0') * mult
			mult /= 10
		}
		return val, true
	}
	return 0, false
}

strip_quotes :: proc "contextless" (s: string, sl: Slice) -> Slice {
	if sl.len >= 2 && s[sl.off] == '"' && s[sl.off + sl.len - 1] == '"' {
		return Slice{off = sl.off + 1, len = sl.len - 2}
	}
	return sl
}

parse_accept_header :: proc "contextless" (hdr: string) -> Media_List {
	out: Media_List
	out.src = hdr
	out.count = 0
	n := len(hdr)
	if n == 0 do return out

	pos := 0
	for pos < n && int(out.count) < MAX_RANGES {
		// Find comma outside quotes
		in_q := false
		seg_start := pos
		for pos < n {
			c := hdr[pos]
			if c == '"' {
				in_q = !in_q
			} else if c == ',' && !in_q {
				break
			}
			pos += 1
		}
		seg := trim_slice(hdr, u16(seg_start), u16(pos))
		if pos < n && hdr[pos] == ',' do pos += 1
		if seg.len == 0 do continue

		// Split by ';' into media type and parameters
		mr: Media_Range
		mr.q_milli = 1000
		mr.param_count = 0
		mr.order = u16(out.count)

		s_off := int(seg.off)
		s_end := s_off + int(seg.len)

		// First part: type/subtype
		semi := s_off
		for semi < s_end && hdr[semi] != ';' {
			semi += 1
		}
		type_part := trim_slice(hdr, u16(s_off), u16(semi))
		slash := -1
		for k := int(type_part.off); k < int(type_part.off + type_part.len); k += 1 {
			if hdr[k] == '/' {
				slash = k
				break
			}
		}
		if slash < 0 do continue
		mr.type_s = trim_slice(hdr, type_part.off, u16(slash))
		mr.subtype_s = trim_slice(hdr, u16(slash + 1), type_part.off + type_part.len)
		if mr.type_s.len == 0 || mr.subtype_s.len == 0 do continue

		// Parse parameters after ';'
		p_pos := semi + 1
		seen_q := false
		valid := true
		for p_pos < s_end {
			p_in_q := false
			p_start := p_pos
			for p_pos < s_end {
				ch := hdr[p_pos]
				if ch == '"' {
					p_in_q = !p_in_q
				} else if ch == ';' && !p_in_q {
					break
				}
				p_pos += 1
			}
			p_seg := trim_slice(hdr, u16(p_start), u16(p_pos))
			if p_pos < s_end && hdr[p_pos] == ';' do p_pos += 1
			if p_seg.len == 0 do continue

			eq := -1
			for k := int(p_seg.off); k < int(p_seg.off + p_seg.len); k += 1 {
				if hdr[k] == '=' {
					eq = k
					break
				}
			}
			if eq < 0 do continue
			pk := trim_slice(hdr, p_seg.off, u16(eq))
			pv := strip_quotes(hdr, trim_slice(hdr, u16(eq + 1), p_seg.off + p_seg.len))

			if slice_eq_lit_ci(hdr, pk, "q") {
				q_val, q_ok := parse_qvalue(hdr, pv)
				if !q_ok {
					valid = false
					break
				}
				mr.q_milli = q_val
				seen_q = true
			} else if !seen_q && int(mr.param_count) < MAX_PARAMS {
				// RFC 9110: media type parameters precede q parameter
				mr.params[mr.param_count] = Param{key = pk, val = pv}
				mr.param_count += 1
			}
		}

		if valid {
			out.items[out.count] = mr
			out.count += 1
		}
	}
	return out
}

parse_weighted_tokens :: proc "contextless" (hdr: string) -> Token_List {
	out: Token_List
	out.src = hdr
	out.count = 0
	n := len(hdr)
	if n == 0 do return out

	pos := 0
	for pos < n && int(out.count) < MAX_RANGES {
		seg_start := pos
		for pos < n && hdr[pos] != ',' {
			pos += 1
		}
		seg := trim_slice(hdr, u16(seg_start), u16(pos))
		if pos < n && hdr[pos] == ',' do pos += 1
		if seg.len == 0 do continue

		s_off := int(seg.off)
		s_end := s_off + int(seg.len)
		semi := s_off
		for semi < s_end && hdr[semi] != ';' {
			semi += 1
		}
		tok := trim_slice(hdr, u16(s_off), u16(semi))
		if tok.len == 0 do continue

		q_val: u16 = 1000
		valid := true
		if semi < s_end {
			p_seg := trim_slice(hdr, u16(semi + 1), u16(s_end))
			eq := -1
			for k := int(p_seg.off); k < int(p_seg.off + p_seg.len); k += 1 {
				if hdr[k] == '=' {
					eq = k
					break
				}
			}
			if eq >= 0 {
				pk := trim_slice(hdr, p_seg.off, u16(eq))
				pv := trim_slice(hdr, u16(eq + 1), p_seg.off + p_seg.len)
				if slice_eq_lit_ci(hdr, pk, "q") {
					qv, qok := parse_qvalue(hdr, pv)
					if !qok {
						valid = false
					} else {
						q_val = qv
					}
				}
			}
		}

		if valid {
			out.items[out.count] = Weighted_Token{
				token   = tok,
				q_milli = q_val,
				order   = u16(out.count),
			}
			out.count += 1
		}
	}
	return out
}
