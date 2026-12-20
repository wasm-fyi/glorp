package css3

TokenKind :: enum u8 {
	Eof = 0,
	Ident,
	Hash,
	String,
	Number,
	Colon,
	DoubleColon,
	Dot,
	Star,
	Plus,
	Minus,
	Greater,
	Tilde,
	Comma,
	LBracket,
	RBracket,
	LParen,
	RParen,
	AttrEq,        // =
	AttrIncludes,  // ~=
	AttrDashMatch, // |=
	AttrPrefix,    // ^=
	AttrSuffix,    // $=
	AttrSubstring, // *=
	Whitespace,
	Pipe,
	Slash,
	Unknown,
}

Token :: struct {
	kind:  TokenKind,
	start: u32,
	len:   u32,
	int_v: i32,
}

is_space :: proc(c: u8) -> bool {
	return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f'
}

is_digit :: proc(c: u8) -> bool {
	return c >= '0' && c <= '9'
}

is_ident_start :: proc(c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '-' || c >= 0x80
}

is_ident_char :: proc(c: u8) -> bool {
	return is_ident_start(c) || is_digit(c)
}

to_lower_ascii :: proc(c: u8) -> u8 {
	if c >= 'A' && c <= 'Z' {
		return c + 32
	}
	return c
}

str_eq_nocase :: proc(src: []u8, start: u32, length: u32, lit: string) -> bool {
	if int(length) != len(lit) {
		return false
	}
	for i := 0; i < len(lit); i += 1 {
		if to_lower_ascii(src[int(start)+i]) != lit[i] {
			return false
		}
	}
	return true
}

str_eq_exact :: proc(a: []u8, b: string) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(b); i += 1 {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

str_eq_ci :: proc(a: []u8, b: []u8) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i += 1 {
		if to_lower_ascii(a[i]) != to_lower_ascii(b[i]) {
			return false
		}
	}
	return true
}

