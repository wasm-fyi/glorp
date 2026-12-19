package main

Parser :: struct {
	lex:   ^Lexer_State,
	arena: ^Doc_Arena,
	pos:   u32,
}

p_cur :: proc "contextless" (p: ^Parser) -> Token {
	if p.pos >= p.lex.token_count do return Token{kind = .EOF}
	return p.lex.tokens[p.pos]
}

p_peek :: proc "contextless" (p: ^Parser, off: u32) -> Token {
	idx := p.pos + off
	if idx >= p.lex.token_count do return Token{kind = .EOF}
	return p.lex.tokens[idx]
}

p_adv :: proc "contextless" (p: ^Parser) -> Token {
	t := p_cur(p)
	if p.pos + 1 < p.lex.token_count do p.pos += 1
	return t
}

p_match :: proc "contextless" (p: ^Parser, k: Token_Kind) -> bool {
	if p_cur(p).kind == k {
		p_adv(p)
		return true
	}
	return false
}

p_expect :: proc "contextless" (p: ^Parser, k: Token_Kind) -> Token {
	if p_cur(p).kind == k do return p_adv(p)
	p.arena.parse_errors += 1
	return p_cur(p)
}

p_is_kw :: proc "contextless" (p: ^Parser, lit: string) -> bool {
	t := p_cur(p)
	return t.kind == .Name && span_eq_str(p.lex, t.span, lit)
}

p_match_kw :: proc "contextless" (p: ^Parser, lit: string) -> bool {
	if p_is_kw(p, lit) {
		p_adv(p)
		return true
	}
	return false
}

parse_description :: proc "contextless" (p: ^Parser) -> Span {
	t := p_cur(p)
	if t.kind == .String_Value || t.kind == .Block_String {
		p_adv(p)
		return t.span
	}
	return Span{}
}

parse_type_ref :: proc "contextless" (p: ^Parser) -> i32 {
	ref_idx: i32 = -1
	if p_match(p, .LBracket) {
		inner := parse_type_ref(p)
		p_expect(p, .RBracket)
		ref_idx = add_type_ref(p.arena, Type_Ref{kind = .List, inner = inner})
	} else {
		nm := p_expect(p, .Name)
		ref_idx = add_type_ref(p.arena, Type_Ref{kind = .Named, name = nm.span, inner = -1})
	}
	if p_match(p, .Bang) {
		ref_idx = add_type_ref(p.arena, Type_Ref{kind = .Non_Null, inner = ref_idx})
	}
	return ref_idx
}

