package csv_simd

g_unescape_buf: [4096]u8

// Stage 2: Unescape RFC 4180 field slice (`"a ""b"" c"` -> `a "b" c`) and validate quote syntax.
// Returns (len_written, was_quoted, ok).
unescape_field :: proc "contextless" (data: []u8, start: u16, end: u16) -> (u32, bool, bool) {
	s := int(start)
	e := int(end)
	if s >= e {
		return 0, false, true
	}

	if data[s] != '"' {
		// Unquoted field must not contain stray quotes per RFC 4180
		out_len: u32 = 0
		for k := s; k < e; k += 1 {
			b := data[k]
			if b == '"' {
				return 0, false, false
			}
			if out_len < len(g_unescape_buf) {
				g_unescape_buf[out_len] = b
				out_len += 1
			}
		}
		return out_len, false, true
	}

	// Quoted field must end with '"' and have at least length 2
	if e - s < 2 || data[e - 1] != '"' {
		return 0, true, false
	}

	out_len: u32 = 0
	k := s + 1
	limit := e - 1
	for k < limit {
		b := data[k]
		if b == '"' {
			if k + 1 < limit && data[k + 1] == '"' {
				if out_len < len(g_unescape_buf) {
					g_unescape_buf[out_len] = '"'
					out_len += 1
				}
				k += 2
				continue
			}
			return 0, true, false
		}
		if out_len < len(g_unescape_buf) {
			g_unescape_buf[out_len] = b
			out_len += 1
		}
		k += 1
	}
	return out_len, true, true
}

parse_int64_ascii :: proc "contextless" (b: []u8) -> (i64, bool) {
	if len(b) == 0 {
		return 0, false
	}
	neg := false
	i := 0
	if b[0] == '-' {
		neg = true
		i = 1
	} else if b[0] == '+' {
		i = 1
	}
	if i >= len(b) {
		return 0, false
	}
	val: i64 = 0
	for i < len(b) {
		c := b[i]
		if c < '0' || c > '9' {
			return 0, false
		}
		val = val * 10 + i64(c - '0')
		i += 1
	}
	if neg {
		val = -val
	}
	return val, true
}

fnv1a64_bytes :: proc "contextless" (h: u64, b: []u8) -> u64 {
	res := h
	for i := 0; i < len(b); i += 1 {
		res ~= u64(b[i])
		res *= 1099511628211
	}
	return res
}

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	res := h
	for s := u32(0); s < 64; s += 8 {
		res ~= (v >> s) & 0xFF
		res *= 1099511628211
	}
	return res
}

// Aggregate & hash all parsed rows and fields, checking column uniformity and quoted counts.
evaluate_indexed_csv :: proc "contextless" (data: []u8) -> (u64, u32, bool) {
	idx := &g_index
	h: u64 = 14695981039346656037
	h = fnv1a64_u64(h, u64(idx.row_count))
	h = fnv1a64_u64(h, u64(idx.field_count))
	h = fnv1a64_u64(h, u64(idx.quote_blocks))

	quoted_fields: u32 = 0
	numeric_sum: i64 = 0
	expected_cols: u16 = 0
	if idx.row_count > 0 {
		expected_cols = idx.row_field_count[0]
	}

	for r := u32(0); r < idx.row_count; r += 1 {
		first := idx.row_first_field[r]
		cols := idx.row_field_count[r]
		if cols != expected_cols {
			return 0, 0, false
		}
		for c := u32(0); c < u32(cols); c += 1 {
			fi := first + c
			flen, quoted, ok := unescape_field(data, idx.field_starts[fi], idx.field_ends[fi])
			if !ok {
				return 0, 0, false
			}
			if quoted {
				quoted_fields += 1
			}
			slice := g_unescape_buf[:flen]
			h = fnv1a64_u64(h, u64(flen))
			h = fnv1a64_bytes(h, slice)
			if r > 0 {
				if iv, is_int := parse_int64_ascii(slice); is_int {
					numeric_sum += iv
				}
			}
		}
	}

	h = fnv1a64_u64(h, u64(quoted_fields))
	h = fnv1a64_u64(h, u64(numeric_sum))
	return h, quoted_fields, true
}