tokenize :: proc(src: []u8, out: []Token) -> (int, bool) {
	n := len(src)
	pos := 0
	cnt := 0

	emit :: proc(out: []Token, cnt: ^int, k: TokenKind, s: u32, l: u32, iv: i32 = 0) -> bool {
		if cnt^ >= len(out) {
			return false
		}
		out[cnt^] = Token{kind = k, start = s, len = l, int_v = iv}
		cnt^ += 1
		return true
	}

	for pos < n {
		c := src[pos]
		// Comments /* ... */
		if c == '/' && pos + 1 < n && src[pos+1] == '*' {
			pos += 2
			for pos + 1 < n && !(src[pos] == '*' && src[pos+1] == '/') {
				pos += 1
			}
			if pos + 1 < n {
				pos += 2
			} else {
				pos = n
			}
			continue
		}

		if is_space(c) {
			s := pos
			for pos < n && is_space(src[pos]) {
				pos += 1
			}
			if !emit(out, &cnt, .Whitespace, u32(s), u32(pos - s)) { return cnt, false }
			continue
		}

		if c == '"' || c == '\'' {
			quote := c
			pos += 1
			s := pos
			for pos < n && src[pos] != quote {
				if src[pos] == '\\' && pos + 1 < n {
					pos += 2
				} else {
					pos += 1
				}
			}
			end := pos
			if pos < n && src[pos] == quote {
				pos += 1
			} else {
				return cnt, false
			}
			if !emit(out, &cnt, .String, u32(s), u32(end - s)) { return cnt, false }
			continue
		}

		if c == '#' {
			pos += 1
			s := pos
			for pos < n && is_ident_char(src[pos]) {
				pos += 1
			}
			if pos == s { return cnt, false }
			if !emit(out, &cnt, .Hash, u32(s), u32(pos - s)) { return cnt, false }
			continue
		}

		if c == ':' {
			if pos + 1 < n && src[pos+1] == ':' {
				if !emit(out, &cnt, .DoubleColon, u32(pos), 2) { return cnt, false }
				pos += 2
			} else {
				if !emit(out, &cnt, .Colon, u32(pos), 1) { return cnt, false }
				pos += 1
			}
			continue
		}

		if c == '.' {
			if !emit(out, &cnt, .Dot, u32(pos), 1) { return cnt, false }
			pos += 1
			continue
		}

		if c == ',' {
			if !emit(out, &cnt, .Comma, u32(pos), 1) { return cnt, false }
			pos += 1
			continue
		}

		if c == '>' {
			if !emit(out, &cnt, .Greater, u32(pos), 1) { return cnt, false }
			pos += 1
			continue
		}

		if c == '+' {
			if !emit(out, &cnt, .Plus, u32(pos), 1) { return cnt, false }
			pos += 1
			continue
		}

		if c == '[' {
			if !emit(out, &cnt, .LBracket, u32(pos), 1) { return cnt, false }
			pos += 1
			continue
		}
		if c == ']' {
			if !emit(out, &cnt, .RBracket, u32(pos), 1) { return cnt, false }
			pos += 1
			continue
		}
		if c == '(' {
			if !emit(out, &cnt, .LParen, u32(pos), 1) { return cnt, false }
			pos += 1
			continue
		}
		if c == ')' {
			if !emit(out, &cnt, .RParen, u32(pos), 1) { return cnt, false }
			pos += 1
			continue
		}

		if c == '=' {
			if !emit(out, &cnt, .AttrEq, u32(pos), 1) { return cnt, false }
			pos += 1
			continue
		}

		if pos + 1 < n && src[pos+1] == '=' {
			if c == '~' {
				if !emit(out, &cnt, .AttrIncludes, u32(pos), 2) { return cnt, false }
				pos += 2
				continue
			} else if c == '|' {
				if !emit(out, &cnt, .AttrDashMatch, u32(pos), 2) { return cnt, false }
				pos += 2
				continue
			} else if c == '^' {
				if !emit(out, &cnt, .AttrPrefix, u32(pos), 2) { return cnt, false }
				pos += 2
				continue
			} else if c == '$' {
				if !emit(out, &cnt, .AttrSuffix, u32(pos), 2) { return cnt, false }
				pos += 2
				continue
			} else if c == '*' {
				if !emit(out, &cnt, .AttrSubstring, u32(pos), 2) { return cnt, false }
				pos += 2
				continue
			}
		}

		if c == '*' {
			if !emit(out, &cnt, .Star, u32(pos), 1) { return cnt, false }
			pos += 1
			continue
		}
		if c == '~' {
			if !emit(out, &cnt, .Tilde, u32(pos), 1) { return cnt, false }
			pos += 1
			continue
		}
		if c == '|' {
			if !emit(out, &cnt, .Pipe, u32(pos), 1) { return cnt, false }
			pos += 1
			continue
		}

		if is_digit(c) {
			s := pos
			v: i32 = 0
			for pos < n && is_digit(src[pos]) {
				v = v * 10 + i32(src[pos] - '0')
				pos += 1
			}
			if !emit(out, &cnt, .Number, u32(s), u32(pos - s), v) { return cnt, false }
			continue
		}

		if c == '-' && (pos + 1 >= n || (!is_ident_start(src[pos+1]) && !is_digit(src[pos+1]))) {
			if !emit(out, &cnt, .Minus, u32(pos), 1) { return cnt, false }
			pos += 1
			continue
		}

		if is_ident_start(c) {
			s := pos
			pos += 1
			for pos < n && is_ident_char(src[pos]) {
				pos += 1
			}
			if !emit(out, &cnt, .Ident, u32(s), u32(pos - s)) { return cnt, false }
			continue
		}

		if !emit(out, &cnt, .Unknown, u32(pos), 1) { return cnt, false }
		pos += 1
	}

	if !emit(out, &cnt, .Eof, u32(n), 0) { return cnt, false }
	return cnt, true
}
