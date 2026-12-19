package main

Named_Entity :: struct {
	name: string,
	cp:   u32,
	legacy_no_semi: bool,
}

// HTML5 named entities critical for WAF normalization and HTML parsing
NAMED_ENTITIES := [?]Named_Entity{
	{"lt", '<', true},
	{"LT", '<', true},
	{"gt", '>', true},
	{"GT", '>', true},
	{"amp", '&', true},
	{"AMP", '&', true},
	{"quot", '"', true},
	{"QUOT", '"', true},
	{"apos", '\'', false},
	{"colon", ':', false},
	{"Tab", '\t', false},
	{"tab", '\t', false},
	{"NewLine", '\n', false},
	{"newline", '\n', false},
	{"lpar", '(', false},
	{"rpar", ')', false},
	{"sol", '/', false},
	{"bsol", '\\', false},
	{"semi", ';', false},
	{"equals", '=', false},
	{"num", '#', false},
	{"excl", '!', false},
	{"ast", '*', false},
	{"commat", '@', false},
	{"lsqb", '[', false},
	{"rsqb", ']', false},
	{"lcub", '{', false},
	{"rcub", '}', false},
	{"period", '.', false},
	{"comma", ',', false},
	{"quest", '?', false},
	{"plus", '+', false},
	{"lowbar", '_', false},
	{"hyphen", '-', false},
	{"nbsp", 0x00A0, true},
	{"copy", 0x00A9, true},
	{"reg", 0x00AE, true},
	{"trade", 0x2122, false},
	{"mdash", 0x2014, false},
	{"ndash", 0x2013, false},
	{"hellip", 0x2026, false},
	{"laquo", 0x00AB, true},
	{"raquo", 0x00BB, true},
	{"bull", 0x2022, false},
	{"times", 0x00D7, true},
	{"divide", 0x00F7, true},
	{"dollar", '$', false},
	{"percnt", '%', false},
	{"grave", '`', false},
	{"Hat", '^', false},
	{"hat", '^', false},
}

// HTML5 numeric character reference C1 replacement table (0x80..0x9F)
C1_REPLACEMENTS := [32]u32{
	0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
	0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
	0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
	0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
}

normalize_html5_codepoint :: proc "contextless" (cp: u32) -> u32 {
	if cp == 0 {
		return 0xFFFD
	}
	if cp >= 0x80 && cp <= 0x9F {
		return C1_REPLACEMENTS[cp - 0x80]
	}
	if (cp >= 0xD800 && cp <= 0xDFFF) || cp > 0x10FFFF {
		return 0xFFFD
	}
	return cp
}

encode_utf8 :: proc "contextless" (cp: u32, dst: []u8, pos: int) -> int {
	if pos >= len(dst) {
		return 0
	}
	if cp < 0x80 {
		dst[pos] = u8(cp)
		return 1
	}
	if cp < 0x800 {
		if pos + 2 > len(dst) { return 0 }
		dst[pos] = u8(0xC0 | (cp >> 6))
		dst[pos + 1] = u8(0x80 | (cp & 0x3F))
		return 2
	}
	if cp < 0x10000 {
		if pos + 3 > len(dst) { return 0 }
		dst[pos] = u8(0xE0 | (cp >> 12))
		dst[pos + 1] = u8(0x80 | ((cp >> 6) & 0x3F))
		dst[pos + 2] = u8(0x80 | (cp & 0x3F))
		return 3
	}
	if pos + 4 > len(dst) { return 0 }
	dst[pos] = u8(0xF0 | (cp >> 18))
	dst[pos + 1] = u8(0x80 | ((cp >> 12) & 0x3F))
	dst[pos + 2] = u8(0x80 | ((cp >> 6) & 0x3F))
	dst[pos + 3] = u8(0x80 | (cp & 0x3F))
	return 4
}

is_ascii_alnum :: proc "contextless" (c: u8) -> bool {
	return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
}

// Decodes an HTML5 entity starting at '&'. Returns (codepoint, bytes_consumed, ok).
decode_entity_at :: proc "contextless" (src: []u8, pos: int, in_attr: bool) -> (u32, int, bool) {
	n := len(src)
	if pos >= n || src[pos] != '&' || pos + 1 >= n {
		return 0, 0, false
	}

	if src[pos + 1] == '#' {
		if pos + 2 >= n {
			return 0, 0, false
		}
		is_hex := src[pos + 2] == 'x' || src[pos + 2] == 'X'
		idx := pos + 2
		if is_hex {
			idx += 1
		}
		if idx >= n {
			return 0, 0, false
		}

		val: u32 = 0
		digits := 0
		for idx < n {
			c := src[idx]
			d: u32 = 0xFF
			if c >= '0' && c <= '9' {
				d = u32(c - '0')
			} else if is_hex && c >= 'a' && c <= 'f' {
				d = u32(c - 'a' + 10)
			} else if is_hex && c >= 'A' && c <= 'F' {
				d = u32(c - 'A' + 10)
			} else {
				break
			}
			digits += 1
			if val <= 0x110000 {
				base: u32 = is_hex ? 16 : 10
				val = val * base + d
			}
			idx += 1
		}
		if digits == 0 {
			return 0, 0, false
		}
		if idx < n && src[idx] == ';' {
			idx += 1
		}
		return normalize_html5_codepoint(val), idx - pos, true
	}

	// Named entity
	max_end := pos + 16
	if max_end > n {
		max_end = n
	}
	end := pos + 1
	for end < max_end && is_ascii_alnum(src[end]) {
		end += 1
	}
	if end == pos + 1 {
		return 0, 0, false
	}
	has_semi := end < n && src[end] == ';'
	cand := src[pos + 1 : end]

	for e in NAMED_ENTITIES {
		eb := transmute([]u8)e.name
		if len(eb) == len(cand) && simd_memeq(cand, eb) {
			if has_semi {
				return e.cp, (end - pos) + 1, true
			}
			if e.legacy_no_semi {
				if in_attr && end < n && (src[end] == '=' || is_ascii_alnum(src[end])) {
					return 0, 0, false
				}
				return e.cp, end - pos, true
			}
		}
	}
	return 0, 0, false
}

// Decodes all HTML entities in src into dst, returning (decoded_len, entity_count).
decode_html_entities :: proc "contextless" (src: []u8, dst: []u8, in_attr: bool) -> (int, u32) {
	si := 0
	di := 0
	count: u32 = 0
	n := len(src)
	for si < n && di < len(dst) {
		if src[si] == '&' {
			cp, consumed, ok := decode_entity_at(src, si, in_attr)
			if ok {
				written := encode_utf8(cp, dst, di)
				if written == 0 {
					break
				}
				di += written
				si += consumed
				count += 1
				continue
			}
		}
		dst[di] = src[si]
		di += 1
		si += 1
	}
	return di, count
}
