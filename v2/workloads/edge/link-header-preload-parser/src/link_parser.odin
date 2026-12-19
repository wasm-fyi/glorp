package main

import "core:simd"

U8x16 :: #simd[16]u8

MAX_LINKS :: 64
MAX_HINTS :: 64
OUT_BUF_CAP :: 8192

Rel_Mask :: enum u8 {
	Preload       = 0,
	Preconnect    = 1,
	Modulepreload = 2,
	Dns_Prefetch  = 3,
}

As_Kind :: enum u8 {
	None = 0,
	Script,
	Style,
	Font,
	Image,
	Fetch,
	Document,
	Worker,
	Other,
}

Crossorigin_Mode :: enum u8 {
	None = 0,
	Anonymous,
	Use_Credentials,
}

Fetch_Priority :: enum u8 {
	Auto = 0,
	High,
	Low,
}

Slice :: struct {
	off: u16,
	len: u16,
}

Link_Entry :: struct {
	uri:            Slice,
	rel_bits:       u8,
	as_kind:        As_Kind,
	crossorigin:    Crossorigin_Mode,
	priority:       Fetch_Priority,
	nopush:         bool,
	has_type:       bool,
	mime_type:      Slice,
	has_media:      bool,
	media:          Slice,
	has_integrity:  bool,
	valid_for_103:  bool,
	hint_score:     i32,
}

Link_List :: struct {
	entries: [MAX_LINKS]Link_Entry,
	count:   int,
	sorted:  [MAX_HINTS]int,
	hint_n:  int,
	out_buf: [OUT_BUF_CAP]u8,
	out_len: int,
}

is_ows :: proc "contextless" (b: u8) -> bool {
	return b == ' ' || b == '\t'
}

to_lower_ascii :: proc "contextless" (b: u8) -> u8 {
	if b >= 'A' && b <= 'Z' {
		return b + 32
	}
	return b
}

// SIMD128 scan for first occurrence of `target` byte starting at `pos`
simd_find_byte :: proc "contextless" (buf: []u8, pos: int, target: u8) -> int {
	i := pos
	n := len(buf)
	needle := U8x16{
		target, target, target, target, target, target, target, target,
		target, target, target, target, target, target, target, target,
	}
	for ; i + 16 <= n; i += 16 {
		blk := U8x16{
			buf[i+0], buf[i+1], buf[i+2],  buf[i+3],  buf[i+4],  buf[i+5],  buf[i+6],  buf[i+7],
			buf[i+8], buf[i+9], buf[i+10], buf[i+11], buf[i+12], buf[i+13], buf[i+14], buf[i+15],
		}
		eq := simd.lanes_eq(blk, needle)
		if simd.reduce_or(eq) != 0 {
			arr := simd.to_array(eq)
			for lane := 0; lane < 16; lane += 1 {
				if arr[lane] != 0 {
					return i + lane
				}
			}
		}
	}
	for ; i < n; i += 1 {
		if buf[i] == target {
			return i
		}
	}
	return -1
}

// SIMD128 scan for next delimiter among `;`, `,`, `"` starting at `pos`
simd_find_param_delim :: proc "contextless" (buf: []u8, pos: int) -> int {
	i := pos
	n := len(buf)
	v_semi  := U8x16{';',';',';',';',';',';',';',';',';',';',';',';',';',';',';',';'}
	v_comma := U8x16{',',',',',',',',',',',',',',',',',',',',',',',',',',',',',',','}
	v_quote := U8x16{'"','"','"','"','"','"','"','"','"','"','"','"','"','"','"','"'}
	for ; i + 16 <= n; i += 16 {
		blk := U8x16{
			buf[i+0], buf[i+1], buf[i+2],  buf[i+3],  buf[i+4],  buf[i+5],  buf[i+6],  buf[i+7],
			buf[i+8], buf[i+9], buf[i+10], buf[i+11], buf[i+12], buf[i+13], buf[i+14], buf[i+15],
		}
		m := simd.lanes_eq(blk, v_semi) | simd.lanes_eq(blk, v_comma) | simd.lanes_eq(blk, v_quote)
		if simd.reduce_or(m) != 0 {
			arr := simd.to_array(m)
			for lane := 0; lane < 16; lane += 1 {
				if arr[lane] != 0 {
					return i + lane
				}
			}
		}
	}
	for ; i < n; i += 1 {
		c := buf[i]
		if c == ';' || c == ',' || c == '"' {
			return i
		}
	}
	return n
}

