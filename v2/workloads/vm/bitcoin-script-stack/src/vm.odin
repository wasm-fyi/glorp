package main

MAX_STACK_ITEMS :: 64
MAX_ELEM_BYTES  :: 80
MAX_IF_DEPTH    :: 32

StackElem :: struct {
	len:  u16,
	data: [MAX_ELEM_BYTES]u8,
}

ScriptStack :: struct {
	top:   int,
	items: [MAX_STACK_ITEMS]StackElem,
}

TxContext :: struct {
	tx_locktime: u32,
	tx_sequence: u32,
	tx_sighash:  [32]u8,
}

VmResult :: struct {
	err:         ScriptError,
	ops_executed: u32,
	final_depth: u32,
	top_hash:    u64,
}

stack_push :: proc "contextless" (s: ^ScriptStack, data: []u8) -> ScriptError {
	if s.top >= MAX_STACK_ITEMS {
		return .STACK_OVERFLOW
	}
	if len(data) > MAX_ELEM_BYTES {
		return .INVALID_PUSH
	}
	elem := &s.items[s.top]
	elem.len = u16(len(data))
	for i in 0 ..< len(data) {
		elem.data[i] = data[i]
	}
	s.top += 1
	return .OK
}

stack_push_num :: proc "contextless" (s: ^ScriptStack, v: i64) -> ScriptError {
	buf: [16]u8
	n := encode_scriptnum(v, buf[:])
	return stack_push(s, buf[:n])
}

stack_push_bool :: proc "contextless" (s: ^ScriptStack, b: bool) -> ScriptError {
	if b {
		one := [1]u8{1}
		return stack_push(s, one[:])
	}
	return stack_push(s, nil)
}

stack_pop :: proc "contextless" (s: ^ScriptStack, out: ^StackElem) -> ScriptError {
	if s.top <= 0 {
		return .STACK_UNDERFLOW
	}
	s.top -= 1
	out^ = s.items[s.top]
	return .OK
}

stack_peek :: proc "contextless" (s: ^ScriptStack, depth: int) -> (^StackElem, ScriptError) {
	if depth < 0 || depth >= s.top {
		return nil, .STACK_UNDERFLOW
	}
	return &s.items[s.top - 1 - depth], .OK
}

elem_slice :: #force_inline proc "contextless" (e: ^StackElem) -> []u8 {
	return e.data[:e.len]
}