parse_value :: proc "contextless" (p: ^Parser, is_const: bool) -> i32 {
	t := p_cur(p)
	#partial switch t.kind {
	case .Dollar:
		p_adv(p)
		nm := p_expect(p, .Name)
		if is_const {
			// GraphQL spec: Variables are illegal inside Const values (e.g. default values, SDL directives)
			p.arena.parse_errors += 1
		}
		return add_value(p.arena, Value_Node{kind = .Variable, span = nm.span})
	case .Int_Value:
		p_adv(p)
		return add_value(p.arena, Value_Node{kind = .Int, span = t.span, int_val = t.int_val})
	case .Float_Value:
		p_adv(p)
		return add_value(p.arena, Value_Node{kind = .Float, span = t.span, flt_val = t.flt_val})
	case .String_Value, .Block_String:
		p_adv(p)
		return add_value(p.arena, Value_Node{kind = .String, span = t.span})
	case .Name:
		p_adv(p)
		if span_eq_str(p.lex, t.span, "true") {
			return add_value(p.arena, Value_Node{kind = .Boolean, span = t.span, bool_val = true})
		}
		if span_eq_str(p.lex, t.span, "false") {
			return add_value(p.arena, Value_Node{kind = .Boolean, span = t.span, bool_val = false})
		}
		if span_eq_str(p.lex, t.span, "null") {
			return add_value(p.arena, Value_Node{kind = .Null, span = t.span})
		}
		return add_value(p.arena, Value_Node{kind = .Enum, span = t.span})
	case .LBracket:
		p_adv(p)
		mark := p.arena.scratch_top
		for p_cur(p).kind != .RBracket && p_cur(p).kind != .EOF {
			v := parse_value(p, is_const)
			push_scratch(p.arena, v)
		}
		p_expect(p, .RBracket)
		ls, lc := commit_scratch(p.arena, mark)
		return add_value(p.arena, Value_Node{kind = .List, list_start = ls, list_count = lc})
	case .LBrace:
		p_adv(p)
		mark := p.arena.scratch_top
		for p_cur(p).kind != .RBrace && p_cur(p).kind != .EOF {
			fname := p_expect(p, .Name)
			// Spec rule: Input Object Field Uniqueness
			for k := mark; k < p.arena.scratch_top; k += 1 {
				prev_f := p.arena.obj_fields[p.arena.scratch[k]]
				if span_eq(p.lex, prev_f.name, fname.span) {
					p.arena.parse_errors += 1
				}
			}
			p_expect(p, .Colon)
			fval := parse_value(p, is_const)
			fid := add_obj_field(p.arena, Obj_Field_Node{name = fname.span, value_idx = fval})
			push_scratch(p.arena, fid)
		}
		p_expect(p, .RBrace)
		ls, lc := commit_scratch(p.arena, mark)
		return add_value(p.arena, Value_Node{kind = .Object, list_start = ls, list_count = lc})
	case:
		p.arena.parse_errors += 1
		p_adv(p)
		return add_value(p.arena, Value_Node{kind = .Invalid})
	}
}

parse_arguments :: proc "contextless" (p: ^Parser, is_const: bool) -> (i32, i32) {
	if !p_match(p, .LParen) do return 0, 0
	mark := p.arena.scratch_top
	for p_cur(p).kind != .RParen && p_cur(p).kind != .EOF {
		aname := p_expect(p, .Name)
		p_expect(p, .Colon)
		aval := parse_value(p, is_const)
		aid := add_arg(p.arena, Arg_Node{name = aname.span, value_idx = aval})
		push_scratch(p.arena, aid)
	}
	p_expect(p, .RParen)
	return commit_scratch(p.arena, mark)
}

parse_directives :: proc "contextless" (p: ^Parser, is_const: bool, loc: Dir_Loc) -> (i32, i32) {
	if p_cur(p).kind != .At do return 0, 0
	mark := p.arena.scratch_top
	for p_match(p, .At) {
		dname := p_expect(p, .Name)
		as, ac := parse_arguments(p, is_const)
		did := add_directive(p.arena, Directive_Node{
			name       = dname.span,
			args_start = as,
			args_count = ac,
			loc        = loc,
		})
		push_scratch(p.arena, did)
	}
	return commit_scratch(p.arena, mark)
}

