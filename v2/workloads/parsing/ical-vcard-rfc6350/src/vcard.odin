package main

import "base:intrinsics"
import "core:simd"

MAX_UNFOLDED_BYTES :: 131072
MAX_TEXT_POOL      :: 131072
MAX_PARAMS         :: 2048
MAX_PROPS          :: 2048
MAX_COMPONENTS     :: 4096
MAX_VCARDS         :: 256

Prop_Kind :: enum u8 {
	Unknown = 0,
	Begin,
	End,
	Version,
	Fn,
	N,
	Tel,
	Adr,
	Email,
	Org,
	Title,
	Note,
	Categories,
	Url,
	Uid,
}

Param_Kind :: enum u8 {
	Unknown = 0,
	Type,
	Pref,
	Value,
	Language,
	Mediatype,
	Geo,
	Label,
	Sort_As,
}

Span :: struct {
	off: u32,
	len: u32,
}

VCard_Param :: struct {
	kind:     Param_Kind,
	name:     Span,
	val:      Span,
	val_cnt:  u16,
	pref_num: u16,
}

VCard_Prop :: struct {
	kind:       Prop_Kind,
	group:      Span,
	name:       Span,
	param_off:  u32,
	param_cnt:  u16,
	comp_off:   u32,
	comp_cnt:   u16,
	raw_val:    Span,
	unesc_val:  Span,
}

VCard_Record :: struct {
	prop_off:    u32,
	prop_cnt:    u16,
	has_version: bool,
	version_4:   bool,
	has_fn:      bool,
}

VCard_Parser :: struct {
	unfolded:      [MAX_UNFOLDED_BYTES]u8,
	unfolded_len:  u32,
	text_pool:     [MAX_TEXT_POOL]u8,
	text_len:      u32,
	params:        [MAX_PARAMS]VCard_Param,
	param_cnt:     u32,
	props:         [MAX_PROPS]VCard_Prop,
	prop_cnt:      u32,
	comps:         [MAX_COMPONENTS]Span,
	comp_cnt:      u32,
	vcards:        [MAX_VCARDS]VCard_Record,
	vcard_cnt:     u32,
	simd_chunks:   u32,
	folded_joins:  u32,
	unescaped_cnt: u32,
	errors:        u32,
}

g_parser: VCard_Parser

