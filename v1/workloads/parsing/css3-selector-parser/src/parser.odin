package css3

peek_tok :: proc(a: ^CssArena) -> Token {
	if a.tok_pos < a.tok_count {
		return a.tokens[a.tok_pos]
	}
	return Token{kind = .Eof}
}

skip_ws :: proc(a: ^CssArena) {
	for a.tok_pos < a.tok_count && a.tokens[a.tok_pos].kind == .Whitespace {
		a.tok_pos += 1
	}
}

// Parse An+B syntax:
//   odd -> 2n+1, even -> 2n
//   integer -> 0n+B
//   [+-]? (<int>? n | -n) ([+-] <int>)?
parse_an_plus_b :: proc(a: ^CssArena) -> (i32, i32, bool) {
	skip_ws(a)
	t := peek_tok(a)

	if t.kind == .Ident {
		if str_eq_nocase(a.src, t.start, t.len, "odd") {
			a.tok_pos += 1
			return 2, 1, true
		}
		if str_eq_nocase(a.src, t.start, t.len, "even") {
			a.tok_pos += 1
			return 2, 0, true
		}
	}

	sign_a: i32 = 1
	has_sign := false
	if t.kind == .Plus {
		sign_a = 1
		has_sign = true
		a.tok_pos += 1
		t = peek_tok(a)
	} else if t.kind == .Minus {
		sign_a = -1
		has_sign = true
		a.tok_pos += 1
		t = peek_tok(a)
	}

	if t.kind == .Number {
		num := t.int_v
		a.tok_pos += 1
		nt := peek_tok(a)
		if nt.kind == .Ident {
			s := int(nt.start)
			l := int(nt.len)
			if l >= 1 && to_lower_ascii(a.src[s]) == 'n' {
				a_val := sign_a * num
				a.tok_pos += 1
				b_val: i32 = 0
				if l > 1 {
					if a.src[s+1] == '-' && l > 2 {
						v: i32 = 0
						for i := 2; i < l; i += 1 {
							c := a.src[s+i]
							if !is_digit(c) { return 0, 0, false }
							v = v * 10 + i32(c - '0')
						}
						b_val = -v
						return a_val, b_val, true
					}
					return 0, 0, false
				}
				skip_ws(a)
				bt := peek_tok(a)
				if bt.kind == .Plus || bt.kind == .Minus {
					bsign: i32 = bt.kind == .Plus ? 1 : -1
					a.tok_pos += 1
					skip_ws(a)
					vt := peek_tok(a)
					if vt.kind != .Number { return 0, 0, false }
					b_val = bsign * vt.int_v
					a.tok_pos += 1
				} else if bt.kind == .Ident && bt.len >= 2 && a.src[bt.start] == '-' {
					v: i32 = 0
					for i := 1; i < int(bt.len); i += 1 {
						c := a.src[int(bt.start)+i]
						if !is_digit(c) { return 0, 0, false }
						v = v * 10 + i32(c - '0')
					}
					b_val = -v
					a.tok_pos += 1
				}
				return a_val, b_val, true
			}
			return 0, 0, false
		}
		return 0, sign_a * num, true
	}

	if t.kind == .Ident {
		s := int(t.start)
		l := int(t.len)
		idx := 0
		if !has_sign && l >= 1 && a.src[s] == '-' {
			sign_a = -1
			idx = 1
		}
		if idx < l && to_lower_ascii(a.src[s+idx]) == 'n' {
			a_val := sign_a
			a.tok_pos += 1
			idx += 1
			if idx < l {
				if a.src[s+idx] == '-' && idx + 1 < l {
					v: i32 = 0
					for i := idx + 1; i < l; i += 1 {
						c := a.src[s+i]
						if !is_digit(c) { return 0, 0, false }
						v = v * 10 + i32(c - '0')
					}
					return a_val, -v, true
				}
				return 0, 0, false
			}
			skip_ws(a)
			bt := peek_tok(a)
			b_val: i32 = 0
			if bt.kind == .Plus || bt.kind == .Minus {
				bsign: i32 = bt.kind == .Plus ? 1 : -1
				a.tok_pos += 1
				skip_ws(a)
				vt := peek_tok(a)
				if vt.kind != .Number { return 0, 0, false }
				b_val = bsign * vt.int_v
				a.tok_pos += 1
			} else if bt.kind == .Ident && bt.len >= 2 && a.src[bt.start] == '-' {
				v: i32 = 0
				for i := 1; i < int(bt.len); i += 1 {
					c := a.src[int(bt.start)+i]
					if !is_digit(c) { return 0, 0, false }
					v = v * 10 + i32(c - '0')
				}
				b_val = -v
				a.tok_pos += 1
			}
			return a_val, b_val, true
		}
	}

	return 0, 0, false
}