parse_selection_set :: proc "contextless" (p: ^Parser) -> (i32, i32) {
	p_expect(p, .LBrace)
	mark := p.arena.scratch_top
	for p_cur(p).kind != .RBrace && p_cur(p).kind != .EOF {
		start_pos := p.pos
		if p_match(p, .Spread) {
			if p_cur(p).kind == .Name && !p_is_kw(p, "on") {
				// FragmentSpread: `...FragmentName @dirs`
				fname := p_adv(p)
				ds, dc := parse_directives(p, false, .FRAGMENT_SPREAD)
				sid := add_selection(p.arena, Selection_Node{
					kind       = .Fragment_Spread,
					name       = fname.span,
					dirs_start = ds,
					dirs_count = dc,
				})
				push_scratch(p.arena, sid)
			} else {
				// InlineFragment: `... [on TypeCondition] @dirs { ... }`
				tcond := Span{}
				if p_match_kw(p, "on") {
					tcond = p_expect(p, .Name).span
				}
				ds, dc := parse_directives(p, false, .INLINE_FRAGMENT)
				ss, sc := parse_selection_set(p)
				sid := add_selection(p.arena, Selection_Node{
					kind       = .Inline_Fragment,
					name       = tcond,
					dirs_start = ds,
					dirs_count = dc,
					sels_start = ss,
					sels_count = sc,
				})
				push_scratch(p.arena, sid)
			}
		} else {
			// Field: `[alias:] name [(args)] [@dirs] [{ selectionSet }]`
			first := p_expect(p, .Name)
			alias := Span{}
			fname := first.span
			if p_match(p, .Colon) {
				alias = first.span
				fname = p_expect(p, .Name).span
			}
			as, ac := parse_arguments(p, false)
			ds, dc := parse_directives(p, false, .FIELD)
			ss, sc: i32 = 0, 0
			if p_cur(p).kind == .LBrace {
				ss, sc = parse_selection_set(p)
			}
			sid := add_selection(p.arena, Selection_Node{
				kind       = .Field,
				alias      = alias,
				name       = fname,
				args_start = as,
				args_count = ac,
				dirs_start = ds,
				dirs_count = dc,
				sels_start = ss,
				sels_count = sc,
			})
			push_scratch(p.arena, sid)
		}
		if p.pos == start_pos {
			p.arena.parse_errors += 1
			p_adv(p)
		}
	}
	if p.arena.scratch_top == mark {
		// Spec: SelectionSet MUST NOT be empty
		p.arena.parse_errors += 1
	}
	p_expect(p, .RBrace)
	return commit_scratch(p.arena, mark)
}

parse_var_defs :: proc "contextless" (p: ^Parser) -> (i32, i32) {
	if !p_match(p, .LParen) do return 0, 0
	mark := p.arena.scratch_top
	for p_cur(p).kind != .RParen && p_cur(p).kind != .EOF {
		p_expect(p, .Dollar)
		vname := p_expect(p, .Name)
		p_expect(p, .Colon)
		tref := parse_type_ref(p)
		dval: i32 = -1
		if p_match(p, .Equals) {
			dval = parse_value(p, true)
		}
		ds, dc := parse_directives(p, true, .VARIABLE_DEFINITION)
		vid := add_var_def(p.arena, Var_Def_Node{
			name        = vname.span,
			type_ref    = tref,
			default_val = dval,
			dirs_start  = ds,
			dirs_count  = dc,
		})
		push_scratch(p.arena, vid)
	}
	p_expect(p, .RParen)
	return commit_scratch(p.arena, mark)
}

parse_input_val_defs :: proc "contextless" (p: ^Parser, open_tok: Token_Kind, close_tok: Token_Kind, loc: Dir_Loc) -> (i32, i32) {
	if !p_match(p, open_tok) do return 0, 0
	mark := p.arena.scratch_top
	for p_cur(p).kind != close_tok && p_cur(p).kind != .EOF {
		desc := parse_description(p)
		nm := p_expect(p, .Name)
		p_expect(p, .Colon)
		tref := parse_type_ref(p)
		dval: i32 = -1
		if p_match(p, .Equals) {
			dval = parse_value(p, true)
		}
		ds, dc := parse_directives(p, true, loc)
		id := add_input_val(p.arena, Input_Val_Def{
			desc        = desc,
			name        = nm.span,
			type_ref    = tref,
			default_val = dval,
			dirs_start  = ds,
			dirs_count  = dc,
		})
		push_scratch(p.arena, id)
	}
	p_expect(p, close_tok)
	return commit_scratch(p.arena, mark)
}

