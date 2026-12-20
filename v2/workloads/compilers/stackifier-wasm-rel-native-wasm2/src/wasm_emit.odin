package main

MAX_WASM_BYTES :: 16384

WasmBuf :: struct {
	data: [MAX_WASM_BYTES]u8,
	len:  i32,
}

wb_init :: proc "contextless" (w: ^WasmBuf) {
	w.len = 0
}

wb_byte :: proc "contextless" (w: ^WasmBuf, b: u8) {
	if w.len < MAX_WASM_BYTES {
		w.data[w.len] = b
		w.len += 1
	}
}

wb_uleb :: proc "contextless" (w: ^WasmBuf, val: u32) {
	v := val
	for {
		b := u8(v & 0x7f)
		v >>= 7
		if v != 0 do b |= 0x80
		wb_byte(w, b)
		if v == 0 do break
	}
}

wb_sleb :: proc "contextless" (w: ^WasmBuf, val: i32) {
	v := val
	more := true
	for more {
		b := u8(v & 0x7f)
		v >>= 7
		if (v == 0 && (b & 0x40) == 0) || (v == -1 && (b & 0x40) != 0) {
			more = false
		} else {
			b |= 0x80
		}
		wb_byte(w, b)
	}
}

emit_insn_wasm :: proc "contextless" (w: ^WasmBuf, insn: Insn) {
	switch insn.op {
	case .CONST:
		wb_byte(w, 0x41) // i32.const
		wb_sleb(w, insn.imm)
		wb_byte(w, 0x21) // local.set
		wb_uleb(w, u32(insn.dst))
	case .MOV:
		wb_byte(w, 0x20) // local.get
		wb_uleb(w, u32(insn.lhs))
		wb_byte(w, 0x21) // local.set
		wb_uleb(w, u32(insn.dst))
	case .ADD, .SUB, .MUL, .XOR, .AND, .SLT, .EQ:
		wb_byte(w, 0x20)
		wb_uleb(w, u32(insn.lhs))
		wb_byte(w, 0x20)
		wb_uleb(w, u32(insn.rhs))
		switch insn.op {
		case .ADD: wb_byte(w, 0x6a) // i32.add
		case .SUB: wb_byte(w, 0x6b) // i32.sub
		case .MUL: wb_byte(w, 0x6c) // i32.mul
		case .XOR: wb_byte(w, 0x73) // i32.xor
		case .AND: wb_byte(w, 0x71) // i32.and
		case .SLT: wb_byte(w, 0x48) // i32.lt_s
		case .EQ:  wb_byte(w, 0x46) // i32.eq
		case .CONST, .MOV:
		}
		wb_byte(w, 0x21) // local.set
		wb_uleb(w, u32(insn.dst))
	}
}

// Iterative AST-to-Wasm emitter using explicit stack (avoids deep recursion)
emit_ast_body :: proc "contextless" (w: ^WasmBuf, c: ^CFG, ast: ^AstProgram) -> (i32, i32) {
	// Returns (block_count, loop_count)
	stk_node:  [MAX_AST_NODES]i32
	stk_phase: [MAX_AST_NODES]u8
	sp: i32 = 0

	stk_node[0] = ast.root
	stk_phase[0] = 0
	sp = 1

	blocks: i32 = 0
	loops: i32 = 0

	for sp > 0 {
		top := sp - 1
		nid := stk_node[top]
		ph := stk_phase[top]
		nd := ast.nodes[nid]

		if ph == 0 {
			switch nd.kind {
			case .SEQ:
				stk_phase[top] = 1
				if nd.first_child >= 0 {
					stk_node[sp] = nd.first_child
					stk_phase[sp] = 0
					sp += 1
				}
			case .BLOCK:
				blocks += 1
				wb_byte(w, 0x02) // block
				wb_byte(w, 0x40) // void
				stk_phase[top] = 1
				if nd.first_child >= 0 {
					stk_node[sp] = nd.first_child
					stk_phase[sp] = 0
					sp += 1
				}
			case .LOOP:
				loops += 1
				wb_byte(w, 0x03) // loop
				wb_byte(w, 0x40) // void
				stk_phase[top] = 1
				if nd.first_child >= 0 {
					stk_node[sp] = nd.first_child
					stk_phase[sp] = 0
					sp += 1
				}
			case .LEAF:
				bb := &c.blocks[nd.bb]
				for k in 0..<bb.num_insns {
					emit_insn_wasm(w, bb.insns[k])
				}
				stk_phase[top] = 2
			case .BR:
				wb_byte(w, 0x0c) // br
				wb_uleb(w, u32(nd.depth))
				stk_phase[top] = 2
			case .BR_IF:
				wb_byte(w, 0x20) // local.get cond
				wb_uleb(w, u32(nd.cond_reg))
				wb_byte(w, 0x0d) // br_if
				wb_uleb(w, u32(nd.depth))
				stk_phase[top] = 2
			case .RET:
				wb_byte(w, 0x20) // local.get ret_reg
				wb_uleb(w, u32(nd.ret_reg))
				wb_byte(w, 0x0f) // return
				stk_phase[top] = 2
			}
		} else if ph == 1 {
			// Finished children of SEQ/BLOCK/LOOP
			if nd.kind == .BLOCK || nd.kind == .LOOP {
				wb_byte(w, 0x0b) // end
			}
			stk_phase[top] = 2
		} else {
			// Advance to next sibling of nid (skipping root)
			sp -= 1
			if sp > 0 && nd.next_sib >= 0 {
				stk_node[sp] = nd.next_sib
				stk_phase[sp] = 0
				sp += 1
			}
		}
	}

	return blocks, loops
}