parse_attr_selector :: proc(a: ^CssArena, out: ^SimpleSelector) -> bool {
	skip_ws(a)
	t := peek_tok(a)
	if t.kind != .Ident {
		return false
	}
	a.tok_pos += 1
	if peek_tok(a).kind == .Pipe {
		a.tok_pos += 1
		t = peek_tok(a)
		if t.kind != .Ident { return false }
		a.tok_pos += 1
	}

	out^ = SimpleSelector{
		kind = .Attr,
		name_start = t.start,
		name_len = t.len,
		attr_op = .Exists,
		sub_list_idx = -1,
	}

	skip_ws(a)
	op_tok := peek_tok(a)
	if op_tok.kind == .RBracket {
		a.tok_pos += 1
		return true
	}

	#partial switch op_tok.kind {
	case .AttrEq:        out.attr_op = .Exact
	case .AttrIncludes:  out.attr_op = .Includes
	case .AttrDashMatch: out.attr_op = .DashMatch
	case .AttrPrefix:    out.attr_op = .Prefix
	case .AttrSuffix:    out.attr_op = .Suffix
	case .AttrSubstring: out.attr_op = .Substring
	case:                return false
	}
	a.tok_pos += 1
	skip_ws(a)

	vt := peek_tok(a)
	if vt.kind != .String && vt.kind != .Ident {
		return false
	}
	out.val_start = vt.start
	out.val_len = vt.len
	a.tok_pos += 1
	skip_ws(a)

	ct := peek_tok(a)
	if ct.kind == .Ident && ct.len == 1 {
		ch := to_lower_ascii(a.src[ct.start])
		if ch == 'i' {
			out.case_insens = true
			a.tok_pos += 1
			skip_ws(a)
		} else if ch == 's' {
			out.case_insens = false
			a.tok_pos += 1
			skip_ws(a)
		} else {
			return false
		}
	}

	if peek_tok(a).kind != .RBracket {
		return false
	}
	a.tok_pos += 1
	return true
}

