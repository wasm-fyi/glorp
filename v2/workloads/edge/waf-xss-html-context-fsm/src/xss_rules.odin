package main

Rule_Bit :: enum u64 {
	DangerousTag       = 0,
	EventHandlerAttr   = 1,
	JsUriScheme        = 2,
	VbsUriScheme       = 3,
	DataHtmlSvgUri     = 4,
	MetaRefreshXss     = 5,
	CssExpression      = 6,
	CssImportBinding   = 7,
	ScriptSinkCall     = 8,
	SrcdocPayload      = 9,
	SvgDangerousChild  = 10,
}

Scan_Report :: struct {
	risk_score:           u32,
	findings_count:       u32,
	tag_count:            u32,
	attr_count:           u32,
	entity_decoded_count: u32,
	rule_mask:            u64,
	blocked:              bool,
}

add_finding :: proc "contextless" (rep: ^Scan_Report, rule: Rule_Bit, weight: u32) {
	rep.rule_mask |= (1 << u64(rule))
	rep.findings_count += 1
	rep.risk_score += weight
	if rep.risk_score >= 50 {
		rep.blocked = true
	}
}

has_prefix :: proc "contextless" (hay: []u8, prefix: string) -> bool {
	pb := transmute([]u8)prefix
	if len(hay) < len(pb) {
		return false
	}
	return simd_memeq(hay[:len(pb)], pb)
}

contains_sub :: proc "contextless" (hay: []u8, needle: string) -> bool {
	nb := transmute([]u8)needle
	if len(nb) == 0 || len(hay) < len(nb) {
		return false
	}
	limit := len(hay) - len(nb)
	for i := 0; i <= limit; i += 1 {
		if simd_memeq(hay[i : i + len(nb)], nb) {
			return true
		}
	}
	return false
}

// Strips ASCII control/whitespace characters and folds ASCII to lowercase for URI scheme inspection.
normalize_uri_scheme :: proc "contextless" (raw: []u8, dst: []u8, rep: ^Scan_Report) -> int {
	decoded: [MAX_VAL_LEN]u8
	dlen, ecount := decode_html_entities(raw, decoded[:], true)
	rep.entity_decoded_count += ecount

	lower: [MAX_VAL_LEN]u8
	ascii_tolower_simd(lower[:dlen], decoded[:dlen])

	out_len := 0
	for i := 0; i < dlen && out_len < len(dst); i += 1 {
		c := lower[i]
		// Browsers strip ASCII tabs, newlines, CR, and leading/embedded control chars in URL schemes
		if c <= 0x20 || c == 0x7F {
			continue
		}
		dst[out_len] = c
		out_len += 1
	}
	return out_len
}

is_uri_attr :: proc "contextless" (name: []u8) -> bool {
	return eq_lit(name, "href") || eq_lit(name, "src") || eq_lit(name, "action") ||
		eq_lit(name, "formaction") || eq_lit(name, "data") || eq_lit(name, "poster") ||
		eq_lit(name, "background") || eq_lit(name, "xlink:href") || eq_lit(name, "cite") ||
		eq_lit(name, "codebase") || eq_lit(name, "longdesc") || eq_lit(name, "srcset")
}

check_uri_value :: proc "contextless" (raw: []u8, rep: ^Scan_Report) {
	norm: [MAX_VAL_LEN]u8
	nlen := normalize_uri_scheme(raw, norm[:], rep)
	if nlen == 0 {
		return
	}
	s := norm[:nlen]

	// Also handle comma-separated srcset candidates
	start := 0
	for pos := 0; pos <= nlen; pos += 1 {
		if pos == nlen || s[pos] == ',' {
			cand := s[start:pos]
			if has_prefix(cand, "javascript:") {
				add_finding(rep, .JsUriScheme, 90)
			} else if has_prefix(cand, "vbscript:") || has_prefix(cand, "livescript:") {
				add_finding(rep, .VbsUriScheme, 85)
			} else if has_prefix(cand, "data:text/html") || has_prefix(cand, "data:image/svg+xml") || has_prefix(cand, "data:application/xhtml+xml") {
				add_finding(rep, .DataHtmlSvgUri, 80)
			}
			start = pos + 1
		}
	}
}

eval_css_xss :: proc "contextless" (raw: []u8, rep: ^Scan_Report) {
	// Decode CSS \xx hex escapes, strip /* ... */ comments and whitespace, fold lowercase
	clean: [MAX_VAL_LEN]u8
	clen := 0
	n := len(raw)
	i := 0
	for i < n && clen < MAX_VAL_LEN {
		if raw[i] == '/' && i + 1 < n && raw[i + 1] == '*' {
			i += 2
			for i + 1 < n && !(raw[i] == '*' && raw[i + 1] == '/') {
				i += 1
			}
			i += 2
			continue
		}
		if raw[i] == '\\' && i + 1 < n {
			// Parse up to 6 hex digits
			val: u32 = 0
			digits := 0
			j := i + 1
			for j < n && digits < 6 {
				c := raw[j]
				d: u32 = 0xFF
				if c >= '0' && c <= '9' { d = u32(c - '0') }
				else if c >= 'a' && c <= 'f' { d = u32(c - 'a' + 10) }
				else if c >= 'A' && c <= 'F' { d = u32(c - 'A' + 10) }
				else { break }
				val = (val << 4) | d
				digits += 1
				j += 1
			}
			if digits > 0 {
				if j < n && is_html_ws(raw[j]) {
					j += 1
				}
				if val >= 0x21 && val <= 0x7E {
					clean[clen] = to_lower_byte(u8(val))
					clen += 1
				}
				i = j
				continue
			}
		}
		c := raw[i]
		if !is_html_ws(c) && c != 0 {
			clean[clen] = to_lower_byte(c)
			clen += 1
		}
		i += 1
	}

	s := clean[:clen]
	if contains_sub(s, "expression(") {
		add_finding(rep, .CssExpression, 85)
	}
	if contains_sub(s, "javascript:") || contains_sub(s, "vbscript:") {
		add_finding(rep, .JsUriScheme, 85)
	}
	if contains_sub(s, "-moz-binding:") || contains_sub(s, "@import") || contains_sub(s, "behavior:") {
		add_finding(rep, .CssImportBinding, 65)
	}
}