parse_field_defs :: proc "contextless" (p: ^Parser) -> (i32, i32) {
	if !p_match(p, .LBrace) do return 0, 0
	mark := p.arena.scratch_top
	for p_cur(p).kind != .RBrace && p_cur(p).kind != .EOF {
		desc := parse_description(p)
		nm := p_expect(p, .Name)
		as, ac := parse_input_val_defs(p, .LParen, .RParen, .ARGUMENT_DEFINITION)
		p_expect(p, .Colon)
		tref := parse_type_ref(p)
		ds, dc := parse_directives(p, true, .FIELD_DEFINITION)
		fid := add_field_def(p.arena, Field_Def_Node{
			desc       = desc,
			name       = nm.span,
			args_start = as,
			args_count = ac,
			type_ref   = tref,
			dirs_start = ds,
			dirs_count = dc,
		})
		push_scratch(p.arena, fid)
	}
	p_expect(p, .RBrace)
	return commit_scratch(p.arena, mark)
}

parse_implements :: proc "contextless" (p: ^Parser) -> (i32, i32) {
	if !p_match_kw(p, "implements") do return 0, 0
	p_match(p, .Amp) // optional leading `&`
	mark := p.arena.scratch_top
	for {
		nm := p_expect(p, .Name)
		sid := add_span(p.arena, nm.span)
		push_scratch(p.arena, sid)
		if !p_match(p, .Amp) do break
	}
	return commit_scratch(p.arena, mark)
}

parse_dir_location :: proc "contextless" (lex: ^Lexer_State, sp: Span) -> (Dir_Loc, bool) {
	if span_eq_str(lex, sp, "QUERY")                  do return .QUERY, true
	if span_eq_str(lex, sp, "MUTATION")               do return .MUTATION, true
	if span_eq_str(lex, sp, "SUBSCRIPTION")           do return .SUBSCRIPTION, true
	if span_eq_str(lex, sp, "FIELD")                  do return .FIELD, true
	if span_eq_str(lex, sp, "FRAGMENT_DEFINITION")    do return .FRAGMENT_DEFINITION, true
	if span_eq_str(lex, sp, "FRAGMENT_SPREAD")        do return .FRAGMENT_SPREAD, true
	if span_eq_str(lex, sp, "INLINE_FRAGMENT")        do return .INLINE_FRAGMENT, true
	if span_eq_str(lex, sp, "VARIABLE_DEFINITION")    do return .VARIABLE_DEFINITION, true
	if span_eq_str(lex, sp, "SCHEMA")                 do return .SCHEMA, true
	if span_eq_str(lex, sp, "SCALAR")                 do return .SCALAR, true
	if span_eq_str(lex, sp, "OBJECT")                 do return .OBJECT, true
	if span_eq_str(lex, sp, "FIELD_DEFINITION")       do return .FIELD_DEFINITION, true
	if span_eq_str(lex, sp, "ARGUMENT_DEFINITION")    do return .ARGUMENT_DEFINITION, true
	if span_eq_str(lex, sp, "INTERFACE")              do return .INTERFACE, true
	if span_eq_str(lex, sp, "UNION")                  do return .UNION, true
	if span_eq_str(lex, sp, "ENUM")                   do return .ENUM, true
	if span_eq_str(lex, sp, "ENUM_VALUE")             do return .ENUM_VALUE, true
	if span_eq_str(lex, sp, "INPUT_OBJECT")           do return .INPUT_OBJECT, true
	if span_eq_str(lex, sp, "INPUT_FIELD_DEFINITION") do return .INPUT_FIELD_DEFINITION, true
	return .QUERY, false
}