eq_ci :: proc "contextless" (buf: []u8, off: u16, length: u16, lit: string) -> bool {
	if int(length) != len(lit) {
		return false
	}
	for i := 0; i < len(lit); i += 1 {
		if to_lower_ascii(buf[int(off) + i]) != to_lower_ascii(lit[i]) {
			return false
		}
	}
	return true
}

skip_ows :: proc "contextless" (buf: []u8, pos: int) -> int {
	p := pos
	for p < len(buf) && is_ows(buf[p]) {
		p += 1
	}
	return p
}

trim_slice :: proc "contextless" (buf: []u8, start_in, end_in: int) -> Slice {
	s := start_in
	e := end_in
	for s < e && is_ows(buf[s]) {
		s += 1
	}
	for e > s && is_ows(buf[e - 1]) {
		e -= 1
	}
	return Slice{off = u16(s), len = u16(e - s)}
}

parse_rel_tokens :: proc "contextless" (buf: []u8, sl: Slice) -> u8 {
	bits: u8 = 0
	s := int(sl.off)
	e := s + int(sl.len)
	for s < e {
		for s < e && is_ows(buf[s]) {
			s += 1
		}
		tok_start := s
		for s < e && !is_ows(buf[s]) {
			s += 1
		}
		tok_len := u16(s - tok_start)
		if tok_len > 0 {
			if eq_ci(buf, u16(tok_start), tok_len, "preload") {
				bits |= 1 << u8(Rel_Mask.Preload)
			} else if eq_ci(buf, u16(tok_start), tok_len, "preconnect") {
				bits |= 1 << u8(Rel_Mask.Preconnect)
			} else if eq_ci(buf, u16(tok_start), tok_len, "modulepreload") {
				bits |= 1 << u8(Rel_Mask.Modulepreload)
			} else if eq_ci(buf, u16(tok_start), tok_len, "dns-prefetch") {
				bits |= 1 << u8(Rel_Mask.Dns_Prefetch)
			}
		}
	}
	return bits
}

parse_as_kind :: proc "contextless" (buf: []u8, sl: Slice) -> As_Kind {
	if eq_ci(buf, sl.off, sl.len, "script")   { return .Script }
	if eq_ci(buf, sl.off, sl.len, "style")    { return .Style }
	if eq_ci(buf, sl.off, sl.len, "font")     { return .Font }
	if eq_ci(buf, sl.off, sl.len, "image")    { return .Image }
	if eq_ci(buf, sl.off, sl.len, "fetch")    { return .Fetch }
	if eq_ci(buf, sl.off, sl.len, "document") { return .Document }
	if eq_ci(buf, sl.off, sl.len, "worker")   { return .Worker }
	if sl.len > 0                             { return .Other }
	return .None
}