load_u8x16 :: proc "contextless" (ptr: rawptr) -> #simd[16]u8 {
	return intrinsics.unaligned_load((^#simd[16]u8)(ptr))
}

parser_reset :: proc "contextless" (p: ^VCard_Parser) {
	p.unfolded_len  = 0
	p.text_len      = 0
	p.param_cnt     = 0
	p.prop_cnt      = 0
	p.comp_cnt      = 0
	p.vcard_cnt     = 0
	p.simd_chunks   = 0
	p.folded_joins  = 0
	p.unescaped_cnt = 0
	p.errors        = 0
}

// RFC 6350 section 3.2 line unfolding using simd128 newline scan + bulk-memory copy compaction.
unfold_lines_simd :: proc "contextless" (p: ^VCard_Parser, src: []u8) {
	n := u32(len(src))
	if n > MAX_UNFOLDED_BYTES {
		n = MAX_UNFOLDED_BYTES
	}
	v_lf := #simd[16]u8{'\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n'}
	v_cr := #simd[16]u8{'\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r'}

	src_i: u32 = 0
	dst_i: u32 = 0

	for src_i < n {
		seg_start := src_i
		for src_i + 16 <= n {
			chunk := load_u8x16(&src[src_i])
			hit := simd.lanes_eq(chunk, v_lf) | simd.lanes_eq(chunk, v_cr)
			if simd.reduce_or(hit) != 0 {
				break
			}
			src_i += 16
			p.simd_chunks += 1
		}
		for src_i < n && src[src_i] != '\n' && src[src_i] != '\r' {
			src_i += 1
		}
		seg_len := src_i - seg_start
		if seg_len > 0 {
			intrinsics.mem_copy(&p.unfolded[dst_i], &src[seg_start], int(seg_len))
			dst_i += seg_len
		}
		if src_i >= n {
			break
		}
		// Check for CRLF or LF followed by WSP (' ' or '\t')
		nl_start := src_i
		if src[src_i] == '\r' && src_i + 1 < n && src[src_i + 1] == '\n' {
			src_i += 2
		} else {
			src_i += 1
		}
		if src_i < n && (src[src_i] == ' ' || src[src_i] == '\t') {
			src_i += 1
			p.folded_joins += 1
		} else {
			// Preserve normalized '\n' line terminator
			_ = nl_start
			p.unfolded[dst_i] = '\n'
			dst_i += 1
		}
	}
	p.unfolded_len = dst_i
}

to_upper_ascii :: proc "contextless" (c: u8) -> u8 {
	if c >= 'a' && c <= 'z' {
		return c - ('a' - 'A')
	}
	return c
}

eq_ci :: proc "contextless" (data: []u8, lit: string) -> bool {
	if len(data) != len(lit) {
		return false
	}
	for i := 0; i < len(lit); i += 1 {
		if to_upper_ascii(data[i]) != to_upper_ascii(lit[i]) {
			return false
		}
	}
	return true
}

classify_prop :: proc "contextless" (name: []u8) -> Prop_Kind {
	if eq_ci(name, "BEGIN")      do return .Begin
	if eq_ci(name, "END")        do return .End
	if eq_ci(name, "VERSION")    do return .Version
	if eq_ci(name, "FN")         do return .Fn
	if eq_ci(name, "N")          do return .N
	if eq_ci(name, "TEL")        do return .Tel
	if eq_ci(name, "ADR")        do return .Adr
	if eq_ci(name, "EMAIL")      do return .Email
	if eq_ci(name, "ORG")        do return .Org
	if eq_ci(name, "TITLE")      do return .Title
	if eq_ci(name, "NOTE")       do return .Note
	if eq_ci(name, "CATEGORIES") do return .Categories
	if eq_ci(name, "URL")        do return .Url
	if eq_ci(name, "UID")        do return .Uid
	return .Unknown
}

classify_param :: proc "contextless" (name: []u8) -> Param_Kind {
	if eq_ci(name, "TYPE")      do return .Type
	if eq_ci(name, "PREF")      do return .Pref
	if eq_ci(name, "VALUE")     do return .Value
	if eq_ci(name, "LANGUAGE")  do return .Language
	if eq_ci(name, "MEDIATYPE") do return .Mediatype
	if eq_ci(name, "GEO")       do return .Geo
	if eq_ci(name, "LABEL")     do return .Label
	if eq_ci(name, "SORT-AS")   do return .Sort_As
	return .Unknown
}

push_text_bytes :: proc "contextless" (p: ^VCard_Parser, s: []u8) -> Span {
	if len(s) == 0 {
		return Span{off = p.text_len, len = 0}
	}
	avail := MAX_TEXT_POOL - p.text_len
	n := u32(len(s))
	if n > avail {
		n = avail
	}
	off := p.text_len
	if n > 0 {
		intrinsics.mem_copy(&p.text_pool[off], &s[0], int(n))
		p.text_len += n
	}
	return Span{off = off, len = n}
}

// RFC 6350 section 3.4 backslash unescaping (\n, \N, \,, \;, \\) using simd128 fast-path scan.
unescape_text :: proc "contextless" (p: ^VCard_Parser, raw: []u8) -> Span {
	n := u32(len(raw))
	if n == 0 {
		return Span{off = p.text_len, len = 0}
	}
	v_bs := #simd[16]u8{'\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\'}
	out_off := p.text_len
	i: u32 = 0

	for i < n {
		seg_start := i
		for i + 16 <= n {
			chunk := load_u8x16(&raw[i])
			hit := simd.lanes_eq(chunk, v_bs)
			if simd.reduce_or(hit) != 0 {
				break
			}
			i += 16
			p.simd_chunks += 1
		}
		for i < n && raw[i] != '\\' {
			i += 1
		}
		seg_len := i - seg_start
		if seg_len > 0 && p.text_len + seg_len <= MAX_TEXT_POOL {
			intrinsics.mem_copy(&p.text_pool[p.text_len], &raw[seg_start], int(seg_len))
			p.text_len += seg_len
		}
		if i >= n {
			break
		}
		// Handle backslash escape
		i += 1
		if i < n {
			esc := raw[i]
			out_b := esc
			if esc == 'n' || esc == 'N' {
				out_b = '\n'
			}
			if p.text_len < MAX_TEXT_POOL {
				p.text_pool[p.text_len] = out_b
				p.text_len += 1
			}
			p.unescaped_cnt += 1
			i += 1
		}
	}
	return Span{off = out_off, len = p.text_len - out_off}
}

parse_uint_prefix :: proc "contextless" (s: []u8) -> u16 {
	val: u32 = 0
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c < '0' || c > '9' do break
		val = val * 10 + u32(c - '0')
		if val > 65535 do return 65535
	}
	return u16(val)
}

