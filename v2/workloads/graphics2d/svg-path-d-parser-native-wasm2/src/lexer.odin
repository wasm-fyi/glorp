package main

Lexer :: struct {
	data: string,
	pos:  int,
}

lexer_init :: proc "contextless" (s: string) -> Lexer {
	return Lexer{data = s, pos = 0}
}

is_wsp :: proc "contextless" (c: u8) -> bool {
	return c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\f'
}

is_digit :: proc "contextless" (c: u8) -> bool {
	return c >= '0' && c <= '9'
}

is_cmd_char :: proc "contextless" (c: u8) -> bool {
	switch c {
	case 'M', 'm', 'L', 'l', 'H', 'h', 'V', 'v',
	     'C', 'c', 'S', 's', 'Q', 'q', 'T', 't',
	     'A', 'a', 'Z', 'z':
		return true
	}
	return false
}

skip_wsp :: proc "contextless" (l: ^Lexer) {
	for l.pos < len(l.data) && is_wsp(l.data[l.pos]) {
		l.pos += 1
	}
}

skip_comma_wsp :: proc "contextless" (l: ^Lexer) {
	skip_wsp(l)
	if l.pos < len(l.data) && l.data[l.pos] == ',' {
		l.pos += 1
		skip_wsp(l)
	}
}

peek_byte :: proc "contextless" (l: ^Lexer) -> (u8, bool) {
	if l.pos >= len(l.data) do return 0, false
	return l.data[l.pos], true
}

has_number :: proc "contextless" (l: ^Lexer) -> bool {
	save := l.pos
	skip_comma_wsp(l)
	ok := false
	if l.pos < len(l.data) {
		c := l.data[l.pos]
		if is_digit(c) || c == '+' || c == '-' || c == '.' {
			ok = true
		}
	}
	l.pos = save
	return ok
}

read_command :: proc "contextless" (l: ^Lexer) -> (u8, bool) {
	skip_wsp(l)
	if l.pos >= len(l.data) do return 0, false
	c := l.data[l.pos]
	if is_cmd_char(c) {
		l.pos += 1
		return c, true
	}
	return 0, false
}

// W3C SVG <path d> flag: single '0' or '1' character (may be concatenated with next flag or number!)
read_flag :: proc "contextless" (l: ^Lexer) -> (bool, bool) {
	skip_comma_wsp(l)
	if l.pos >= len(l.data) do return false, false
	c := l.data[l.pos]
	if c == '0' {
		l.pos += 1
		return false, true
	}
	if c == '1' {
		l.pos += 1
		return true, true
	}
	return false, false
}

// Recursive-descent / grammar-faithful SVG number parser:
//   number ::= [+-]? ( digit+ ('.' digit*)? | '.' digit+ ) ([eE] [+-]? digit+)?
read_number :: proc "contextless" (l: ^Lexer) -> (f64, bool) {
	skip_comma_wsp(l)
	if l.pos >= len(l.data) do return 0.0, false

	start := l.pos
	sign: f64 = 1.0
	if l.data[l.pos] == '-' {
		sign = -1.0
		l.pos += 1
	} else if l.data[l.pos] == '+' {
		l.pos += 1
	}

	int_digits := 0
	val: f64 = 0.0
	for l.pos < len(l.data) && is_digit(l.data[l.pos]) {
		val = val * 10.0 + f64(l.data[l.pos] - '0')
		l.pos += 1
		int_digits += 1
	}

	frac_digits := 0
	if l.pos < len(l.data) && l.data[l.pos] == '.' {
		l.pos += 1
		scale: f64 = 0.1
		for l.pos < len(l.data) && is_digit(l.data[l.pos]) {
			val += f64(l.data[l.pos] - '0') * scale
			scale *= 0.1
			l.pos += 1
			frac_digits += 1
		}
	}

	if int_digits == 0 && frac_digits == 0 {
		l.pos = start
		return 0.0, false
	}

	// Optional exponent
	if l.pos < len(l.data) && (l.data[l.pos] == 'e' || l.data[l.pos] == 'E') {
		exp_save := l.pos
		l.pos += 1
		exp_neg := false
		if l.pos < len(l.data) {
			if l.data[l.pos] == '-' {
				exp_neg = true
				l.pos += 1
			} else if l.data[l.pos] == '+' {
				l.pos += 1
			}
		}
		exp_digits := 0
		exp_val := 0
		for l.pos < len(l.data) && is_digit(l.data[l.pos]) {
			if exp_val < 300 {
				exp_val = exp_val * 10 + int(l.data[l.pos] - '0')
			}
			l.pos += 1
			exp_digits += 1
		}
		if exp_digits == 0 {
			l.pos = exp_save
		} else {
			pow10: f64 = 1.0
			for i := 0; i < exp_val; i += 1 {
				pow10 *= 10.0
			}
			if exp_neg {
				val /= pow10
			} else {
				val *= pow10
			}
		}
	}

	return sign * val, true
}