parse_document :: proc "contextless" (lex: ^Lexer_State, arena: ^Doc_Arena) {
	arena_reset(arena)
	p := Parser{lex = lex, arena = arena, pos = 0}

	for p_cur(&p).kind != .EOF {
		start_pos := p.pos
		t := p_cur(&p)

		// Shorthand anonymous query `{ ... }`
		if t.kind == .LBrace {
			ss, sc := parse_selection_set(&p)
			add_def(arena, Def_Node{
				kind       = .Op_Query,
				sels_start = ss,
				sels_count = sc,
			})
			continue
		}

		// Optional description for SDL TypeSystem definitions
		desc := parse_description(&p)
		t = p_cur(&p)
		if t.kind != .Name {
			arena.parse_errors += 1
			p_adv(&p)
			continue
		}

		if p_is_kw(&p, "query") || p_is_kw(&p, "mutation") || p_is_kw(&p, "subscription") {
			kw := p_adv(&p)
			dk := Def_Kind.Op_Query
			dloc := Dir_Loc.QUERY
			if span_eq_str(lex, kw.span, "mutation") {
				dk = .Op_Mutation
				dloc = .MUTATION
			} else if span_eq_str(lex, kw.span, "subscription") {
				dk = .Op_Subscription
				dloc = .SUBSCRIPTION
			}
			op_name := Span{}
			if p_cur(&p).kind == .Name {
				op_name = p_adv(&p).span
			}
			vs, vc := parse_var_defs(&p)
			ds, dc := parse_directives(&p, false, dloc)
			ss, sc := parse_selection_set(&p)
			add_def(arena, Def_Node{
				kind       = dk,
				name       = op_name,
				vars_start = vs,
				vars_count = vc,
				dirs_start = ds,
				dirs_count = dc,
				sels_start = ss,
				sels_count = sc,
			})
		} else if p_match_kw(&p, "fragment") {
			fname := p_expect(&p, .Name)
			// Spec rule: FragmentName cannot be `on`
			if span_eq_str(lex, fname.span, "on") {
				arena.parse_errors += 1
			}
			if !p_match_kw(&p, "on") {
				arena.parse_errors += 1
			}
			tcond := p_expect(&p, .Name)
			ds, dc := parse_directives(&p, false, .FRAGMENT_DEFINITION)
			ss, sc := parse_selection_set(&p)
			add_def(arena, Def_Node{
				kind       = .Fragment_Def,
				name       = fname.span,
				type_cond  = tcond.span,
				dirs_start = ds,
				dirs_count = dc,
				sels_start = ss,
				sels_count = sc,
			})
		} else if p_match_kw(&p, "extend") {
			parse_type_extension(&p)
		} else {
			parse_type_system_def(&p, desc)
		}

		if p.pos == start_pos {
			arena.parse_errors += 1
			p_adv(&p)
		}
	}
}

parse_schema_roots :: proc "contextless" (p: ^Parser, d: ^Def_Node) {
	if !p_match(p, .LBrace) do return
	for p_cur(p).kind != .RBrace && p_cur(p).kind != .EOF {
		op := p_expect(p, .Name)
		p_expect(p, .Colon)
		tn := p_expect(p, .Name)
		if span_eq_str(p.lex, op.span, "query") {
			d.query_type = tn.span
		} else if span_eq_str(p.lex, op.span, "mutation") {
			d.mut_type = tn.span
		} else if span_eq_str(p.lex, op.span, "subscription") {
			d.sub_type = tn.span
		} else {
			p.arena.parse_errors += 1
		}
	}
	p_expect(p, .RBrace)
}