parse_pseudo_selector :: proc(a: ^CssArena, is_element: bool, out: ^SimpleSelector) -> bool {
	t := peek_tok(a)
	if t.kind != .Ident {
		return false
	}
	a.tok_pos += 1
	out^ = SimpleSelector{
		name_start = t.start,
		name_len = t.len,
		sub_list_idx = -1,
	}

	if is_element {
		out.kind = .PseudoElement
		if peek_tok(a).kind == .LParen {
			a.tok_pos += 1
			depth := 1
			for depth > 0 {
				nt := peek_tok(a)
				if nt.kind == .Eof { return false }
				if nt.kind == .LParen { depth += 1 }
				else if nt.kind == .RParen { depth -= 1 }
				a.tok_pos += 1
			}
		}
		return true
	}

	if peek_tok(a).kind == .LParen {
		a.tok_pos += 1
		if str_eq_nocase(a.src, t.start, t.len, "is") {
			out.kind = .PseudoIs
		} else if str_eq_nocase(a.src, t.start, t.len, "where") {
			out.kind = .PseudoWhere
		} else if str_eq_nocase(a.src, t.start, t.len, "not") {
			out.kind = .PseudoNot
		} else if str_eq_nocase(a.src, t.start, t.len, "has") {
			out.kind = .PseudoHas
		} else if str_eq_nocase(a.src, t.start, t.len, "nth-child") || str_eq_nocase(a.src, t.start, t.len, "nth-last-child") {
			out.kind = str_eq_nocase(a.src, t.start, t.len, "nth-child") ? .PseudoNthChild : .PseudoNthLastChild
			na, nb, ok := parse_an_plus_b(a)
			if !ok { return false }
			out.nth_a = na
			out.nth_b = nb
			skip_ws(a)
			if peek_tok(a).kind == .Ident && str_eq_nocase(a.src, peek_tok(a).start, peek_tok(a).len, "of") {
				a.tok_pos += 1
				sub_idx, ok_sub := parse_selector_list_internal(a, true)
				if !ok_sub { return false }
				out.sub_list_idx = sub_idx
			}
			skip_ws(a)
			if peek_tok(a).kind != .RParen { return false }
			a.tok_pos += 1
			return true
		} else {
			out.kind = .PseudoOtherClass
			depth := 1
			for depth > 0 {
				nt := peek_tok(a)
				if nt.kind == .Eof { return false }
				if nt.kind == .LParen { depth += 1 }
				else if nt.kind == .RParen { depth -= 1 }
				a.tok_pos += 1
			}
			return true
		}

		sub_idx, ok_sub := parse_selector_list_internal(a, true)
		if !ok_sub { return false }
		out.sub_list_idx = sub_idx
		skip_ws(a)
		if peek_tok(a).kind != .RParen { return false }
		a.tok_pos += 1
		return true
	}

	if str_eq_nocase(a.src, t.start, t.len, "first-child") {
		out.kind = .PseudoFirstChild
	} else if str_eq_nocase(a.src, t.start, t.len, "last-child") {
		out.kind = .PseudoLastChild
	} else if str_eq_nocase(a.src, t.start, t.len, "only-child") {
		out.kind = .PseudoOnlyChild
	} else if str_eq_nocase(a.src, t.start, t.len, "empty") {
		out.kind = .PseudoEmpty
	} else if str_eq_nocase(a.src, t.start, t.len, "root") {
		out.kind = .PseudoRoot
	} else if str_eq_nocase(a.src, t.start, t.len, "before") || str_eq_nocase(a.src, t.start, t.len, "after") ||
	          str_eq_nocase(a.src, t.start, t.len, "first-line") || str_eq_nocase(a.src, t.start, t.len, "first-letter") {
		out.kind = .PseudoElement
	} else {
		out.kind = .PseudoOtherClass
	}
	return true
}

push_simple :: proc(a: ^CssArena, s: SimpleSelector) -> (u16, bool) {
	if a.simple_cnt >= MAX_SIMPLES {
		return 0, false
	}
	idx := u16(a.simple_cnt)
	a.simples[a.simple_cnt] = s
	a.simple_cnt += 1
	return idx, true
}

parse_compound :: proc(a: ^CssArena, comb: Combinator) -> (u16, bool) {
	comp := CompoundSelector{combinator = comb}
	parsed_any := false

	t := peek_tok(a)
	if t.kind == .Ident || t.kind == .Star {
		a.tok_pos += 1
		s := SimpleSelector{sub_list_idx = -1}
		if t.kind == .Star {
			s.kind = .Universal
		} else {
			s.kind = .Type
			s.name_start = t.start
			s.name_len = t.len
		}
		idx, ok := push_simple(a, s)
		if !ok { return 0, false }
		comp.simple_indices[comp.simple_count] = idx
		comp.simple_count += 1
		parsed_any = true
	}

	for {
		nt := peek_tok(a)
		if nt.kind == .Hash {
			s := SimpleSelector{
				kind = .Id,
				name_start = nt.start,
				name_len = nt.len,
				sub_list_idx = -1,
			}
			idx, ok := push_simple(a, s)
			if !ok { return 0, false }
			if int(comp.simple_count) >= len(comp.simple_indices) { return 0, false }
			comp.simple_indices[comp.simple_count] = idx
			comp.simple_count += 1
			a.tok_pos += 1
			parsed_any = true
		} else if nt.kind == .Dot {
			a.tok_pos += 1
			ct := peek_tok(a)
			if ct.kind != .Ident { return 0, false }
			s := SimpleSelector{
				kind = .Class,
				name_start = ct.start,
				name_len = ct.len,
				sub_list_idx = -1,
			}
			idx, ok := push_simple(a, s)
			if !ok { return 0, false }
			if int(comp.simple_count) >= len(comp.simple_indices) { return 0, false }
			comp.simple_indices[comp.simple_count] = idx
			comp.simple_count += 1
			a.tok_pos += 1
			parsed_any = true
		} else if nt.kind == .LBracket {
			a.tok_pos += 1
			s: SimpleSelector
			if !parse_attr_selector(a, &s) { return 0, false }
			idx, ok := push_simple(a, s)
			if !ok { return 0, false }
			if int(comp.simple_count) >= len(comp.simple_indices) { return 0, false }
			comp.simple_indices[comp.simple_count] = idx
			comp.simple_count += 1
			parsed_any = true
		} else if nt.kind == .Colon || nt.kind == .DoubleColon {
			is_elem := nt.kind == .DoubleColon
			a.tok_pos += 1
			s: SimpleSelector
			if !parse_pseudo_selector(a, is_elem, &s) { return 0, false }
			idx, ok := push_simple(a, s)
			if !ok { return 0, false }
			if int(comp.simple_count) >= len(comp.simple_indices) { return 0, false }
			comp.simple_indices[comp.simple_count] = idx
			comp.simple_count += 1
			parsed_any = true
		} else {
			break
		}
	}

	if !parsed_any || a.comp_cnt >= MAX_COMPOUNDS {
		return 0, false
	}

	cidx := u16(a.comp_cnt)
	a.compounds[a.comp_cnt] = comp
	a.comp_cnt += 1
	return cidx, true
}