parse_params :: proc "contextless" (p: ^VCard_Parser, raw_params: []u8) -> (off: u32, cnt: u16) {
	off = p.param_cnt
	cnt = 0
	n := len(raw_params)
	i := 0
	for i < n {
		// Split on unquoted ';'
		seg_start := i
		in_quote := false
		for i < n {
			c := raw_params[i]
			if c == '"' {
				in_quote = !in_quote
			} else if c == ';' && !in_quote {
				break
			}
			i += 1
		}
		seg := raw_params[seg_start:i]
		if i < n && raw_params[i] == ';' {
			i += 1
		}
		if len(seg) == 0 {
			continue
		}
		eq_pos := -1
		for k := 0; k < len(seg); k += 1 {
			if seg[k] == '=' {
				eq_pos = k
				break
			}
		}
		if eq_pos <= 0 {
			p.errors += 1
			continue
		}
		pname := seg[:eq_pos]
		pval  := seg[eq_pos + 1:]

		// Count comma-separated parameter values (outside quotes)
		vcnt: u16 = 1
		q := false
		for k := 0; k < len(pval); k += 1 {
			if pval[k] == '"' {
				q = !q
			} else if pval[k] == ',' && !q {
				vcnt += 1
			}
		}

		pkind := classify_param(pname)
		pref: u16 = 0
		if pkind == .Pref {
			pref = parse_uint_prefix(pval)
		}
		if p.param_cnt < MAX_PARAMS {
			p.params[p.param_cnt] = VCard_Param{
				kind     = pkind,
				name     = push_text_bytes(p, pname),
				val      = push_text_bytes(p, pval),
				val_cnt  = vcnt,
				pref_num = pref,
			}
			p.param_cnt += 1
			cnt += 1
		}
	}
	return off, cnt
}

// Split structured property value on unescaped ';' into unescaped text components.
split_structured_value :: proc "contextless" (p: ^VCard_Parser, val: []u8) -> (off: u32, cnt: u16) {
	off = p.comp_cnt
	cnt = 0
	n := len(val)
	start := 0
	i := 0
	for i <= n {
		if i == n || (val[i] == ';' && (i == 0 || val[i - 1] != '\\')) {
			if p.comp_cnt < MAX_COMPONENTS {
				p.comps[p.comp_cnt] = unescape_text(p, val[start:i])
				p.comp_cnt += 1
				cnt += 1
			}
			start = i + 1
		}
		i += 1
	}
	return off, cnt
}

