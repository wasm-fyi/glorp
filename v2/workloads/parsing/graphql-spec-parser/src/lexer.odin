package main

import "base:intrinsics"
import "core:simd"

MAX_TOKENS :: 8192
MAX_STR_POOL :: 32768
MAX_LINES :: 256

Token_Kind :: enum u8 {
	EOF = 0,
	Error,
	Bang,        // !
	Dollar,      // $
	Amp,         // &
	LParen,      // (
	RParen,      // )
	Spread,      // ...
	Colon,       // :
	Equals,      // =
	At,          // @
	LBracket,    // [
	RBracket,    // ]
	LBrace,      // {
	Pipe,        // |
	RBrace,      // }
	Name,
	Int_Value,
	Float_Value,
	String_Value,
	Block_String,
}

Span :: struct {
	start:   u32,
	len:     u32,
	in_pool: bool,
}

Token :: struct {
	kind:     Token_Kind,
	span:     Span,
	line:     u32,
	int_val:  i64,
	flt_val:  f64,
}

Lexer_State :: struct {
	src:              []u8,
	tokens:           [MAX_TOKENS]Token,
	token_count:      u32,
	str_pool:         [MAX_STR_POOL]u8,
	str_pool_len:     u32,
	errors:           u32,
	simd_skips:       u32,
	block_str_count:  u32,
	dedent_bytes_cut: u32,
}

g_lex: Lexer_State

span_slice :: proc "contextless" (lex: ^Lexer_State, sp: Span) -> []u8 {
	if sp.len == 0 {
		return nil
	}
	if sp.in_pool {
		return lex.str_pool[sp.start : sp.start + sp.len]
	}
	return lex.src[sp.start : sp.start + sp.len]
}

span_eq :: proc "contextless" (lex: ^Lexer_State, a: Span, b: Span) -> bool {
	if a.len != b.len {
		return false
	}
	if a.len == 0 {
		return true
	}
	sa := span_slice(lex, a)
	sb := span_slice(lex, b)
	for i: u32 = 0; i < a.len; i += 1 {
		if sa[i] != sb[i] {
			return false
		}
	}
	return true
}

span_eq_str :: proc "contextless" (lex: ^Lexer_State, sp: Span, lit: string) -> bool {
	if int(sp.len) != len(lit) {
		return false
	}
	s := span_slice(lex, sp)
	for i := 0; i < len(lit); i += 1 {
		if s[i] != lit[i] {
			return false
		}
	}
	return true
}

span_eq_cross :: proc "contextless" (lex_a: ^Lexer_State, a: Span, lex_b: ^Lexer_State, b: Span) -> bool {
	if a.len != b.len {
		return false
	}
	if a.len == 0 {
		return true
	}
	sa := span_slice(lex_a, a)
	sb := span_slice(lex_b, b)
	for i: u32 = 0; i < a.len; i += 1 {
		if sa[i] != sb[i] {
			return false
		}
	}
	return true
}