parse_complex :: proc(a: ^CssArena, stop_at_rparen: bool) -> (u16, bool) {
	skip_ws(a)
	first_comb := Combinator.None
	t := peek_tok(a)
	if t.kind == .Greater {
		first_comb = .Child
		a.tok_pos += 1
		skip_ws(a)
	} else if t.kind == .Plus {
		first_comb = .NextSibling
		a.tok_pos += 1
		skip_ws(a)
	} else if t.kind == .Tilde {
		first_comb = .SubsequentSibling
		a.tok_pos += 1
		skip_ws(a)
	}

	cx := ComplexSelector{}
	c0, ok0 := parse_compound(a, first_comb)
	if !ok0 { return 0, false }
	cx.comp_indices[0] = c0
	cx.comp_count = 1

	for {
		saw_ws := false
		for peek_tok(a).kind == .Whitespace {
			saw_ws = true
			a.tok_pos += 1
		}
		nt := peek_tok(a)
		if nt.kind == .Eof || nt.kind == .Comma || (stop_at_rparen && nt.kind == .RParen) {
			break
		}

		comb := Combinator.None
		if nt.kind == .Greater {
			comb = .Child
			a.tok_pos += 1
			skip_ws(a)
		} else if nt.kind == .Plus {
			comb = .NextSibling
			a.tok_pos += 1
			skip_ws(a)
		} else if nt.kind == .Tilde {
			comb = .SubsequentSibling
			a.tok_pos += 1
			skip_ws(a)
		} else if saw_ws {
			comb = .Descendant
		} else {
			return 0, false
		}

		if int(cx.comp_count) >= len(cx.comp_indices) { return 0, false }
		ci, ok_next := parse_compound(a, comb)
		if !ok_next { return 0, false }
		cx.comp_indices[cx.comp_count] = ci
		cx.comp_count += 1
	}

	if a.complex_cnt >= MAX_COMPLEXES { return 0, false }
	idx := u16(a.complex_cnt)
	a.complexes[a.complex_cnt] = cx
	a.complex_cnt += 1
	return idx, true
}

parse_selector_list_internal :: proc(a: ^CssArena, stop_at_rparen: bool) -> (i32, bool) {
	list := SelectorList{}
	for {
		cx_idx, ok := parse_complex(a, stop_at_rparen)
		if !ok { return -1, false }
		if int(list.complex_count) >= len(list.complex_indices) { return -1, false }
		list.complex_indices[list.complex_count] = cx_idx
		list.complex_count += 1

		skip_ws(a)
		nt := peek_tok(a)
		if nt.kind == .Comma {
			a.tok_pos += 1
			continue
		}
		if stop_at_rparen {
			if nt.kind == .RParen { break }
			return -1, false
		} else {
			if nt.kind == .Eof { break }
			return -1, false
		}
	}

	if a.list_cnt >= MAX_LISTS { return -1, false }
	idx := i32(a.list_cnt)
	a.lists[a.list_cnt] = list
	a.list_cnt += 1
	return idx, true
}

parse_selector_list :: proc(a: ^CssArena, src: []u8) -> (i32, bool) {
	if !arena_reset(a, src) {
		return -1, false
	}
	return parse_selector_list_internal(a, false)
}
