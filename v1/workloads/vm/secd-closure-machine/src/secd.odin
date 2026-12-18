package main

locate_env :: proc "contextless" (h: ^Heap, env: u32, frame_idx, slot_idx: u32) -> u32 {
	e := env
	for _ in 0 ..< frame_idx {
		if e == NIL_IDX || h.cells[e].tag != .CONS do return NIL_IDX
		e = h.cells[e].b
	}
	if e == NIL_IDX || h.cells[e].tag != .CONS do return NIL_IDX
	rib := h.cells[e].a
	for _ in 0 ..< slot_idx {
		if rib == NIL_IDX || h.cells[rib].tag != .CONS do return NIL_IDX
		rib = h.cells[rib].b
	}
	if rib == NIL_IDX || h.cells[rib].tag != .CONS do return NIL_IDX
	return h.cells[rib].a
}

secd_run :: proc "contextless" (h: ^Heap, prog: u32, max_steps: u64) -> (result: u32, steps: u64, ok: bool) {
	h.prog_root = prog
	h.reg_s = NIL_IDX
	h.reg_e = NIL_IDX
	h.reg_c = prog
	h.reg_d = NIL_IDX

	for steps < max_steps {
		if h.reg_c == NIL_IDX || h.cells[h.reg_c].tag != .CONS {
			return NIL_IDX, steps, false
		}
		inst_idx := h.cells[h.reg_c].a
		next_c := h.cells[h.reg_c].b
		if h.cells[inst_idx].tag != .OP {
			return NIL_IDX, steps, false
		}
		inst := h.cells[inst_idx]
		steps += 1

		switch inst.op {
		case .OP_STOP:
			if h.reg_s == NIL_IDX do return NIL_IDX, steps, false
			return h.cells[h.reg_s].a, steps, true

		case .OP_NIL:
			h.reg_s = mk_cons(h, NIL_IDX, h.reg_s)
			h.reg_c = next_c

		case .OP_LDC:
			h.reg_s = mk_cons(h, inst.a, h.reg_s)
			h.reg_c = next_c

		case .OP_LD:
			val := locate_env(h, h.reg_e, inst.a, inst.b)
			h.reg_s = mk_cons(h, val, h.reg_s)
			h.reg_c = next_c

		case .OP_LDF:
			cl := mk_closure(h, inst.a, h.reg_e)
			h.reg_s = mk_cons(h, cl, h.reg_s)
			h.reg_c = next_c

		case .OP_AP:
			if h.reg_s == NIL_IDX || h.cells[h.reg_s].b == NIL_IDX do return NIL_IDX, steps, false
			cl := h.cells[h.reg_s].a
			args := h.cells[h.cells[h.reg_s].b].a
			s_rest := h.cells[h.cells[h.reg_s].b].b
			if h.cells[cl].tag != .CLOSURE do return NIL_IDX, steps, false
			code_c := h.cells[cl].a
			env_c := h.cells[cl].b

			// Push (s_rest . (E . (next_c . D))) onto D
			d1 := mk_cons(h, next_c, h.reg_d)
			d2 := mk_cons(h, h.reg_e, d1)
			h.reg_d = mk_cons(h, s_rest, d2)
			h.reg_e = mk_cons(h, args, env_c)
			h.reg_s = NIL_IDX
			h.reg_c = code_c

		case .OP_RTN:
			if h.reg_s == NIL_IDX || h.reg_d == NIL_IDX do return NIL_IDX, steps, false
			res := h.cells[h.reg_s].a
			s_prev := h.cells[h.reg_d].a
			d1 := h.cells[h.reg_d].b
			e_prev := h.cells[d1].a
			d2 := h.cells[d1].b
			c_prev := h.cells[d2].a
			d_prev := h.cells[d2].b

			h.reg_d = d_prev
			h.reg_e = e_prev
			h.reg_c = c_prev
			h.reg_s = mk_cons(h, res, s_prev)

		case .OP_DUM:
			h.reg_e = mk_cons(h, NIL_IDX, h.reg_e)
			h.reg_c = next_c

		case .OP_RAP:
			if h.reg_s == NIL_IDX || h.cells[h.reg_s].b == NIL_IDX do return NIL_IDX, steps, false
			cl := h.cells[h.reg_s].a
			args := h.cells[h.cells[h.reg_s].b].a
			s_rest := h.cells[h.cells[h.reg_s].b].b
			if h.cells[cl].tag != .CLOSURE do return NIL_IDX, steps, false
			code_c := h.cells[cl].a
			env_c := h.cells[cl].b
			if env_c == NIL_IDX || h.cells[env_c].tag != .CONS do return NIL_IDX, steps, false

			// Patch dummy rib in place (rplaca)
			h.cells[env_c].a = args
			e_outer := h.cells[h.reg_e].b

			d1 := mk_cons(h, next_c, h.reg_d)
			d2 := mk_cons(h, e_outer, d1)
			h.reg_d = mk_cons(h, s_rest, d2)
			h.reg_e = env_c
			h.reg_s = NIL_IDX
			h.reg_c = code_c

		case .OP_SEL:
			if h.reg_s == NIL_IDX do return NIL_IDX, steps, false
			cond := h.cells[h.reg_s].a
			h.reg_s = h.cells[h.reg_s].b
			h.reg_d = mk_cons(h, next_c, h.reg_d)
			is_true := h.cells[cond].tag == .BOOL && h.cells[cond].ival != 0
			h.reg_c = is_true ? inst.a : inst.b

		case .OP_JOIN:
			if h.reg_d == NIL_IDX do return NIL_IDX, steps, false
			h.reg_c = h.cells[h.reg_d].a
			h.reg_d = h.cells[h.reg_d].b

		case .OP_CONS:
			a := h.cells[h.reg_s].a
			b := h.cells[h.cells[h.reg_s].b].a
			rest := h.cells[h.cells[h.reg_s].b].b
			c := mk_cons(h, a, b)
			h.reg_s = mk_cons(h, c, rest)
			h.reg_c = next_c

		case .OP_CAR:
			pair := h.cells[h.reg_s].a
			rest := h.cells[h.reg_s].b
			val := (pair != NIL_IDX && h.cells[pair].tag == .CONS) ? h.cells[pair].a : NIL_IDX
			h.reg_s = mk_cons(h, val, rest)
			h.reg_c = next_c

		case .OP_CDR:
			pair := h.cells[h.reg_s].a
			rest := h.cells[h.reg_s].b
			val := (pair != NIL_IDX && h.cells[pair].tag == .CONS) ? h.cells[pair].b : NIL_IDX
			h.reg_s = mk_cons(h, val, rest)
			h.reg_c = next_c

		case .OP_ATOM:
			v := h.cells[h.reg_s].a
			rest := h.cells[h.reg_s].b
			is_atom := h.cells[v].tag != .CONS
			b := mk_bool(h, is_atom)
			h.reg_s = mk_cons(h, b, rest)
			h.reg_c = next_c

		case .OP_NULL:
			v := h.cells[h.reg_s].a
			rest := h.cells[h.reg_s].b
			b := mk_bool(h, h.cells[v].tag == .NIL)
			h.reg_s = mk_cons(h, b, rest)
			h.reg_c = next_c

		case .OP_EQ:
			a := h.cells[h.reg_s].a
			b := h.cells[h.cells[h.reg_s].b].a
			rest := h.cells[h.cells[h.reg_s].b].b
			ca := h.cells[a]
			cb := h.cells[b]
			eq := (ca.tag == cb.tag) && ((ca.tag == .NIL) || ((ca.tag == .INT || ca.tag == .BOOL) && ca.ival == cb.ival))
			res := mk_bool(h, eq)
			h.reg_s = mk_cons(h, res, rest)
			h.reg_c = next_c

		case .OP_ADD, .OP_SUB, .OP_MUL, .OP_DIV, .OP_MOD, .OP_LT, .OP_LE:
			// Stack top is b, second is a -> compute a op b (matching LispKit SECD: push arg1, push arg2, op? Wait: let's define top=a, second=b so push y, push x, SUB -> x - y!)
			top := h.cells[h.reg_s].a
			sec := h.cells[h.cells[h.reg_s].b].a
			rest := h.cells[h.cells[h.reg_s].b].b
			va := h.cells[top].ival
			vb := h.cells[sec].ival
			res: u32 = NIL_IDX
			#partial switch inst.op {
			case .OP_ADD: res = mk_int(h, va + vb)
			case .OP_SUB: res = mk_int(h, va - vb)
			case .OP_MUL: res = mk_int(h, va * vb)
			case .OP_DIV: res = mk_int(h, vb != 0 ? va / vb : 0)
			case .OP_MOD: res = mk_int(h, vb != 0 ? va % vb : 0)
			case .OP_LT:  res = mk_bool(h, va < vb)
			case .OP_LE:  res = mk_bool(h, va <= vb)
			}
			h.reg_s = mk_cons(h, res, rest)
			h.reg_c = next_c
		}
	}
	return NIL_IDX, steps, false
}