eval_script_body_xss :: proc "contextless" (body: []u8, rep: ^Scan_Report) {
	// Mini JS lexical filter stripping comments and strings before sink matching
	stripped: [1024]u8
	slen := 0
	n := len(body)
	i := 0
	for i < n && slen < len(stripped) {
		c := body[i]
		if c == '/' && i + 1 < n {
			if body[i + 1] == '/' {
				i += 2
				for i < n && body[i] != '\n' { i += 1 }
				continue
			}
			if body[i + 1] == '*' {
				i += 2
				for i + 1 < n && !(body[i] == '*' && body[i + 1] == '/') { i += 1 }
				i += 2
				continue
			}
		}
		if c == '"' || c == '\'' || c == '`' {
			q := c
			i += 1
			for i < n {
				if body[i] == '\\' {
					i += 2
					continue
				}
				if body[i] == q {
					i += 1
					break
				}
				i += 1
			}
			stripped[slen] = ' '
			slen += 1
			continue
		}
		stripped[slen] = to_lower_byte(c)
		slen += 1
		i += 1
	}

	s := stripped[:slen]
	if contains_sub(s, "eval(") || contains_sub(s, "function(") ||
	   contains_sub(s, "document.cookie") || contains_sub(s, "document.write") ||
	   contains_sub(s, ".innerhtml") || contains_sub(s, ".outerhtml") ||
	   contains_sub(s, "alert(") || contains_sub(s, "window.location") {
		add_finding(rep, .ScriptSinkCall, 75)
	}
}

eval_tag_xss :: proc "contextless" (tag: ^Tag_Token, ns: Namespace_Kind, rep: ^Scan_Report, depth: int) {
	if tag.is_end {
		return
	}
	name := tag.name_buf[:tag.name_len]

	if eq_lit(name, "script") || eq_lit(name, "iframe") || eq_lit(name, "object") ||
	   eq_lit(name, "embed") || eq_lit(name, "applet") || eq_lit(name, "base") ||
	   eq_lit(name, "frame") || eq_lit(name, "frameset") {
		add_finding(rep, .DangerousTag, 70)
	}

	if ns == .SVG && (eq_lit(name, "animate") || eq_lit(name, "set") || eq_lit(name, "handler") || eq_lit(name, "foreignobject")) {
		add_finding(rep, .SvgDangerousChild, 40)
	}

	is_meta := eq_lit(name, "meta")
	meta_refresh := false
	meta_content_idx := -1

	for idx := 0; idx < tag.attr_count; idx += 1 {
		a := &tag.attrs[idx]
		aname := a.name_buf[:a.name_len]
		aval := a.val_buf[:a.val_len]

		// Event handlers: on* (at least 3 chars, starts with "on", alphabetic 3rd char)
		if len(aname) >= 3 && aname[0] == 'o' && aname[1] == 'n' && is_alpha_byte(aname[2]) {
			add_finding(rep, .EventHandlerAttr, 95)
		}

		if is_uri_attr(aname) {
			check_uri_value(aval, rep)
		} else if eq_lit(aname, "style") {
			eval_css_xss(aval, rep)
		} else if eq_lit(aname, "srcdoc") && depth < 3 {
			decoded: [MAX_VAL_LEN]u8
			dlen, ecount := decode_html_entities(aval, decoded[:], true)
			rep.entity_decoded_count += ecount
			if dlen > 0 {
				add_finding(rep, .SrcdocPayload, 30)
				sub_tok: Tokenizer
				run_html_tokenizer(&sub_tok, decoded[:dlen], rep, depth + 1)
			}
		}

		if is_meta {
			if eq_lit(aname, "http-equiv") {
				norm: [64]u8
				nlen := normalize_uri_scheme(aval, norm[:], rep)
				if eq_lit(norm[:nlen], "refresh") {
					meta_refresh = true
				}
			} else if eq_lit(aname, "content") {
				meta_content_idx = idx
			}
		}
	}

	if meta_refresh && meta_content_idx >= 0 {
		aval := tag.attrs[meta_content_idx].val_buf[:tag.attrs[meta_content_idx].val_len]
		norm: [MAX_VAL_LEN]u8
		nlen := normalize_uri_scheme(aval, norm[:], rep)
		if contains_sub(norm[:nlen], "url=javascript:") || contains_sub(norm[:nlen], "url=data:text/html") {
			add_finding(rep, .MetaRefreshXss, 90)
		}
	}
}

scan_html_xss :: proc "contextless" (input: []u8) -> Scan_Report {
	rep: Scan_Report
	tok: Tokenizer
	run_html_tokenizer(&tok, input, &rep, 0)
	return rep
}