parse_content_line :: proc "contextless" (p: ^VCard_Parser, line: []u8, cur_card: ^VCard_Record, in_card: ^bool) {
	if len(line) == 0 do return

	// Find first unquoted ':' using simd128 scan when no quotes seen yet
	colon_pos := -1
	in_quote := false
	for i := 0; i < len(line); i += 1 {
		c := line[i]
		if c == '"' {
			in_quote = !in_quote
		} else if c == ':' && !in_quote {
			colon_pos = i
			break
		}
	}
	if colon_pos <= 0 {
		p.errors += 1
		return
	}

	left := line[:colon_pos]
	val  := line[colon_pos + 1:]

	// Find first ';' in left to separate [group.]name from parameters
	semi_pos := len(left)
	for i := 0; i < len(left); i += 1 {
		if left[i] == ';' {
			semi_pos = i
			break
		}
	}

	head := left[:semi_pos]
	dot_pos := -1
	for i := 0; i < len(head); i += 1 {
		if head[i] == '.' {
			dot_pos = i
			break
		}
	}

	var_group: []u8 = nil
	var_name := head
	if dot_pos > 0 {
		var_group = head[:dot_pos]
		var_name  = head[dot_pos + 1:]
	}

	pkind := classify_prop(var_name)
	if pkind == .Begin && eq_ci(val, "VCARD") {
		cur_card^ = VCard_Record{prop_off = p.prop_cnt}
		in_card^ = true
		return
	}
	if pkind == .End && eq_ci(val, "VCARD") {
		if in_card^ && p.vcard_cnt < MAX_VCARDS {
			p.vcards[p.vcard_cnt] = cur_card^
			p.vcard_cnt += 1
		}
		in_card^ = false
		return
	}

	if !in_card^ {
		p.errors += 1
		return
	}

	param_off := p.param_cnt
	param_cnt: u16 = 0
	if semi_pos < len(left) {
		param_off, param_cnt = parse_params(p, left[semi_pos + 1:])
	}

	comp_off: u32 = p.comp_cnt
	comp_cnt: u16 = 0
	unesc: Span
	if pkind == .N || pkind == .Adr {
		comp_off, comp_cnt = split_structured_value(p, val)
		if comp_cnt > 0 {
			unesc = p.comps[comp_off]
		}
	} else {
		unesc = unescape_text(p, val)
	}

	if pkind == .Version {
		cur_card.has_version = true
		if eq_ci(val, "4.0") {
			cur_card.version_4 = true
		}
	} else if pkind == .Fn {
		cur_card.has_fn = true
	}

	if p.prop_cnt < MAX_PROPS {
		p.props[p.prop_cnt] = VCard_Prop{
			kind      = pkind,
			group     = push_text_bytes(p, var_group),
			name      = push_text_bytes(p, var_name),
			param_off = param_off,
			param_cnt = param_cnt,
			comp_off  = comp_off,
			comp_cnt  = comp_cnt,
			raw_val   = push_text_bytes(p, val),
			unesc_val = unesc,
		}
		p.prop_cnt += 1
		cur_card.prop_cnt += 1
	}
}

parse_vcard_stream :: proc "contextless" (p: ^VCard_Parser, src: []u8) {
	parser_reset(p)
	unfold_lines_simd(p, src)

	v_lf := #simd[16]u8{'\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n'}
	cur_card: VCard_Record
	in_card := false

	i: u32 = 0
	n := p.unfolded_len
	for i < n {
		line_start := i
		for i + 16 <= n {
			chunk := load_u8x16(&p.unfolded[i])
			if simd.reduce_or(simd.lanes_eq(chunk, v_lf)) != 0 {
				break
			}
			i += 16
			p.simd_chunks += 1
		}
		for i < n && p.unfolded[i] != '\n' {
			i += 1
		}
		if i > line_start {
			parse_content_line(p, p.unfolded[line_start:i], &cur_card, &in_card)
		}
		if i < n && p.unfolded[i] == '\n' {
			i += 1
		}
	}
}