emit_wasm_module :: proc "contextless" (w: ^WasmBuf, body_buf: ^WasmBuf, c: ^CFG, ast: ^AstProgram) -> (i32, i32, u64) {
	wb_init(w)
	wb_init(body_buf)

	// Emit body into body_buf first
	wb_uleb(body_buf, 1) // 1 local decl group
	wb_uleb(body_buf, u32(MAX_REGS - 1)) // locals 1..MAX_REGS-1 (local 0 is param)
	wb_byte(body_buf, 0x7f) // i32

	blocks, loops := emit_ast_body(body_buf, c, ast)
	// Fallback return local 0
	wb_byte(body_buf, 0x20)
	wb_uleb(body_buf, 0)
	wb_byte(body_buf, 0x0b) // function end

	// Header: \0asm v1
	wb_byte(w, 0x00); wb_byte(w, 0x61); wb_byte(w, 0x73); wb_byte(w, 0x6d)
	wb_byte(w, 0x01); wb_byte(w, 0x00); wb_byte(w, 0x00); wb_byte(w, 0x00)

	// Section 1: Type ( (i32) -> (i32) )
	wb_byte(w, 0x01)
	wb_uleb(w, 6)
	wb_byte(w, 0x01) // 1 type
	wb_byte(w, 0x60) // func
	wb_byte(w, 0x01); wb_byte(w, 0x7f) // 1 param i32
	wb_byte(w, 0x01); wb_byte(w, 0x7f) // 1 result i32

	// Section 3: Function (type 0)
	wb_byte(w, 0x03)
	wb_uleb(w, 2)
	wb_byte(w, 0x01)
	wb_byte(w, 0x00)

	// Section 7: Export ("f" -> func 0)
	wb_byte(w, 0x07)
	wb_uleb(w, 5)
	wb_byte(w, 0x01)
	wb_byte(w, 0x01); wb_byte(w, 'f')
	wb_byte(w, 0x00); wb_byte(w, 0x00)

	// Section 10: Code
	code_payload_len := u32(1) + uleb_size(u32(body_buf.len)) + u32(body_buf.len)
	wb_byte(w, 0x0a)
	wb_uleb(w, code_payload_len)
	wb_byte(w, 0x01) // 1 func body
	wb_uleb(w, u32(body_buf.len))
	for i in 0..<body_buf.len {
		wb_byte(w, body_buf.data[i])
	}

	// Hash emitted Wasm module bytes
	h: u64 = 0xcbf29ce484222325
	for i in 0..<w.len {
		h ~= u64(w.data[i])
		h *= 0x100000001b3
	}
	return blocks, loops, h
}

uleb_size :: proc "contextless" (val: u32) -> u32 {
	v := val
	n: u32 = 1
	for v >= 0x80 {
		v >>= 7
		n += 1
	}
	return n
}
