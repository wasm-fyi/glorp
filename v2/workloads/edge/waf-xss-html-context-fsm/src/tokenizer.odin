package main

Tok_State :: enum u8 {
	Data,
	TagOpen,
	EndTagOpen,
	TagName,
	BeforeAttrName,
	AttrName,
	AfterAttrName,
	BeforeAttrValue,
	AttrValueDouble,
	AttrValueSingle,
	AttrValueUnquoted,
	AfterAttrValueQuoted,
	SelfClosingStartTag,
	BogusComment,
	CommentStart,
	Comment,
	CommentEndDash,
	CommentEnd,
	ScriptData,
	ScriptDataLessThan,
	ScriptDataEndTagOpen,
	ScriptDataEndTagName,
	RawText,
	RawTextLessThan,
	RawTextEndTagOpen,
	RawTextEndTagName,
	RCDATA,
	RCDATALessThan,
	RCDATAEndTagOpen,
	RCDATAEndTagName,
}

Namespace_Kind :: enum u8 {
	HTML,
	SVG,
	MathML,
}

MAX_ATTRS :: 24
MAX_NAME_LEN :: 64
MAX_VAL_LEN :: 512
MAX_CTX_DEPTH :: 32

Attr_Entry :: struct {
	name_buf: [MAX_NAME_LEN]u8,
	name_len: int,
	val_buf:  [MAX_VAL_LEN]u8,
	val_len:  int,
}

Tag_Token :: struct {
	name_buf:     [MAX_NAME_LEN]u8,
	name_len:     int,
	is_end:       bool,
	self_closing: bool,
	attrs:        [MAX_ATTRS]Attr_Entry,
	attr_count:   int,
}

Ctx_Frame :: struct {
	tag_buf: [MAX_NAME_LEN]u8,
	tag_len: int,
	ns:      Namespace_Kind,
}

Tokenizer :: struct {
	state:        Tok_State,
	tag:          Tag_Token,
	ctx_stack:    [MAX_CTX_DEPTH]Ctx_Frame,
	ctx_depth:    int,
	raw_tag_buf:  [MAX_NAME_LEN]u8,
	raw_tag_len:  int,
	temp_buf:     [MAX_NAME_LEN]u8,
	temp_len:     int,
	cur_ns:       Namespace_Kind,
	tag_count:    u32,
	attr_count:   u32,
}

is_html_ws :: #force_inline proc "contextless" (c: u8) -> bool {
	return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f'
}

to_lower_byte :: #force_inline proc "contextless" (c: u8) -> u8 {
	if c >= 'A' && c <= 'Z' {
		return c + 32
	}
	return c
}

is_alpha_byte :: #force_inline proc "contextless" (c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
}

eq_lit :: proc "contextless" (buf: []u8, lit: string) -> bool {
	lb := transmute([]u8)lit
	return simd_memeq(buf, lb)
}

tok_reset_tag :: proc "contextless" (t: ^Tokenizer, is_end: bool) {
	t.tag.name_len = 0
	t.tag.is_end = is_end
	t.tag.self_closing = false
	t.tag.attr_count = 0
}

tok_start_attr :: proc "contextless" (t: ^Tokenizer) {
	if t.tag.attr_count < MAX_ATTRS {
		idx := t.tag.attr_count
		t.tag.attrs[idx].name_len = 0
		t.tag.attrs[idx].val_len = 0
		t.tag.attr_count += 1
	}
}

tok_push_attr_name :: proc "contextless" (t: ^Tokenizer, c: u8) {
	if t.tag.attr_count == 0 || t.tag.attr_count > MAX_ATTRS {
		return
	}
	a := &t.tag.attrs[t.tag.attr_count - 1]
	if a.name_len < MAX_NAME_LEN {
		a.name_buf[a.name_len] = to_lower_byte(c)
		a.name_len += 1
	}
}

