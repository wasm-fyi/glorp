package main

exec_insn :: proc "contextless" (regs: ^[MAX_REGS]i32, insn: Insn) {
	switch insn.op {
	case .CONST:
		regs[insn.dst] = insn.imm
	case .MOV:
		regs[insn.dst] = regs[insn.lhs]
	case .ADD:
		regs[insn.dst] = regs[insn.lhs] + regs[insn.rhs]
	case .SUB:
		regs[insn.dst] = regs[insn.lhs] - regs[insn.rhs]
	case .MUL:
		regs[insn.dst] = regs[insn.lhs] * regs[insn.rhs]
	case .XOR:
		regs[insn.dst] = regs[insn.lhs] ~ regs[insn.rhs]
	case .AND:
		regs[insn.dst] = regs[insn.lhs] & regs[insn.rhs]
	case .SLT:
		regs[insn.dst] = regs[insn.lhs] < regs[insn.rhs] ? 1 : 0
	case .EQ:
		regs[insn.dst] = regs[insn.lhs] == regs[insn.rhs] ? 1 : 0
	}
}

exec_cfg :: proc "contextless" (c: ^CFG, arg0: i32) -> (i32, u64, bool) {
	regs: [MAX_REGS]i32
	for i in 0..<MAX_REGS do regs[i] = 0
	regs[0] = arg0

	bb := c.entry
	steps: i32 = 0
	trace: u64 = 0xcbf29ce484222325

	for steps < 4096 {
		steps += 1
		b := &c.blocks[bb]
		for k in 0..<b.num_insns {
			exec_insn(&regs, b.insns[k])
		}
		if bb < MAX_BLOCKS {
			// Record only user-visible instruction side effects in trace
			trace ~= u64(u32(regs[0]))
			trace *= 0x100000001b3
		}
		switch b.term.kind {
		case .RET:
			return regs[b.term.ret_reg], trace, true
		case .BR:
			bb = b.term.t_target
		case .BR_COND:
			if regs[b.term.cond_reg] != 0 {
				bb = b.term.t_target
			} else {
				bb = b.term.f_target
			}
		}
	}
	return 0, trace, false
}

CtrlFrame :: struct {
	kind: AstKind,
	node: i32,
	cur:  i32,
}

exec_ast :: proc "contextless" (c: ^CFG, ast: ^AstProgram, arg0: i32) -> (i32, bool) {
	regs: [MAX_REGS]i32
	for i in 0..<MAX_REGS do regs[i] = 0
	regs[0] = arg0

	stk: [MAX_SCOPES + 4]CtrlFrame
	sp: i32 = 1
	stk[0] = CtrlFrame{
		kind = .SEQ,
		node = ast.root,
		cur  = ast.nodes[ast.root].first_child,
	}

	steps: i32 = 0
	for sp > 0 && steps < 16384 {
		steps += 1
		cur := stk[sp - 1].cur
		if cur < 0 {
			if sp == 1 do break
			finished := stk[sp - 1].node
			sp -= 1
			stk[sp - 1].cur = ast.nodes[finished].next_sib
			continue
		}

		nd := ast.nodes[cur]
		switch nd.kind {
		case .SEQ, .BLOCK, .LOOP:
			if sp >= MAX_SCOPES + 3 do return 0, false
			stk[sp] = CtrlFrame{
				kind = nd.kind,
				node = cur,
				cur  = nd.first_child,
			}
			sp += 1
		case .LEAF:
			b := &c.blocks[nd.bb]
			for k in 0..<b.num_insns {
				exec_insn(&regs, b.insns[k])
			}
			stk[sp - 1].cur = nd.next_sib
		case .RET:
			return regs[nd.ret_reg], true
		case .BR:
			target_idx := (sp - 1) - nd.depth
			if target_idx <= 0 do return 0, false
			if stk[target_idx].kind == .LOOP {
				sp = target_idx + 1
				stk[target_idx].cur = ast.nodes[stk[target_idx].node].first_child
			} else {
				blk_node := stk[target_idx].node
				sp = target_idx
				stk[sp - 1].cur = ast.nodes[blk_node].next_sib
			}
		case .BR_IF:
			if regs[nd.cond_reg] != 0 {
				target_idx := (sp - 1) - nd.depth
				if target_idx <= 0 do return 0, false
				if stk[target_idx].kind == .LOOP {
					sp = target_idx + 1
					stk[target_idx].cur = ast.nodes[stk[target_idx].node].first_child
				} else {
					blk_node := stk[target_idx].node
					sp = target_idx
					stk[sp - 1].cur = ast.nodes[blk_node].next_sib
				}
			} else {
				stk[sp - 1].cur = nd.next_sib
			}
		}
	}
	return regs[0], true
}