parse_type_system_def :: proc "contextless" (p: ^Parser, desc: Span) {
	if p_match_kw(p, "schema") {
		ds, dc := parse_directives(p, true, .SCHEMA)
		d := Def_Node{kind = .Schema_Def, desc = desc, dirs_start = ds, dirs_count = dc}
		parse_schema_roots(p, &d)
		add_def(p.arena, d)
	} else if p_match_kw(p, "scalar") {
		nm := p_expect(p, .Name)
		ds, dc := parse_directives(p, true, .SCALAR)
		add_def(p.arena, Def_Node{kind = .Scalar_Def, desc = desc, name = nm.span, dirs_start = ds, dirs_count = dc})
	} else if p_match_kw(p, "type") {
		nm := p_expect(p, .Name)
		is, ic := parse_implements(p)
		ds, dc := parse_directives(p, true, .OBJECT)
		ms, mc := parse_field_defs(p)
		add_def(p.arena, Def_Node{
			kind          = .Object_Def,
			desc          = desc,
			name          = nm.span,
			impl_start    = is,
			impl_count    = ic,
			dirs_start    = ds,
			dirs_count    = dc,
			members_start = ms,
			members_count = mc,
		})
	} else if p_match_kw(p, "interface") {
		nm := p_expect(p, .Name)
		is, ic := parse_implements(p)
		ds, dc := parse_directives(p, true, .INTERFACE)
		ms, mc := parse_field_defs(p)
		add_def(p.arena, Def_Node{
			kind          = .Interface_Def,
			desc          = desc,
			name          = nm.span,
			impl_start    = is,
			impl_count    = ic,
			dirs_start    = ds,
			dirs_count    = dc,
			members_start = ms,
			members_count = mc,
		})
	} else if p_match_kw(p, "union") {
		nm := p_expect(p, .Name)
		ds, dc := parse_directives(p, true, .UNION)
		ms, mc: i32 = 0, 0
		if p_match(p, .Equals) {
			p_match(p, .Pipe) // optional leading `|`
			mark := p.arena.scratch_top
			for {
				mem := p_expect(p, .Name)
				sid := add_span(p.arena, mem.span)
				push_scratch(p.arena, sid)
				if !p_match(p, .Pipe) do break
			}
			ms, mc = commit_scratch(p.arena, mark)
		}
		add_def(p.arena, Def_Node{
			kind       = .Union_Def,
			desc       = desc,
			name       = nm.span,
			dirs_start = ds,
			dirs_count = dc,
			impl_start = ms,
			impl_count = mc,
		})
	} else if p_match_kw(p, "enum") {
		nm := p_expect(p, .Name)
		ds, dc := parse_directives(p, true, .ENUM)
		ms, mc: i32 = 0, 0
		if p_match(p, .LBrace) {
			mark := p.arena.scratch_top
			for p_cur(p).kind != .RBrace && p_cur(p).kind != .EOF {
				edesc := parse_description(p)
				ev := p_expect(p, .Name)
				// Spec: EnumValue cannot be true, false, null
				if span_eq_str(p.lex, ev.span, "true") || span_eq_str(p.lex, ev.span, "false") || span_eq_str(p.lex, ev.span, "null") {
					p.arena.parse_errors += 1
				}
				eds, edc := parse_directives(p, true, .ENUM_VALUE)
				eid := add_enum_val(p.arena, Enum_Val_Def{desc = edesc, name = ev.span, dirs_start = eds, dirs_count = edc})
				push_scratch(p.arena, eid)
			}
			p_expect(p, .RBrace)
			ms, mc = commit_scratch(p.arena, mark)
		}
		add_def(p.arena, Def_Node{
			kind          = .Enum_Def,
			desc          = desc,
			name          = nm.span,
			dirs_start    = ds,
			dirs_count    = dc,
			members_start = ms,
			members_count = mc,
		})
	} else if p_match_kw(p, "input") {
		nm := p_expect(p, .Name)
		ds, dc := parse_directives(p, true, .INPUT_OBJECT)
		ms, mc := parse_input_val_defs(p, .LBrace, .RBrace, .INPUT_FIELD_DEFINITION)
		add_def(p.arena, Def_Node{
			kind          = .Input_Object_Def,
			desc          = desc,
			name          = nm.span,
			dirs_start    = ds,
			dirs_count    = dc,
			members_start = ms,
			members_count = mc,
		})
	} else if p_match_kw(p, "directive") {
		p_expect(p, .At)
		nm := p_expect(p, .Name)
		as, ac := parse_input_val_defs(p, .LParen, .RParen, .ARGUMENT_DEFINITION)
		rep := p_match_kw(p, "repeatable")
		if !p_match_kw(p, "on") {
			p.arena.parse_errors += 1
		}
		p_match(p, .Pipe)
		locs := Dir_Loc_Set{}
		for {
			lt := p_expect(p, .Name)
			loc, ok := parse_dir_location(p.lex, lt.span)
			if ok {
				locs += {loc}
			} else {
				p.arena.parse_errors += 1
			}
			if !p_match(p, .Pipe) do break
		}
		add_def(p.arena, Def_Node{
			kind          = .Directive_Def,
			desc          = desc,
			name          = nm.span,
			members_start = as,
			members_count = ac,
			dir_locs      = locs,
			repeatable    = rep,
		})
	} else {
		p.arena.parse_errors += 1
		p_adv(p)
	}
}