tok_push_attr_val :: proc "contextless" (t: ^Tokenizer, c: u8) {
	if t.tag.attr_count == 0 || t.tag.attr_count > MAX_ATTRS {
		return
	}
	a := &t.tag.attrs[t.tag.attr_count - 1]
	if a.val_len < MAX_VAL_LEN {
		a.val_buf[a.val_len] = c
		a.val_len += 1
	}
}

tok_push_ctx :: proc "contextless" (t: ^Tokenizer, name: []u8, ns: Namespace_Kind) {
	if t.ctx_depth >= MAX_CTX_DEPTH {
		return
	}
	f := &t.ctx_stack[t.ctx_depth]
	l := len(name)
	if l > MAX_NAME_LEN {
		l = MAX_NAME_LEN
	}
	for i := 0; i < l; i += 1 {
		f.tag_buf[i] = name[i]
	}
	f.tag_len = l
	f.ns = ns
	t.ctx_depth += 1
	t.cur_ns = ns
}

tok_pop_ctx :: proc "contextless" (t: ^Tokenizer, name: []u8) {
	for i := t.ctx_depth - 1; i >= 0; i -= 1 {
		f := &t.ctx_stack[i]
		if simd_memeq(f.tag_buf[:f.tag_len], name) {
			t.ctx_depth = i
			if t.ctx_depth > 0 {
				t.cur_ns = t.ctx_stack[t.ctx_depth - 1].ns
			} else {
				t.cur_ns = .HTML
			}
			return
		}
	}
}

is_void_element :: proc "contextless" (name: []u8) -> bool {
	return eq_lit(name, "area") || eq_lit(name, "base") || eq_lit(name, "br") ||
		eq_lit(name, "col") || eq_lit(name, "embed") || eq_lit(name, "hr") ||
		eq_lit(name, "img") || eq_lit(name, "input") || eq_lit(name, "link") ||
		eq_lit(name, "meta") || eq_lit(name, "param") || eq_lit(name, "source") ||
		eq_lit(name, "track") || eq_lit(name, "wbr")
}

// Emits a completed tag token, checks XSS rules, and transitions into ScriptData/RawText/RCDATA if applicable.
tok_emit_tag :: proc "contextless" (t: ^Tokenizer, rep: ^Scan_Report, depth: int) {
	t.tag_count += 1
	t.attr_count += u32(t.tag.attr_count)
	name := t.tag.name_buf[:t.tag.name_len]

	eval_tag_xss(&t.tag, t.cur_ns, rep, depth)

	if t.tag.is_end {
		tok_pop_ctx(t, name)
		t.state = .Data
		return
	}

	if eq_lit(name, "svg") {
		if !t.tag.self_closing {
			tok_push_ctx(t, name, .SVG)
		}
		t.state = .Data
		return
	}
	if eq_lit(name, "math") {
		if !t.tag.self_closing {
			tok_push_ctx(t, name, .MathML)
		}
		t.state = .Data
		return
	}
	if t.cur_ns == .SVG && (eq_lit(name, "foreignobject") || eq_lit(name, "desc") || eq_lit(name, "title")) {
		if !t.tag.self_closing {
			tok_push_ctx(t, name, .HTML)
		}
		t.state = .Data
		return
	}

	if eq_lit(name, "script") && !t.tag.self_closing {
		t.raw_tag_len = len(name)
		for i := 0; i < len(name); i += 1 { t.raw_tag_buf[i] = name[i] }
		tok_push_ctx(t, name, t.cur_ns)
		t.state = .ScriptData
		return
	}

	if !t.tag.self_closing && (eq_lit(name, "style") || eq_lit(name, "xmp") || eq_lit(name, "iframe") || eq_lit(name, "noembed") || eq_lit(name, "noframes") || eq_lit(name, "noscript")) {
		t.raw_tag_len = len(name)
		for i := 0; i < len(name); i += 1 { t.raw_tag_buf[i] = name[i] }
		tok_push_ctx(t, name, t.cur_ns)
		t.state = .RawText
		return
	}

	if !t.tag.self_closing && (eq_lit(name, "textarea") || eq_lit(name, "title")) {
		t.raw_tag_len = len(name)
		for i := 0; i < len(name); i += 1 { t.raw_tag_buf[i] = name[i] }
		tok_push_ctx(t, name, t.cur_ns)
		t.state = .RCDATA
		return
	}

	if !t.tag.self_closing && !is_void_element(name) {
		tok_push_ctx(t, name, t.cur_ns)
	}
	t.state = .Data
}

