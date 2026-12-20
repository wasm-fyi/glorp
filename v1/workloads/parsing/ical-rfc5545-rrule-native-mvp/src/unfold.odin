package ical

import "base:intrinsics"
import "core:simd"

MAX_ICS_CAP :: 65536

g_unfolded_buf: [MAX_ICS_CAP]u8

// SIMD128-accelerated RFC 5545 Section 3.1 line unfolder:
// Scans 16 bytes at a time for '\r' / '\n', removing CRLF+(' '|'\t') and LF+(' '|'\t') folds,
// normalizing line endings to '\n'.
unfold_ical_simd :: proc "contextless" (src: []u8) -> []u8 {
	n := len(src)
	out_len := 0
	v_cr := #simd[16]u8{'\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r'}
	v_lf := #simd[16]u8{'\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n'}

	i := 0
	for i < n {
		// Fast SIMD scan to next '\r' or '\n'
		chunk_start := i
		for i + 16 <= n {
			v := intrinsics.unaligned_load((^#simd[16]u8)(&src[i]))
			hit := simd.lanes_eq(v, v_cr) | simd.lanes_eq(v, v_lf)
			mask := u32(transmute(u16)simd.extract_msbs(hit))
			if mask != 0 {
				lane := int(intrinsics.count_trailing_zeros(mask))
				i += lane
				break
			}
			i += 16
		}
		if i + 16 > n {
			for i < n && src[i] != '\r' && src[i] != '\n' {
				i += 1
			}
		}

		// Bulk-copy clean span [chunk_start .. i)
		span_len := i - chunk_start
		if span_len > 0 && out_len + span_len <= MAX_ICS_CAP {
			intrinsics.mem_copy_non_overlapping(&g_unfolded_buf[out_len], &src[chunk_start], span_len)
			out_len += span_len
		}

		if i >= n {
			break
		}

		// Handle line break at src[i]
		if src[i] == '\r' && i + 1 < n && src[i + 1] == '\n' {
			i += 2
		} else {
			i += 1
		}

		// RFC 5545 fold: single linear whitespace (' ' or '\t') immediately following newline is removed
		if i < n && (src[i] == ' ' || src[i] == '\t') {
			i += 1
			continue
		}

		if out_len < MAX_ICS_CAP {
			g_unfolded_buf[out_len] = '\n'
			out_len += 1
		}
	}
	return g_unfolded_buf[:out_len]
}

to_upper_ascii :: proc "contextless" (b: u8) -> u8 {
	if b >= 'a' && b <= 'z' {
		return b - 32
	}
	return b
}

eq_fold_str :: proc "contextless" (a: []u8, b: string) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i += 1 {
		if to_upper_ascii(a[i]) != to_upper_ascii(b[i]) {
			return false
		}
	}
	return true
}

Span :: struct {
	off: u32,
	len: u32,
}

ContentLine :: struct {
	name:      []u8,
	tzid:      []u8,
	value_typ: []u8,
	value:     []u8,
}

// Parses one unfolded RFC 5545 content line: `NAME *(;PARAM=VAL) : VALUE`
// Respecting quoted parameter values (`TZID="America/New_York"`).
parse_content_line :: proc "contextless" (line: []u8) -> (ContentLine, bool) {
	res: ContentLine
	n := len(line)
	if n == 0 {
		return res, false
	}

	in_quote := false
	colon_idx := -1
	first_semi := -1
	for i := 0; i < n; i += 1 {
		c := line[i]
		if c == '"' {
			in_quote = !in_quote
		} else if !in_quote {
			if c == ';' && first_semi < 0 {
				first_semi = i
			} else if c == ':' {
				colon_idx = i
				break
			}
		}
	}
	if colon_idx <= 0 {
		return res, false
	}

	name_end := first_semi if first_semi >= 0 else colon_idx
	res.name = line[:name_end]
	res.value = line[colon_idx + 1:]

	if first_semi >= 0 {
		p := first_semi + 1
		for p < colon_idx {
			q := false
			semi := p
			for semi < colon_idx {
				if line[semi] == '"' {
					q = !q
				} else if !q && line[semi] == ';' {
					break
				}
				semi += 1
			}
			param := line[p:semi]
			eq_pos := -1
			for k := 0; k < len(param); k += 1 {
				if param[k] == '=' {
					eq_pos = k
					break
				}
			}
			if eq_pos > 0 {
				pk := param[:eq_pos]
				pv := param[eq_pos + 1:]
				if len(pv) >= 2 && pv[0] == '"' && pv[len(pv) - 1] == '"' {
					pv = pv[1 : len(pv) - 1]
				}
				if eq_fold_str(pk, "TZID") {
					res.tzid = pv
				} else if eq_fold_str(pk, "VALUE") {
					res.value_typ = pv
				}
			}
			p = semi + 1
		}
	}
	return res, true
}