parse_type_extension :: proc "contextless" (p: ^Parser) {
	if p_match_kw(p, "schema") {
		ds, dc := parse_directives(p, true, .SCHEMA)
		d := Def_Node{kind = .Extend_Schema, dirs_start = ds, dirs_count = dc}
		parse_schema_roots(p, &d)
		add_def(p.arena, d)
	} else if p_match_kw(p, "type") {
		nm := p_expect(p, .Name)
		is, ic := parse_implements(p)
		ds, dc := parse_directives(p, true, .OBJECT)
		ms, mc := parse_field_defs(p)
		add_def(p.arena, Def_Node{
			kind          = .Extend_Object,
			name          = nm.span,
			impl_start    = is,
			impl_count    = ic,
			dirs_start    = ds,
			dirs_count    = dc,
			members_start = ms,
			members_count = mc,
		})
	} else if p_match_kw(p, "interface") {
		nm := p_expect(p, .Name)
		is, ic := parse_implements(p)
		ds, dc := parse_directives(p, true, .INTERFACE)
		ms, mc := parse_field_defs(p)
		add_def(p.arena, Def_Node{
			kind          = .Extend_Interface,
			name          = nm.span,
			impl_start    = is,
			impl_count    = ic,
			dirs_start    = ds,
			dirs_count    = dc,
			members_start = ms,
			members_count = mc,
		})
	} else if p_match_kw(p, "union") {
		nm := p_expect(p, .Name)
		ds, dc := parse_directives(p, true, .UNION)
		ms, mc: i32 = 0, 0
		if p_match(p, .Equals) {
			p_match(p, .Pipe)
			mark := p.arena.scratch_top
			for {
				mem := p_expect(p, .Name)
				push_scratch(p.arena, add_span(p.arena, mem.span))
				if !p_match(p, .Pipe) do break
			}
			ms, mc = commit_scratch(p.arena, mark)
		}
		add_def(p.arena, Def_Node{kind = .Extend_Union, name = nm.span, dirs_start = ds, dirs_count = dc, impl_start = ms, impl_count = mc})
	} else if p_match_kw(p, "enum") {
		nm := p_expect(p, .Name)
		ds, dc := parse_directives(p, true, .ENUM)
		ms, mc: i32 = 0, 0
		if p_match(p, .LBrace) {
			mark := p.arena.scratch_top
			for p_cur(p).kind != .RBrace && p_cur(p).kind != .EOF {
				edesc := parse_description(p)
				ev := p_expect(p, .Name)
				eds, edc := parse_directives(p, true, .ENUM_VALUE)
				push_scratch(p.arena, add_enum_val(p.arena, Enum_Val_Def{desc = edesc, name = ev.span, dirs_start = eds, dirs_count = edc}))
			}
			p_expect(p, .RBrace)
			ms, mc = commit_scratch(p.arena, mark)
		}
		add_def(p.arena, Def_Node{kind = .Extend_Enum, name = nm.span, dirs_start = ds, dirs_count = dc, members_start = ms, members_count = mc})
	} else if p_match_kw(p, "input") {
		nm := p_expect(p, .Name)
		ds, dc := parse_directives(p, true, .INPUT_OBJECT)
		ms, mc := parse_input_val_defs(p, .LBrace, .RBrace, .INPUT_FIELD_DEFINITION)
		add_def(p.arena, Def_Node{kind = .Extend_Input, name = nm.span, dirs_start = ds, dirs_count = dc, members_start = ms, members_count = mc})
	} else {
		p.arena.parse_errors += 1
		p_adv(p)
	}
}