run_html_tokenizer :: proc "contextless" (t: ^Tokenizer, input: []u8, rep: ^Scan_Report, depth: int) {
	t.state = .Data
	t.ctx_depth = 0
	t.cur_ns = .HTML
	t.tag_count = 0
	t.attr_count = 0

	n := len(input)
	i := 0
	raw_start := 0

	for i < n {
		switch t.state {
		case .Data:
			next := find_next_data_delim(input, i)
			if next >= n {
				i = n
				break
			}
			c := input[next]
			i = next
			if c == '<' {
				t.state = .TagOpen
				i += 1
			} else if c == '&' {
				_, consumed, ok := decode_entity_at(input, i, false)
				if ok {
					rep.entity_decoded_count += 1
					i += consumed
				} else {
					i += 1
				}
			} else {
				i += 1
			}

		case .TagOpen:
			c := input[i]
			if c == '!' {
				if i + 2 < n && input[i + 1] == '-' && input[i + 2] == '-' {
					t.state = .Comment
					i += 3
				} else {
					t.state = .BogusComment
					i += 1
				}
			} else if c == '/' {
				t.state = .EndTagOpen
				i += 1
			} else if is_alpha_byte(c) {
				tok_reset_tag(t, false)
				t.tag.name_buf[0] = to_lower_byte(c)
				t.tag.name_len = 1
				t.state = .TagName
				i += 1
			} else if c == '?' {
				t.state = .BogusComment
				i += 1
			} else {
				t.state = .Data
			}

		case .EndTagOpen:
			c := input[i]
			if is_alpha_byte(c) {
				tok_reset_tag(t, true)
				t.tag.name_buf[0] = to_lower_byte(c)
				t.tag.name_len = 1
				t.state = .TagName
				i += 1
			} else if c == '>' {
				t.state = .Data
				i += 1
			} else {
				t.state = .BogusComment
				i += 1
			}

		case .TagName:
			c := input[i]
			if is_html_ws(c) {
				t.state = .BeforeAttrName
				i += 1
			} else if c == '/' {
				t.state = .SelfClosingStartTag
				i += 1
			} else if c == '>' {
				tok_emit_tag(t, rep, depth)
				if t.state == .ScriptData || t.state == .RawText || t.state == .RCDATA {
					raw_start = i + 1
				}
				i += 1
			} else {
				if t.tag.name_len < MAX_NAME_LEN {
					t.tag.name_buf[t.tag.name_len] = c == 0 ? '?' : to_lower_byte(c)
					t.tag.name_len += 1
				}
				i += 1
			}

		case .BeforeAttrName:
			c := input[i]
			if is_html_ws(c) || c == '/' {
				if c == '/' {
					t.state = .SelfClosingStartTag
				}
				i += 1
			} else if c == '>' {
				tok_emit_tag(t, rep, depth)
				if t.state == .ScriptData || t.state == .RawText || t.state == .RCDATA {
					raw_start = i + 1
				}
				i += 1
			} else {
				tok_start_attr(t)
				tok_push_attr_name(t, c)
				t.state = .AttrName
				i += 1
			}

		case .AttrName:
			c := input[i]
			if is_html_ws(c) {
				t.state = .AfterAttrName
				i += 1
			} else if c == '/' {
				t.state = .SelfClosingStartTag
				i += 1
			} else if c == '=' {
				t.state = .BeforeAttrValue
				i += 1
			} else if c == '>' {
				tok_emit_tag(t, rep, depth)
				if t.state == .ScriptData || t.state == .RawText || t.state == .RCDATA {
					raw_start = i + 1
				}
				i += 1
			} else {
				tok_push_attr_name(t, c)
				i += 1
			}

		case .AfterAttrName:
			c := input[i]
			if is_html_ws(c) {
				i += 1
			} else if c == '/' {
				t.state = .SelfClosingStartTag
				i += 1
			} else if c == '=' {
				t.state = .BeforeAttrValue
				i += 1
			} else if c == '>' {
				tok_emit_tag(t, rep, depth)
				if t.state == .ScriptData || t.state == .RawText || t.state == .RCDATA {
					raw_start = i + 1
				}
				i += 1
			} else {
				tok_start_attr(t)
				tok_push_attr_name(t, c)
				t.state = .AttrName
				i += 1
			}

		case .BeforeAttrValue:
			c := input[i]
			if is_html_ws(c) {
				i += 1
			} else if c == '"' {
				t.state = .AttrValueDouble
				i += 1
			} else if c == '\'' {
				t.state = .AttrValueSingle
				i += 1
			} else if c == '>' {
				tok_emit_tag(t, rep, depth)
				if t.state == .ScriptData || t.state == .RawText || t.state == .RCDATA {
					raw_start = i + 1
				}
				i += 1
			} else {
				tok_push_attr_val(t, c)
				t.state = .AttrValueUnquoted
				i += 1
			}

		case .AttrValueDouble, .AttrValueSingle:
			q: u8 = t.state == .AttrValueDouble ? '"' : '\''
			next := find_next_attr_delim(input, i, q)
			for k := i; k < next; k += 1 {
				tok_push_attr_val(t, input[k])
			}
			i = next
			if i >= n {
				break
			}
			if input[i] == q {
				t.state = .AfterAttrValueQuoted
				i += 1
			} else if input[i] == '&' {
				// Preserve '&' in raw attr val; xss_rules decodes entities cleanly
				tok_push_attr_val(t, '&')
				i += 1
			} else {
				i += 1
			}

		case .AttrValueUnquoted:
			c := input[i]
			if is_html_ws(c) {
				t.state = .BeforeAttrName
				i += 1
			} else if c == '>' {
				tok_emit_tag(t, rep, depth)
				if t.state == .ScriptData || t.state == .RawText || t.state == .RCDATA {
					raw_start = i + 1
				}
				i += 1
			} else {
				tok_push_attr_val(t, c)
				i += 1
			}

		case .AfterAttrValueQuoted:
			c := input[i]
			if is_html_ws(c) {
				t.state = .BeforeAttrName
				i += 1
			} else if c == '/' {
				t.state = .SelfClosingStartTag
				i += 1
			} else if c == '>' {
				tok_emit_tag(t, rep, depth)
				if t.state == .ScriptData || t.state == .RawText || t.state == .RCDATA {
					raw_start = i + 1
				}
				i += 1
			} else {
				tok_start_attr(t)
				tok_push_attr_name(t, c)
				t.state = .AttrName
				i += 1
			}

		case .SelfClosingStartTag:
			c := input[i]
			if c == '>' {
				t.tag.self_closing = true
				tok_emit_tag(t, rep, depth)
				i += 1
			} else {
				t.state = .BeforeAttrName
			}

		case .BogusComment:
			if input[i] == '>' {
				t.state = .Data
			}
			i += 1

		case .CommentStart, .Comment:
			if input[i] == '-' {
				t.state = .CommentEndDash
			}
			i += 1

		case .CommentEndDash:
			if input[i] == '-' {
				t.state = .CommentEnd
			} else {
				t.state = .Comment
			}
			i += 1

		case .CommentEnd:
			if input[i] == '>' {
				t.state = .Data
			} else if input[i] != '-' {
				t.state = .Comment
			}
			i += 1

		case .ScriptData:
			if input[i] == '<' {
				t.state = .ScriptDataLessThan
			}
			i += 1

		case .ScriptDataLessThan:
			if input[i] == '/' {
				t.temp_len = 0
				t.state = .ScriptDataEndTagOpen
				i += 1
			} else {
				t.state = .ScriptData
			}

		case .ScriptDataEndTagOpen:
			if is_alpha_byte(input[i]) {
				t.temp_buf[0] = to_lower_byte(input[i])
				t.temp_len = 1
				t.state = .ScriptDataEndTagName
				i += 1
			} else {
				t.state = .ScriptData
			}

		case .ScriptDataEndTagName:
			c := input[i]
			if (is_html_ws(c) || c == '/' || c == '>') && simd_memeq(t.temp_buf[:t.temp_len], t.raw_tag_buf[:t.raw_tag_len]) {
				end_pos := i - t.temp_len - 2
				if end_pos > raw_start {
					eval_script_body_xss(input[raw_start:end_pos], rep)
				}
				tok_reset_tag(t, true)
				for k := 0; k < t.temp_len; k += 1 { t.tag.name_buf[k] = t.temp_buf[k] }
				t.tag.name_len = t.temp_len
				if c == '>' {
					tok_emit_tag(t, rep, depth)
					i += 1
				} else {
					t.state = c == '/' ? .SelfClosingStartTag : .BeforeAttrName
					i += 1
				}
			} else if is_alpha_byte(c) && t.temp_len < MAX_NAME_LEN {
				t.temp_buf[t.temp_len] = to_lower_byte(c)
				t.temp_len += 1
				i += 1
			} else {
				t.state = .ScriptData
			}

		case .RawText, .RCDATA:
			if input[i] == '<' {
				t.state = t.state == .RawText ? .RawTextLessThan : .RCDATALessThan
			}
			i += 1

		case .RawTextLessThan, .RCDATALessThan:
			if input[i] == '/' {
				t.temp_len = 0
				t.state = t.state == .RawTextLessThan ? .RawTextEndTagOpen : .RCDATAEndTagOpen
				i += 1
			} else {
				t.state = t.state == .RawTextLessThan ? .RawText : .RCDATA
			}

		case .RawTextEndTagOpen, .RCDATAEndTagOpen:
			is_raw := t.state == .RawTextEndTagOpen
			if is_alpha_byte(input[i]) {
				t.temp_buf[0] = to_lower_byte(input[i])
				t.temp_len = 1
				t.state = is_raw ? .RawTextEndTagName : .RCDATAEndTagName
				i += 1
			} else {
				t.state = is_raw ? .RawText : .RCDATA
			}

		case .RawTextEndTagName, .RCDATAEndTagName:
			is_raw := t.state == .RawTextEndTagName
			c := input[i]
			if (is_html_ws(c) || c == '/' || c == '>') && simd_memeq(t.temp_buf[:t.temp_len], t.raw_tag_buf[:t.raw_tag_len]) {
				end_pos := i - t.temp_len - 2
				if is_raw && end_pos > raw_start && eq_lit(t.raw_tag_buf[:t.raw_tag_len], "style") {
					eval_css_xss(input[raw_start:end_pos], rep)
				}
				tok_reset_tag(t, true)
				for k := 0; k < t.temp_len; k += 1 { t.tag.name_buf[k] = t.temp_buf[k] }
				t.tag.name_len = t.temp_len
				if c == '>' {
					tok_emit_tag(t, rep, depth)
					i += 1
				} else {
					t.state = c == '/' ? .SelfClosingStartTag : .BeforeAttrName
					i += 1
				}
			} else if is_alpha_byte(c) && t.temp_len < MAX_NAME_LEN {
				t.temp_buf[t.temp_len] = to_lower_byte(c)
				t.temp_len += 1
				i += 1
			} else {
				t.state = is_raw ? .RawText : .RCDATA
			}
		}
	}

	// Handle unclosed <script> or <style> tail
	if t.state == .ScriptData && n > raw_start {
		eval_script_body_xss(input[raw_start:n], rep)
	} else if t.state == .RawText && n > raw_start && eq_lit(t.raw_tag_buf[:t.raw_tag_len], "style") {
		eval_css_xss(input[raw_start:n], rep)
	}
	rep.tag_count += t.tag_count
	rep.attr_count += t.attr_count
}