load_u8x16 :: proc "contextless" (ptr: rawptr) -> #simd[16]u8 {
	return intrinsics.unaligned_load((^#simd[16]u8)(ptr))
}

is_name_start :: proc "contextless" (c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

is_name_cont :: proc "contextless" (c: u8) -> bool {
	return is_name_start(c) || (c >= '0' && c <= '9')
}

is_digit :: proc "contextless" (c: u8) -> bool {
	return c >= '0' && c <= '9'
}

hex_digit :: proc "contextless" (c: u8) -> i32 {
	if c >= '0' && c <= '9' do return i32(c - '0')
	if c >= 'a' && c <= 'f' do return i32(c - 'a') + 10
	if c >= 'A' && c <= 'F' do return i32(c - 'A') + 10
	return -1
}

pool_push_byte :: proc "contextless" (lex: ^Lexer_State, b: u8) {
	if lex.str_pool_len < MAX_STR_POOL {
		lex.str_pool[lex.str_pool_len] = b
		lex.str_pool_len += 1
	}
}

pool_push_utf8 :: proc "contextless" (lex: ^Lexer_State, cp: u32) {
	if cp <= 0x7F {
		pool_push_byte(lex, u8(cp))
	} else if cp <= 0x7FF {
		pool_push_byte(lex, u8(0xC0 | (cp >> 6)))
		pool_push_byte(lex, u8(0x80 | (cp & 0x3F)))
	} else if cp <= 0xFFFF {
		pool_push_byte(lex, u8(0xE0 | (cp >> 12)))
		pool_push_byte(lex, u8(0x80 | ((cp >> 6) & 0x3F)))
		pool_push_byte(lex, u8(0x80 | (cp & 0x3F)))
	} else {
		pool_push_byte(lex, u8(0xF0 | (cp >> 18)))
		pool_push_byte(lex, u8(0x80 | ((cp >> 12) & 0x3F)))
		pool_push_byte(lex, u8(0x80 | ((cp >> 6) & 0x3F)))
		pool_push_byte(lex, u8(0x80 | (cp & 0x3F)))
	}
}

emit_tok :: proc "contextless" (lex: ^Lexer_State, tok: Token) {
	if lex.token_count < MAX_TOKENS - 1 {
		lex.tokens[lex.token_count] = tok
		lex.token_count += 1
	}
}

// SIMD128-accelerated ignored-token scanner: skips spaces, tabs, commas in 16-byte chunks
// without per-byte branching, and scans # comments in 16-byte SIMD chunks for newline.
skip_ignored_simd :: proc "contextless" (lex: ^Lexer_State, pos: ^u32, line: ^u32) {
	src := lex.src
	n := u32(len(src))
	i := pos^

	v_space := #simd[16]u8{' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' '}
	v_tab   := #simd[16]u8{'\t', '\t', '\t', '\t', '\t', '\t', '\t', '\t', '\t', '\t', '\t', '\t', '\t', '\t', '\t', '\t'}
	v_comma := #simd[16]u8{',', ',', ',', ',', ',', ',', ',', ',', ',', ',', ',', ',', ',', ',', ',', ','}
	v_lf    := #simd[16]u8{'\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n'}
	v_cr    := #simd[16]u8{'\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r'}

	for i < n {
		// Fast 16-byte SIMD skip of horizontal whitespace + insignificant commas
		for i + 16 <= n {
			chunk := load_u8x16(&src[i])
			is_ws := simd.lanes_eq(chunk, v_space) | simd.lanes_eq(chunk, v_tab) | simd.lanes_eq(chunk, v_comma)
			if simd.reduce_and(is_ws) == 0xFF {
				i += 16
				lex.simd_skips += 1
			} else {
				break
			}
		}
		if i >= n do break
		c := src[i]
		if c == ' ' || c == '\t' || c == ',' {
			i += 1
			continue
		}
		if c == '\r' {
			if i + 1 < n && src[i + 1] == '\n' {
				i += 2
			} else {
				i += 1
			}
			line^ += 1
			continue
		}
		if c == '\n' {
			i += 1
			line^ += 1
			continue
		}
		// UTF-8 BOM (0xEF 0xBB 0xBF)
		if c == 0xEF && i + 2 < n && src[i + 1] == 0xBB && src[i + 2] == 0xBF {
			i += 3
			continue
		}
		// Line comment `# ...` scanned in 16-byte SIMD chunks
		if c == '#' {
			i += 1
			for i + 16 <= n {
				chunk := load_u8x16(&src[i])
				eol := simd.lanes_eq(chunk, v_lf) | simd.lanes_eq(chunk, v_cr)
				if simd.reduce_or(eol) == 0 {
					i += 16
					lex.simd_skips += 1
				} else {
					break
				}
			}
			for i < n && src[i] != '\n' && src[i] != '\r' {
				i += 1
			}
			continue
		}
		break
	}
	pos^ = i
}

// GraphQL Spec §2.9.4 BlockStringValue dedentation algorithm
Line_Range :: struct {
	start: u32,
	end:   u32,
}

dedent_block_string :: proc "contextless" (lex: ^Lexer_State, raw_start: u32, raw_end: u32) -> Span {
	// First copy raw content resolving `\"""` -> `"""` into a temporary tail slice of str_pool?
	// Better: use a small stack buffer for line slices (lines are spans in a temporary unescaped buffer).
	// Use a static scratch buffer to avoid stack bloat.
	raw_len := raw_end - raw_start
	if raw_len == 0 {
		return Span{start = lex.str_pool_len, len = 0, in_pool = true}
	}

	// Copy & unescape `\"""` into g_block_tmp
	tmp_len: u32 = 0
	p := raw_start
	for p < raw_end && tmp_len < MAX_BLOCK_TMP {
		if p + 3 < raw_end && lex.src[p] == '\\' && lex.src[p + 1] == '"' && lex.src[p + 2] == '"' && lex.src[p + 3] == '"' {
			g_block_tmp[tmp_len] = '"'
			g_block_tmp[tmp_len + 1] = '"'
			g_block_tmp[tmp_len + 2] = '"'
			tmp_len += 3
			p += 4
		} else {
			g_block_tmp[tmp_len] = lex.src[p]
			tmp_len += 1
			p += 1
		}
	}

	// Split into lines on \r\n, \n, \r
	line_count: u32 = 0
	ls: u32 = 0
	q: u32 = 0
	for q < tmp_len {
		if g_block_tmp[q] == '\r' {
			if line_count < MAX_LINES {
				g_block_lines[line_count] = Line_Range{start = ls, end = q}
				line_count += 1
			}
			if q + 1 < tmp_len && g_block_tmp[q + 1] == '\n' {
				q += 2
			} else {
				q += 1
			}
			ls = q
		} else if g_block_tmp[q] == '\n' {
			if line_count < MAX_LINES {
				g_block_lines[line_count] = Line_Range{start = ls, end = q}
				line_count += 1
			}
			q += 1
			ls = q
		} else {
			q += 1
		}
	}
	if line_count < MAX_LINES {
		g_block_lines[line_count] = Line_Range{start = ls, end = tmp_len}
		line_count += 1
	}

	// Compute commonIndent across lines 1..line_count-1
	common_indent: u32 = 0xFFFFFFFF
	for li: u32 = 1; li < line_count; li += 1 {
		lr := g_block_lines[li]
		indent: u32 = 0
		k := lr.start
		for k < lr.end && (g_block_tmp[k] == ' ' || g_block_tmp[k] == '\t') {
			indent += 1
			k += 1
		}
		if k < lr.end { // non-whitespace-only line
			if indent < common_indent {
				common_indent = indent
			}
		}
	}

	// Strip commonIndent from lines 1..line_count-1
	if common_indent != 0xFFFFFFFF && common_indent > 0 {
		for li: u32 = 1; li < line_count; li += 1 {
			lr := &g_block_lines[li]
			line_len := lr.end - lr.start
			cut := common_indent
			if cut > line_len {
				cut = line_len
			}
			lr.start += cut
			lex.dedent_bytes_cut += cut
		}
	}

	// Trim leading blank lines
	first_line: u32 = 0
	for first_line < line_count {
		lr := g_block_lines[first_line]
		blank := true
		for k := lr.start; k < lr.end; k += 1 {
			if g_block_tmp[k] != ' ' && g_block_tmp[k] != '\t' {
				blank = false
				break
			}
		}
		if blank {
			first_line += 1
		} else {
			break
		}
	}

	// Trim trailing blank lines
	last_line := line_count
	for last_line > first_line {
		lr := g_block_lines[last_line - 1]
		blank := true
		for k := lr.start; k < lr.end; k += 1 {
			if g_block_tmp[k] != ' ' && g_block_tmp[k] != '\t' {
				blank = false
				break
			}
		}
		if blank {
			last_line -= 1
		} else {
			break
		}
	}

	out_start := lex.str_pool_len
	for li := first_line; li < last_line; li += 1 {
		if li > first_line {
			pool_push_byte(lex, '\n')
		}
		lr := g_block_lines[li]
		for k := lr.start; k < lr.end; k += 1 {
			pool_push_byte(lex, g_block_tmp[k])
		}
	}
	lex.block_str_count += 1
	return Span{start = out_start, len = lex.str_pool_len - out_start, in_pool = true}
}

MAX_BLOCK_TMP :: 4096
g_block_tmp: [MAX_BLOCK_TMP]u8
g_block_lines: [MAX_LINES]Line_Range

scan_string :: proc "contextless" (lex: ^Lexer_State, pos: ^u32, line: ^u32) -> Token {
	src := lex.src
	n := u32(len(src))
	i := pos^
	tok_line := line^

	// Check for BlockString `"""..."""`
	if i + 2 < n && src[i] == '"' && src[i + 1] == '"' && src[i + 2] == '"' {
		i += 3
		raw_start := i
		v_quote := #simd[16]u8{'"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"'}
		v_lf    := #simd[16]u8{'\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n'}
		v_bs    := #simd[16]u8{'\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\'}

		closed := false
		for i < n {
			// SIMD128 fast-forward inside block string when no quotes/newlines/backslashes exist
			for i + 16 <= n {
				chunk := load_u8x16(&src[i])
				special := simd.lanes_eq(chunk, v_quote) | simd.lanes_eq(chunk, v_lf) | simd.lanes_eq(chunk, v_bs)
				if simd.reduce_or(special) == 0 {
					i += 16
					lex.simd_skips += 1
				} else {
					break
				}
			}
			if i >= n do break
			if src[i] == '\\' && i + 3 < n && src[i + 1] == '"' && src[i + 2] == '"' && src[i + 3] == '"' {
				i += 4
				continue
			}
			if src[i] == '"' && i + 2 < n && src[i + 1] == '"' && src[i + 2] == '"' {
				raw_end := i
				i += 3
				closed = true
				sp := dedent_block_string(lex, raw_start, raw_end)
				pos^ = i
				return Token{kind = .Block_String, span = sp, line = tok_line}
			}
			if src[i] == '\n' {
				line^ += 1
			}
			i += 1
		}
		if !closed {
			lex.errors += 1
		}
		pos^ = i
		return Token{kind = .Error, line = tok_line}
	}

	// Single-line StringValue `"..."`
	i += 1
	out_start := lex.str_pool_len
	has_escape := false
	raw_start := i

	v_quote := #simd[16]u8{'"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"', '"'}
	v_bs    := #simd[16]u8{'\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\', '\\'}
	v_lf    := #simd[16]u8{'\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n', '\n'}
	v_cr    := #simd[16]u8{'\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r', '\r'}

	for i < n {
		if !has_escape {
			for i + 16 <= n {
				chunk := load_u8x16(&src[i])
				special := simd.lanes_eq(chunk, v_quote) | simd.lanes_eq(chunk, v_bs) | simd.lanes_eq(chunk, v_lf) | simd.lanes_eq(chunk, v_cr)
				if simd.reduce_or(special) == 0 {
					i += 16
					lex.simd_skips += 1
				} else {
					break
				}
			}
		}
		if i >= n do break
		c := src[i]
		if c == '"' {
			raw_end := i
			i += 1
			pos^ = i
			if !has_escape {
				return Token{kind = .String_Value, span = Span{start = raw_start, len = raw_end - raw_start, in_pool = false}, line = tok_line}
			}
			return Token{kind = .String_Value, span = Span{start = out_start, len = lex.str_pool_len - out_start, in_pool = true}, line = tok_line}
		}
		if c == '\n' || c == '\r' {
			lex.errors += 1
			pos^ = i
			return Token{kind = .Error, line = tok_line}
		}
		if c == '\\' {
			if !has_escape {
				has_escape = true
				for k := raw_start; k < i; k += 1 {
					pool_push_byte(lex, src[k])
				}
			}
			i += 1
			if i >= n {
				lex.errors += 1
				break
			}
			esc := src[i]
			i += 1
			switch esc {
			case '"':  pool_push_byte(lex, '"')
			case '\\': pool_push_byte(lex, '\\')
			case '/':  pool_push_byte(lex, '/')
			case 'b':  pool_push_byte(lex, 0x08)
			case 'f':  pool_push_byte(lex, 0x0C)
			case 'n':  pool_push_byte(lex, '\n')
			case 'r':  pool_push_byte(lex, '\r')
			case 't':  pool_push_byte(lex, '\t')
			case 'u':
				if i < n && src[i] == '{' {
					// Oct 2021 variable-width unicode escape \u{1F600}
					i += 1
					cp: u32 = 0
					digits := 0
					for i < n && src[i] != '}' {
						hv := hex_digit(src[i])
						if hv < 0 {
							lex.errors += 1
							break
						}
						cp = (cp << 4) | u32(hv)
						digits += 1
						i += 1
					}
					if i < n && src[i] == '}' && digits > 0 {
						i += 1
						pool_push_utf8(lex, cp)
					} else {
						lex.errors += 1
					}
				} else if i + 3 < n {
					h0 := hex_digit(src[i])
					h1 := hex_digit(src[i + 1])
					h2 := hex_digit(src[i + 2])
					h3 := hex_digit(src[i + 3])
					if h0 >= 0 && h1 >= 0 && h2 >= 0 && h3 >= 0 {
						cp := u32((h0 << 12) | (h1 << 8) | (h2 << 4) | h3)
						i += 4
						pool_push_utf8(lex, cp)
					} else {
						lex.errors += 1
					}
				} else {
					lex.errors += 1
				}
			case:
				lex.errors += 1
			}
			continue
		}
		if has_escape {
			pool_push_byte(lex, c)
		}
		i += 1
	}

	lex.errors += 1
	pos^ = i
	return Token{kind = .Error, line = tok_line}
}

pow10_f64 :: proc "contextless" (exp: i32) -> f64 {
	if exp == 0 do return 1.0
	neg := exp < 0
	e := neg ? -exp : exp
	res: f64 = 1.0
	base: f64 = 10.0
	for e > 0 {
		if (e & 1) != 0 do res *= base
		base *= base
		e >>= 1
	}
	return neg ? (1.0 / res) : res
}

scan_number :: proc "contextless" (lex: ^Lexer_State, pos: ^u32, line: u32) -> Token {
	src := lex.src
	n := u32(len(src))
	i := pos^
	start := i
	neg := false
	if src[i] == '-' {
		neg = true
		i += 1
	}
	if i >= n || !is_digit(src[i]) {
		lex.errors += 1
		pos^ = i
		return Token{kind = .Error, line = line}
	}
	// Spec: leading zero cannot be followed by another digit
	int_val: i64 = 0
	flt_val: f64 = 0.0
	if src[i] == '0' {
		i += 1
		if i < n && is_digit(src[i]) {
			lex.errors += 1
		}
	} else {
		for i < n && is_digit(src[i]) {
			d := src[i] - '0'
			int_val = int_val * 10 + i64(d)
			flt_val = flt_val * 10.0 + f64(d)
			i += 1
		}
	}
	is_float := false
	if i < n && src[i] == '.' {
		is_float = true
		i += 1
		if i >= n || !is_digit(src[i]) {
			lex.errors += 1
		}
		frac: f64 = 0.1
		for i < n && is_digit(src[i]) {
			d := src[i] - '0'
			flt_val += f64(d) * frac
			frac *= 0.1
			i += 1
		}
	}
	if i < n && (src[i] == 'e' || src[i] == 'E') {
		is_float = true
		i += 1
		exp_neg := false
		if i < n && src[i] == '-' {
			exp_neg = true
			i += 1
		} else if i < n && src[i] == '+' {
			i += 1
		}
		if i >= n || !is_digit(src[i]) {
			lex.errors += 1
		}
		exp: i32 = 0
		for i < n && is_digit(src[i]) {
			exp = exp * 10 + i32(src[i] - '0')
			i += 1
		}
		if exp_neg do exp = -exp
		flt_val *= pow10_f64(exp)
	}
	if neg {
		int_val = -int_val
		flt_val = -flt_val
	}
	// Spec: Number cannot be immediately followed by NameStart
	if i < n && is_name_start(src[i]) {
		lex.errors += 1
	}
	pos^ = i
	sp := Span{start = start, len = i - start, in_pool = false}
	if is_float {
		return Token{kind = .Float_Value, span = sp, line = line, flt_val = flt_val}
	}
	return Token{kind = .Int_Value, span = sp, line = line, int_val = int_val}
}

lex_graphql :: proc "contextless" (lex: ^Lexer_State, src_str: string) {
	lex.src = transmute([]u8)src_str
	lex.token_count = 0
	lex.str_pool_len = 0
	lex.errors = 0
	lex.simd_skips = 0
	lex.block_str_count = 0
	lex.dedent_bytes_cut = 0

	n := u32(len(lex.src))
	i: u32 = 0
	line: u32 = 1

	for i < n {
		skip_ignored_simd(lex, &i, &line)
		if i >= n do break

		c := lex.src[i]
		start := i
		switch c {
		case '!': i += 1; emit_tok(lex, Token{kind = .Bang, span = {start, 1, false}, line = line})
		case '$': i += 1; emit_tok(lex, Token{kind = .Dollar, span = {start, 1, false}, line = line})
		case '&': i += 1; emit_tok(lex, Token{kind = .Amp, span = {start, 1, false}, line = line})
		case '(': i += 1; emit_tok(lex, Token{kind = .LParen, span = {start, 1, false}, line = line})
		case ')': i += 1; emit_tok(lex, Token{kind = .RParen, span = {start, 1, false}, line = line})
		case ':': i += 1; emit_tok(lex, Token{kind = .Colon, span = {start, 1, false}, line = line})
		case '=': i += 1; emit_tok(lex, Token{kind = .Equals, span = {start, 1, false}, line = line})
		case '@': i += 1; emit_tok(lex, Token{kind = .At, span = {start, 1, false}, line = line})
		case '[': i += 1; emit_tok(lex, Token{kind = .LBracket, span = {start, 1, false}, line = line})
		case ']': i += 1; emit_tok(lex, Token{kind = .RBracket, span = {start, 1, false}, line = line})
		case '{': i += 1; emit_tok(lex, Token{kind = .LBrace, span = {start, 1, false}, line = line})
		case '|': i += 1; emit_tok(lex, Token{kind = .Pipe, span = {start, 1, false}, line = line})
		case '}': i += 1; emit_tok(lex, Token{kind = .RBrace, span = {start, 1, false}, line = line})
		case '.':
			if i + 2 < n && lex.src[i + 1] == '.' && lex.src[i + 2] == '.' {
				i += 3
				emit_tok(lex, Token{kind = .Spread, span = {start, 3, false}, line = line})
			} else {
				i += 1
				lex.errors += 1
				emit_tok(lex, Token{kind = .Error, span = {start, 1, false}, line = line})
			}
		case '"':
			emit_tok(lex, scan_string(lex, &i, &line))
		case:
			if is_name_start(c) {
				i += 1
				for i < n && is_name_cont(lex.src[i]) {
					i += 1
				}
				emit_tok(lex, Token{kind = .Name, span = {start, i - start, false}, line = line})
			} else if is_digit(c) || c == '-' {
				emit_tok(lex, scan_number(lex, &i, line))
			} else {
				i += 1
				lex.errors += 1
				emit_tok(lex, Token{kind = .Error, span = {start, 1, false}, line = line})
			}
		}
	}

	emit_tok(lex, Token{kind = .EOF, line = line})
}