exec_tapscript :: proc "contextless" (script: []u8, witness: []StackElem, tx: ^TxContext) -> VmResult {
	main_stack: ScriptStack
	alt_stack: ScriptStack
	if_stack: [MAX_IF_DEPTH]bool
	if_depth := 0
	false_count := 0

	// Load initial witness stack
	for i in 0 ..< len(witness) {
		w := witness[i]
		if err := stack_push(&main_stack, w.data[:w.len]); err != .OK {
			return VmResult{err = err}
		}
	}

	pc := 0
	n := len(script)
	ops: u32 = 0

	for pc < n {
		op := script[pc]
		pc += 1
		executing := (false_count == 0)

		// Disabled opcodes fail immediately even in unexecuted OP_IF branches
		if is_disabled_opcode(op) {
			return VmResult{err = .DISABLED_OPCODE, ops_executed = ops}
		}

		// Push data opcodes
		if op <= OP_PUSHDATA4 {
			push_len := 0
			if op == OP_0 {
				push_len = 0
			} else if op < OP_PUSHDATA1 {
				push_len = int(op)
			} else if op == OP_PUSHDATA1 {
				if pc >= n { return VmResult{err = .INVALID_PUSH, ops_executed = ops} }
				push_len = int(script[pc])
				pc += 1
			} else if op == OP_PUSHDATA2 {
				if pc + 2 > n { return VmResult{err = .INVALID_PUSH, ops_executed = ops} }
				push_len = int(script[pc]) | (int(script[pc + 1]) << 8)
				pc += 2
			} else {
				if pc + 4 > n { return VmResult{err = .INVALID_PUSH, ops_executed = ops} }
				push_len = int(script[pc]) | (int(script[pc + 1]) << 8) | (int(script[pc + 2]) << 16) | (int(script[pc + 3]) << 24)
				pc += 4
			}
			if push_len < 0 || pc + push_len > n {
				return VmResult{err = .INVALID_PUSH, ops_executed = ops}
			}
			payload := script[pc : pc + push_len]
			pc += push_len
			if executing {
				if !check_minimal_push(op, payload) {
					return VmResult{err = .MINIMALDATA, ops_executed = ops}
				}
				if err := stack_push(&main_stack, payload); err != .OK {
					return VmResult{err = err, ops_executed = ops}
				}
			}
			continue
		}

		ops += 1
		if op == OP_RESERVED || op == OP_VER || op == OP_VERIF || op == OP_VERNOTIF {
			if executing || op == OP_VERIF || op == OP_VERNOTIF {
				return VmResult{err = .RESERVED_OPCODE, ops_executed = ops}
			}
			continue
		}

		// Conditional flow control
		if op == OP_IF || op == OP_NOTIF {
			cond := false
			if executing {
				top_elem: StackElem
				if err := stack_pop(&main_stack, &top_elem); err != .OK {
					return VmResult{err = err, ops_executed = ops}
				}
				// BIP342 MINIMALIF rule: argument must be empty or [0x01]
				if top_elem.len > 1 || (top_elem.len == 1 && top_elem.data[0] != 1) {
					return VmResult{err = .MINIMALDATA, ops_executed = ops}
				}
				cond = (top_elem.len == 1)
				if op == OP_NOTIF {
					cond = !cond
				}
			}
			if if_depth >= MAX_IF_DEPTH {
				return VmResult{err = .UNBALANCED_CONDITIONAL, ops_executed = ops}
			}
			if_stack[if_depth] = cond
			if_depth += 1
			if !cond {
				false_count += 1
			}
			continue
		}
		if op == OP_ELSE {
			if if_depth == 0 {
				return VmResult{err = .UNBALANCED_CONDITIONAL, ops_executed = ops}
			}
			prev := if_stack[if_depth - 1]
			if_stack[if_depth - 1] = !prev
			if prev {
				false_count += 1
			} else {
				false_count -= 1
			}
			continue
		}
		if op == OP_ENDIF {
			if if_depth == 0 {
				return VmResult{err = .UNBALANCED_CONDITIONAL, ops_executed = ops}
			}
			if_depth -= 1
			if !if_stack[if_depth] {
				false_count -= 1
			}
			continue
		}

		if !executing {
			continue
		}

		if op == OP_1NEGATE {
			if err := stack_push_num(&main_stack, -1); err != .OK {
				return VmResult{err = err, ops_executed = ops}
			}
			continue
		}
		if op >= OP_1 && op <= OP_16 {
			if err := stack_push_num(&main_stack, i64(op - OP_1 + 1)); err != .OK {
				return VmResult{err = err, ops_executed = ops}
			}
			continue
		}

		switch op {
		case OP_NOP:
			// no-op
		case OP_VERIFY:
			e: StackElem
			if err := stack_pop(&main_stack, &e); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if !cast_to_bool(elem_slice(&e)) { return VmResult{err = .VERIFY_FAILED, ops_executed = ops} }
		case OP_RETURN:
			return VmResult{err = .OP_RETURN_HIT, ops_executed = ops}
		case OP_TOALTSTACK:
			e: StackElem
			if err := stack_pop(&main_stack, &e); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err := stack_push(&alt_stack, elem_slice(&e)); err != .OK { return VmResult{err = err, ops_executed = ops} }
		case OP_FROMALTSTACK:
			e: StackElem
			if alt_stack.top <= 0 { return VmResult{err = .ALTSTACK_UNDERFLOW, ops_executed = ops} }
			_ = stack_pop(&alt_stack, &e)
			if err := stack_push(&main_stack, elem_slice(&e)); err != .OK { return VmResult{err = err, ops_executed = ops} }
		case OP_2DROP:
			e: StackElem
			if err := stack_pop(&main_stack, &e); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err := stack_pop(&main_stack, &e); err != .OK { return VmResult{err = err, ops_executed = ops} }
		case OP_2DUP:
			e1, err1 := stack_peek(&main_stack, 1)
			if err1 != .OK { return VmResult{err = err1, ops_executed = ops} }
			e0, err0 := stack_peek(&main_stack, 0)
			if err0 != .OK { return VmResult{err = err0, ops_executed = ops} }
			c1, c0 := e1^, e0^
			if err := stack_push(&main_stack, elem_slice(&c1)); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err := stack_push(&main_stack, elem_slice(&c0)); err != .OK { return VmResult{err = err, ops_executed = ops} }
		case OP_3DUP:
			e2, err2 := stack_peek(&main_stack, 2)
			if err2 != .OK { return VmResult{err = err2, ops_executed = ops} }
			e1, _ := stack_peek(&main_stack, 1)
			e0, _ := stack_peek(&main_stack, 0)
			c2, c1, c0 := e2^, e1^, e0^
			if err := stack_push(&main_stack, elem_slice(&c2)); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err := stack_push(&main_stack, elem_slice(&c1)); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err := stack_push(&main_stack, elem_slice(&c0)); err != .OK { return VmResult{err = err, ops_executed = ops} }
		case OP_2OVER:
			e3, err3 := stack_peek(&main_stack, 3)
			if err3 != .OK { return VmResult{err = err3, ops_executed = ops} }
			e2, _ := stack_peek(&main_stack, 2)
			c3, c2 := e3^, e2^
			if err := stack_push(&main_stack, elem_slice(&c3)); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err := stack_push(&main_stack, elem_slice(&c2)); err != .OK { return VmResult{err = err, ops_executed = ops} }
		case OP_2ROT:
			if main_stack.top < 6 { return VmResult{err = .STACK_UNDERFLOW, ops_executed = ops} }
			base := main_stack.top - 6
			a0, a1 := main_stack.items[base], main_stack.items[base + 1]
			for i in 0 ..< 4 {
				main_stack.items[base + i] = main_stack.items[base + i + 2]
			}
			main_stack.items[base + 4] = a0
			main_stack.items[base + 5] = a1
		case OP_2SWAP:
			if main_stack.top < 4 { return VmResult{err = .STACK_UNDERFLOW, ops_executed = ops} }
			base := main_stack.top - 4
			a0, a1 := main_stack.items[base], main_stack.items[base + 1]
			main_stack.items[base] = main_stack.items[base + 2]
			main_stack.items[base + 1] = main_stack.items[base + 3]
			main_stack.items[base + 2] = a0
			main_stack.items[base + 3] = a1
		case OP_IFDUP:
			e, err := stack_peek(&main_stack, 0)
			if err != .OK { return VmResult{err = err, ops_executed = ops} }
			if cast_to_bool(elem_slice(e)) {
				c := e^
				if err2 := stack_push(&main_stack, elem_slice(&c)); err2 != .OK { return VmResult{err = err2, ops_executed = ops} }
			}
		case OP_DEPTH:
			if err := stack_push_num(&main_stack, i64(main_stack.top)); err != .OK { return VmResult{err = err, ops_executed = ops} }
		case OP_DROP:
			e: StackElem
			if err := stack_pop(&main_stack, &e); err != .OK { return VmResult{err = err, ops_executed = ops} }
		case OP_DUP:
			e, err := stack_peek(&main_stack, 0)
			if err != .OK { return VmResult{err = err, ops_executed = ops} }
			c := e^
			if err2 := stack_push(&main_stack, elem_slice(&c)); err2 != .OK { return VmResult{err = err2, ops_executed = ops} }
		case OP_NIP:
			if main_stack.top < 2 { return VmResult{err = .STACK_UNDERFLOW, ops_executed = ops} }
			main_stack.items[main_stack.top - 2] = main_stack.items[main_stack.top - 1]
			main_stack.top -= 1
		case OP_OVER:
			e, err := stack_peek(&main_stack, 1)
			if err != .OK { return VmResult{err = err, ops_executed = ops} }
			c := e^
			if err2 := stack_push(&main_stack, elem_slice(&c)); err2 != .OK { return VmResult{err = err2, ops_executed = ops} }
		case OP_PICK, OP_ROLL:
			en: StackElem
			if err := stack_pop(&main_stack, &en); err != .OK { return VmResult{err = err, ops_executed = ops} }
			idx, nerr := decode_scriptnum(elem_slice(&en))
			if nerr != .OK { return VmResult{err = nerr, ops_executed = ops} }
			if idx < 0 || idx >= i64(main_stack.top) { return VmResult{err = .STACK_UNDERFLOW, ops_executed = ops} }
			pos := main_stack.top - 1 - int(idx)
			picked := main_stack.items[pos]
			if op == OP_ROLL {
				for j := pos; j < main_stack.top - 1; j += 1 {
					main_stack.items[j] = main_stack.items[j + 1]
				}
				main_stack.top -= 1
			}
			if err := stack_push(&main_stack, elem_slice(&picked)); err != .OK { return VmResult{err = err, ops_executed = ops} }
		case OP_ROT:
			if main_stack.top < 3 { return VmResult{err = .STACK_UNDERFLOW, ops_executed = ops} }
			base := main_stack.top - 3
			a := main_stack.items[base]
			main_stack.items[base] = main_stack.items[base + 1]
			main_stack.items[base + 1] = main_stack.items[base + 2]
			main_stack.items[base + 2] = a
		case OP_SWAP:
			if main_stack.top < 2 { return VmResult{err = .STACK_UNDERFLOW, ops_executed = ops} }
			a := main_stack.items[main_stack.top - 2]
			main_stack.items[main_stack.top - 2] = main_stack.items[main_stack.top - 1]
			main_stack.items[main_stack.top - 1] = a
		case OP_TUCK:
			if main_stack.top < 2 { return VmResult{err = .STACK_UNDERFLOW, ops_executed = ops} }
			top_copy := main_stack.items[main_stack.top - 1]
			second := main_stack.items[main_stack.top - 2]
			main_stack.items[main_stack.top - 2] = top_copy
			main_stack.items[main_stack.top - 1] = second
			if err := stack_push(&main_stack, elem_slice(&top_copy)); err != .OK { return VmResult{err = err, ops_executed = ops} }
		case OP_SIZE:
			e, err := stack_peek(&main_stack, 0)
			if err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err2 := stack_push_num(&main_stack, i64(e.len)); err2 != .OK { return VmResult{err = err2, ops_executed = ops} }

		case OP_EQUAL, OP_EQUALVERIFY:
			b, a: StackElem
			if err := stack_pop(&main_stack, &b); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err := stack_pop(&main_stack, &a); err != .OK { return VmResult{err = err, ops_executed = ops} }
			eq := simd_bytes_equal(elem_slice(&a), elem_slice(&b))
			if op == OP_EQUALVERIFY {
				if !eq { return VmResult{err = .VERIFY_FAILED, ops_executed = ops} }
			} else {
				if err := stack_push_bool(&main_stack, eq); err != .OK { return VmResult{err = err, ops_executed = ops} }
			}

		// Unary arithmetic
		case OP_1ADD, OP_1SUB, OP_NEGATE, OP_ABS, OP_NOT, OP_0NOTEQUAL:
			ea: StackElem
			if err := stack_pop(&main_stack, &ea); err != .OK { return VmResult{err = err, ops_executed = ops} }
			v, verr := decode_scriptnum(elem_slice(&ea))
			if verr != .OK { return VmResult{err = verr, ops_executed = ops} }
			res: i64
			switch op {
			case OP_1ADD:      res = v + 1
			case OP_1SUB:      res = v - 1
			case OP_NEGATE:    res = -v
			case OP_ABS:       res = -v if v < 0 else v
			case OP_NOT:       res = 1 if v == 0 else 0
			case OP_0NOTEQUAL: res = 1 if v != 0 else 0
			}
			if err := stack_push_num(&main_stack, res); err != .OK { return VmResult{err = err, ops_executed = ops} }

		// Binary arithmetic & comparisons
		case OP_ADD, OP_SUB, OP_BOOLAND, OP_BOOLOR, OP_NUMEQUAL, OP_NUMEQUALVERIFY, OP_NUMNOTEQUAL,
		     OP_LESSTHAN, OP_GREATERTHAN, OP_LESSTHANOREQUAL, OP_GREATERTHANOREQUAL, OP_MIN, OP_MAX:
			eb, ea: StackElem
			if err := stack_pop(&main_stack, &eb); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err := stack_pop(&main_stack, &ea); err != .OK { return VmResult{err = err, ops_executed = ops} }
			a, e1 := decode_scriptnum(elem_slice(&ea))
			if e1 != .OK { return VmResult{err = e1, ops_executed = ops} }
			b, e2 := decode_scriptnum(elem_slice(&eb))
			if e2 != .OK { return VmResult{err = e2, ops_executed = ops} }
			res: i64
			switch op {
			case OP_ADD:                res = a + b
			case OP_SUB:                res = a - b
			case OP_BOOLAND:            res = 1 if (a != 0 && b != 0) else 0
			case OP_BOOLOR:             res = 1 if (a != 0 || b != 0) else 0
			case OP_NUMEQUAL:           res = 1 if a == b else 0
			case OP_NUMEQUALVERIFY:
				if a != b { return VmResult{err = .VERIFY_FAILED, ops_executed = ops} }
				continue
			case OP_NUMNOTEQUAL:        res = 1 if a != b else 0
			case OP_LESSTHAN:           res = 1 if a < b else 0
			case OP_GREATERTHAN:        res = 1 if a > b else 0
			case OP_LESSTHANOREQUAL:    res = 1 if a <= b else 0
			case OP_GREATERTHANOREQUAL: res = 1 if a >= b else 0
			case OP_MIN:                res = a if a < b else b
			case OP_MAX:                res = a if a > b else b
			}
			if err := stack_push_num(&main_stack, res); err != .OK { return VmResult{err = err, ops_executed = ops} }

		case OP_WITHIN:
			emax, emin, ex: StackElem
			if err := stack_pop(&main_stack, &emax); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err := stack_pop(&main_stack, &emin); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err := stack_pop(&main_stack, &ex); err != .OK { return VmResult{err = err, ops_executed = ops} }
			x, e0 := decode_scriptnum(elem_slice(&ex))
			if e0 != .OK { return VmResult{err = e0, ops_executed = ops} }
			lo, e1 := decode_scriptnum(elem_slice(&emin))
			if e1 != .OK { return VmResult{err = e1, ops_executed = ops} }
			hi, e2 := decode_scriptnum(elem_slice(&emax))
			if e2 != .OK { return VmResult{err = e2, ops_executed = ops} }
			if err := stack_push_bool(&main_stack, x >= lo && x < hi); err != .OK { return VmResult{err = err, ops_executed = ops} }

		case OP_SHA256, OP_HASH256:
			ea: StackElem
			if err := stack_pop(&main_stack, &ea); err != .OK { return VmResult{err = err, ops_executed = ops} }
			d1, d2: [32]u8
			sha256_digest(elem_slice(&ea), &d1)
			if op == OP_HASH256 {
				sha256_digest(d1[:], &d2)
				if err := stack_push(&main_stack, d2[:]); err != .OK { return VmResult{err = err, ops_executed = ops} }
			} else {
				if err := stack_push(&main_stack, d1[:]); err != .OK { return VmResult{err = err, ops_executed = ops} }
			}

		case OP_CHECKLOCKTIMEVERIFY:
			// BIP65: 5-byte scriptnum, peek (does not pop!), compare against tx_locktime
			ea, err := stack_peek(&main_stack, 0)
			if err != .OK { return VmResult{err = err, ops_executed = ops} }
			locktime, lerr := decode_scriptnum(elem_slice(ea), 5)
			if lerr != .OK { return VmResult{err = lerr, ops_executed = ops} }
			if locktime < 0 { return VmResult{err = .NEGATIVE_LOCKTIME, ops_executed = ops} }
			LOCKTIME_THRESHOLD :: 500_000_000
			tx_lt := i64(tx.tx_locktime)
			if !((tx_lt < LOCKTIME_THRESHOLD && locktime < LOCKTIME_THRESHOLD) ||
			     (tx_lt >= LOCKTIME_THRESHOLD && locktime >= LOCKTIME_THRESHOLD)) {
				return VmResult{err = .UNSATISFIED_LOCKTIME, ops_executed = ops}
			}
			if locktime > tx_lt { return VmResult{err = .UNSATISFIED_LOCKTIME, ops_executed = ops} }
			if tx.tx_sequence == 0xffff_ffff { return VmResult{err = .UNSATISFIED_LOCKTIME, ops_executed = ops} }

		case OP_CHECKSEQUENCEVERIFY:
			// BIP112: 5-byte scriptnum, peek, check disable flag & relative locktime type
			ea, err := stack_peek(&main_stack, 0)
			if err != .OK { return VmResult{err = err, ops_executed = ops} }
			seq_arg, serr := decode_scriptnum(elem_slice(ea), 5)
			if serr != .OK { return VmResult{err = serr, ops_executed = ops} }
			if seq_arg < 0 { return VmResult{err = .NEGATIVE_LOCKTIME, ops_executed = ops} }
			DISABLE_FLAG :: u32(1 << 31)
			TYPE_FLAG    :: u32(1 << 22)
			MASK         :: u32(0x0000ffff)
			u_arg := u32(seq_arg)
			if (u_arg & DISABLE_FLAG) == 0 {
				if (tx.tx_sequence & DISABLE_FLAG) != 0 {
					return VmResult{err = .UNSATISFIED_LOCKTIME, ops_executed = ops}
				}
				if (u_arg & TYPE_FLAG) != (tx.tx_sequence & TYPE_FLAG) {
					return VmResult{err = .UNSATISFIED_LOCKTIME, ops_executed = ops}
				}
				if (u_arg & MASK) > (tx.tx_sequence & MASK) {
					return VmResult{err = .UNSATISFIED_LOCKTIME, ops_executed = ops}
				}
			}

		case OP_CHECKSIG, OP_CHECKSIGVERIFY:
			pk, sig: StackElem
			if err := stack_pop(&main_stack, &pk); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err := stack_pop(&main_stack, &sig); err != .OK { return VmResult{err = err, ops_executed = ops} }
			ok := false
			if sig.len > 0 {
				ok = tapscript_verify_sig(elem_slice(&sig), elem_slice(&pk), tx.tx_sighash)
				if !ok {
					return VmResult{err = .SIG_FAILED, ops_executed = ops}
				}
			}
			if op == OP_CHECKSIGVERIFY {
				if !ok { return VmResult{err = .VERIFY_FAILED, ops_executed = ops} }
			} else {
				if err := stack_push_bool(&main_stack, ok); err != .OK { return VmResult{err = err, ops_executed = ops} }
			}

		case OP_CHECKSIGADD:
			// BIP342: pops [sig, n, pk] -> pushes n + (valid ? 1 : 0)
			pk, en, sig: StackElem
			if err := stack_pop(&main_stack, &pk); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err := stack_pop(&main_stack, &en); err != .OK { return VmResult{err = err, ops_executed = ops} }
			if err := stack_pop(&main_stack, &sig); err != .OK { return VmResult{err = err, ops_executed = ops} }
			n_val, nerr := decode_scriptnum(elem_slice(&en))
			if nerr != .OK { return VmResult{err = nerr, ops_executed = ops} }
			inc: i64 = 0
			if sig.len > 0 {
				if !tapscript_verify_sig(elem_slice(&sig), elem_slice(&pk), tx.tx_sighash) {
					return VmResult{err = .SIG_FAILED, ops_executed = ops}
				}
				inc = 1
			}
			if err := stack_push_num(&main_stack, n_val + inc); err != .OK { return VmResult{err = err, ops_executed = ops} }

		case:
			return VmResult{err = .BAD_OPCODE, ops_executed = ops}
		}
	}

	if if_depth != 0 {
		return VmResult{err = .UNBALANCED_CONDITIONAL, ops_executed = ops}
	}
	// Clean-stack rule (BIP342 Tapscript): stack must have exactly 1 true item
	if main_stack.top != 1 {
		return VmResult{err = .CLEANSTACK, ops_executed = ops, final_depth = u32(main_stack.top)}
	}
	top_elem := &main_stack.items[0]
	if !cast_to_bool(elem_slice(top_elem)) {
		return VmResult{err = .EVAL_FALSE, ops_executed = ops, final_depth = 1}
	}
	h := simd_hash_elem(elem_slice(top_elem))
	return VmResult{err = .OK, ops_executed = ops, final_depth = 1, top_hash = h}
}