evaluate_early_hint :: proc "contextless" (e: ^Link_Entry) {
	is_preload := (e.rel_bits & (1 << u8(Rel_Mask.Preload))) != 0
	is_mod     := (e.rel_bits & (1 << u8(Rel_Mask.Modulepreload))) != 0
	is_preconn := (e.rel_bits & (1 << u8(Rel_Mask.Preconnect))) != 0

	if e.uri.len == 0 || (!is_preload && !is_mod && !is_preconn) {
		e.valid_for_103 = false
		return
	}

	if is_preload {
		// RFC 8288 + HTML Preload: `as=` must be valid known destination; fonts require crossorigin
		if e.as_kind == .None || e.as_kind == .Other {
			e.valid_for_103 = false
			return
		}
		if e.as_kind == .Font && e.crossorigin == .None {
			e.valid_for_103 = false
			return
		}
		if e.as_kind == .Fetch && e.crossorigin == .None {
			e.valid_for_103 = false
			return
		}
	}

	// Score for priority ordering of 103 Early Hints emission
	score: i32 = 100
	if is_preload || is_mod {
		switch e.as_kind {
		case .Style:    score = 500
		case .Font:     score = 450
		case .Script:   score = 400
		case .Fetch:    score = 320
		case .Image:    score = 260
		case .Worker:   score = 240
		case .Document: score = 200
		case .None, .Other:
			if is_mod { score = 410 } else { score = 150 }
		}
	} else if is_preconn {
		score = 300
	}

	switch e.priority {
	case .High: score += 200
	case .Low:  score -= 120
	case .Auto:
	}

	if e.nopush {
		score += 5
	}

	e.valid_for_103 = true
	e.hint_score = score
}

parse_link_header :: proc "contextless" (header: []u8, list: ^Link_List) {
	list.count = 0
	list.hint_n = 0
	list.out_len = 0

	n := len(header)
	pos := 0

	for pos < n && list.count < MAX_LINKS {
		pos = skip_ows(header, pos)
		if pos >= n {
			break
		}
		if header[pos] == ',' {
			pos += 1
			continue
		}
		if header[pos] != '<' {
			// Skip malformed link entry until next comma outside quotes
			for pos < n && header[pos] != ',' {
				pos += 1
			}
			continue
		}

		uri_start := pos + 1
		uri_end := simd_find_byte(header, uri_start, '>')
		if uri_end < 0 {
			break
		}

		entry := Link_Entry{}
		entry.uri = trim_slice(header, uri_start, uri_end)
		pos = uri_end + 1

		// Parse semicolon-separated link-params until ',' or EOF
		for pos < n {
			pos = skip_ows(header, pos)
			if pos >= n || header[pos] == ',' {
				if pos < n && header[pos] == ',' {
					pos += 1
				}
				break
			}
			if header[pos] != ';' {
				pos += 1
				continue
			}
			pos += 1 // consume ';'
			pos = skip_ows(header, pos)

			// Scan parameter name up to '=', ';', or ','
			name_start := pos
			for pos < n && header[pos] != '=' && header[pos] != ';' && header[pos] != ',' {
				pos += 1
			}
			pname := trim_slice(header, name_start, pos)

			pval := Slice{off = 0, len = 0}
			has_val := false
			if pos < n && header[pos] == '=' {
				has_val = true
				pos += 1
				pos = skip_ows(header, pos)
				if pos < n && header[pos] == '"' {
					pos += 1
					val_start := pos
					for pos < n {
						if header[pos] == '\\' && pos + 1 < n {
							pos += 2
							continue
						}
						if header[pos] == '"' {
							break
						}
						pos += 1
					}
					pval = Slice{off = u16(val_start), len = u16(pos - val_start)}
					if pos < n && header[pos] == '"' {
						pos += 1
					}
				} else {
					val_start := pos
					next := simd_find_param_delim(header, pos)
					pos = next
					pval = trim_slice(header, val_start, pos)
				}
			}

			if eq_ci(header, pname.off, pname.len, "rel") && has_val {
				entry.rel_bits |= parse_rel_tokens(header, pval)
			} else if eq_ci(header, pname.off, pname.len, "as") && has_val {
				entry.as_kind = parse_as_kind(header, pval)
			} else if eq_ci(header, pname.off, pname.len, "crossorigin") {
				if !has_val || pval.len == 0 || eq_ci(header, pval.off, pval.len, "anonymous") {
					entry.crossorigin = .Anonymous
				} else if eq_ci(header, pval.off, pval.len, "use-credentials") {
					entry.crossorigin = .Use_Credentials
				}
			} else if eq_ci(header, pname.off, pname.len, "fetchpriority") && has_val {
				if eq_ci(header, pval.off, pval.len, "high") {
					entry.priority = .High
				} else if eq_ci(header, pval.off, pval.len, "low") {
					entry.priority = .Low
				} else {
					entry.priority = .Auto
				}
			} else if eq_ci(header, pname.off, pname.len, "nopush") {
				entry.nopush = true
			} else if eq_ci(header, pname.off, pname.len, "type") && has_val {
				entry.has_type = true
				entry.mime_type = pval
			} else if eq_ci(header, pname.off, pname.len, "media") && has_val {
				entry.has_media = true
				entry.media = pval
			} else if eq_ci(header, pname.off, pname.len, "integrity") && has_val {
				entry.has_integrity = true
			}
		}

		evaluate_early_hint(&entry)
		list.entries[list.count] = entry
		if entry.valid_for_103 && list.hint_n < MAX_HINTS {
			list.sorted[list.hint_n] = list.count
			list.hint_n += 1
		}
		list.count += 1
	}

	// Insertion-sort Early Hints indices by descending hint_score (stable)
	for i := 1; i < list.hint_n; i += 1 {
		idx := list.sorted[i]
		sc := list.entries[idx].hint_score
		j := i - 1
		for j >= 0 && list.entries[list.sorted[j]].hint_score < sc {
			list.sorted[j + 1] = list.sorted[j]
			j -= 1
		}
		list.sorted[j + 1] = idx
	}
}

append_str :: proc "contextless" (list: ^Link_List, s: string) {
	for i := 0; i < len(s) && list.out_len < OUT_BUF_CAP; i += 1 {
		list.out_buf[list.out_len] = s[i]
		list.out_len += 1
	}
}

append_slice :: proc "contextless" (list: ^Link_List, src: []u8, sl: Slice) {
	s := int(sl.off)
	n := int(sl.len)
	for i := 0; i < n && list.out_len < OUT_BUF_CAP; i += 1 {
		list.out_buf[list.out_len] = src[s + i]
		list.out_len += 1
	}
}

emit_early_hints :: proc "contextless" (src: []u8, list: ^Link_List) {
	list.out_len = 0
	if list.hint_n == 0 {
		return
	}
	append_str(list, "HTTP/1.1 103 Early Hints\r\n")
	for k := 0; k < list.hint_n; k += 1 {
		e := &list.entries[list.sorted[k]]
		append_str(list, "Link: <")
		append_slice(list, src, e.uri)
		append_str(list, ">; rel=")
		if (e.rel_bits & (1 << u8(Rel_Mask.Preload))) != 0 {
			append_str(list, "preload")
		} else if (e.rel_bits & (1 << u8(Rel_Mask.Modulepreload))) != 0 {
			append_str(list, "modulepreload")
		} else {
			append_str(list, "preconnect")
		}
		if e.as_kind != .None {
			append_str(list, "; as=")
			switch e.as_kind {
			case .Script:   append_str(list, "script")
			case .Style:    append_str(list, "style")
			case .Font:     append_str(list, "font")
			case .Image:    append_str(list, "image")
			case .Fetch:    append_str(list, "fetch")
			case .Document: append_str(list, "document")
			case .Worker:   append_str(list, "worker")
			case .Other:    append_str(list, "other")
			case .None:
			}
		}
		switch e.crossorigin {
		case .Anonymous:       append_str(list, "; crossorigin")
		case .Use_Credentials: append_str(list, "; crossorigin=use-credentials")
		case .None:
		}
		switch e.priority {
		case .High: append_str(list, "; fetchpriority=high")
		case .Low:  append_str(list, "; fetchpriority=low")
		case .Auto:
		}
		append_str(list, "\r\n")
	}
	append_str(list, "\r\n")
}
