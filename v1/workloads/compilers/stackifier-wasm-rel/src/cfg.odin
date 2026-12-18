package main

MAX_BLOCKS :: 256
MAX_INSNS  :: 16
MAX_REGS   :: 18
DISP_REG   :: 15

OpCode :: enum u8 {
	CONST,
	MOV,
	ADD,
	SUB,
	MUL,
	XOR,
	AND,
	SLT,
	EQ,
}

Insn :: struct {
	op:  OpCode,
	dst: u8,
	lhs: u8,
	rhs: u8,
	imm: i32,
}

TermKind :: enum u8 {
	RET,
	BR,
	BR_COND,
}

Terminator :: struct {
	kind:     TermKind,
	cond_reg: u8,
	ret_reg:  u8,
	t_target: i32,
	f_target: i32,
}

BasicBlock :: struct {
	insns:     [MAX_INSNS]Insn,
	num_insns: i32,
	term:      Terminator,
	alive:     bool,
}

CFG :: struct {
	blocks:     [MAX_BLOCKS]BasicBlock,
	num_blocks: i32,
	entry:      i32,
}

cfg_init :: proc "contextless" (c: ^CFG) {
	c.num_blocks = 0
	c.entry = 0
	for i in 0..<MAX_BLOCKS {
		c.blocks[i].num_insns = 0
		c.blocks[i].alive = false
	}
}

cfg_new_block :: proc "contextless" (c: ^CFG) -> i32 {
	if c.num_blocks >= MAX_BLOCKS do return -1
	id := c.num_blocks
	c.num_blocks += 1
	c.blocks[id].num_insns = 0
	c.blocks[id].alive = true
	c.blocks[id].term = Terminator{kind = .RET, ret_reg = 0, t_target = -1, f_target = -1}
	return id
}

cfg_add_insn :: proc "contextless" (c: ^CFG, bb: i32, insn: Insn) {
	if bb < 0 || bb >= c.num_blocks do return
	n := c.blocks[bb].num_insns
	if n >= MAX_INSNS do return
	c.blocks[bb].insns[n] = insn
	c.blocks[bb].num_insns = n + 1
}

cfg_set_ret :: proc "contextless" (c: ^CFG, bb: i32, reg: u8) {
	c.blocks[bb].term = Terminator{kind = .RET, ret_reg = reg, t_target = -1, f_target = -1}
}

cfg_set_br :: proc "contextless" (c: ^CFG, bb: i32, target: i32) {
	c.blocks[bb].term = Terminator{kind = .BR, t_target = target, f_target = -1}
}

cfg_set_br_cond :: proc "contextless" (c: ^CFG, bb: i32, cond: u8, t_target: i32, f_target: i32) {
	c.blocks[bb].term = Terminator{kind = .BR_COND, cond_reg = cond, t_target = t_target, f_target = f_target}
}

// Build classic irreducible two-entry loop (Morgan's canonical irreducible CFG)
build_irreducible_morgan :: proc "contextless" (c: ^CFG) {
	cfg_init(c)
	b0 := cfg_new_block(c) // entry
	b1 := cfg_new_block(c) // loop entry A
	b2 := cfg_new_block(c) // loop entry B
	b3 := cfg_new_block(c) // exit

	// b0: r1 = r0 & 1; if r1 goto b1 else b2
	cfg_add_insn(c, b0, Insn{op = .CONST, dst = 2, imm = 1})
	cfg_add_insn(c, b0, Insn{op = .CONST, dst = 3, imm = 10}) // trip budget
	cfg_add_insn(c, b0, Insn{op = .AND, dst = 1, lhs = 0, rhs = 2})
	cfg_set_br_cond(c, b0, 1, b1, b2)

	// b1: r0 = r0 * 3 + 1; r3 -= 1; if r3 > 0 goto b2 else b3
	cfg_add_insn(c, b1, Insn{op = .CONST, dst = 4, imm = 3})
	cfg_add_insn(c, b1, Insn{op = .MUL, dst = 0, lhs = 0, rhs = 4})
	cfg_add_insn(c, b1, Insn{op = .ADD, dst = 0, lhs = 0, rhs = 2})
	cfg_add_insn(c, b1, Insn{op = .SUB, dst = 3, lhs = 3, rhs = 2})
	cfg_add_insn(c, b1, Insn{op = .CONST, dst = 5, imm = 0})
	cfg_add_insn(c, b1, Insn{op = .SLT, dst = 6, lhs = 5, rhs = 3})
	cfg_set_br_cond(c, b1, 6, b2, b3)

	// b2: r0 = r0 ^ 0x5a; r3 -= 1; if r3 > 0 goto b1 else b3
	cfg_add_insn(c, b2, Insn{op = .CONST, dst = 4, imm = 0x5a})
	cfg_add_insn(c, b2, Insn{op = .XOR, dst = 0, lhs = 0, rhs = 4})
	cfg_add_insn(c, b2, Insn{op = .SUB, dst = 3, lhs = 3, rhs = 2})
	cfg_add_insn(c, b2, Insn{op = .CONST, dst = 5, imm = 0})
	cfg_add_insn(c, b2, Insn{op = .SLT, dst = 6, lhs = 5, rhs = 3})
	cfg_set_br_cond(c, b2, 6, b1, b3)

	// b3: return r0
	cfg_add_insn(c, b3, Insn{op = .ADD, dst = 0, lhs = 0, rhs = 3})
	cfg_set_ret(c, b3, 0)
}

// Build nested irreducible + reducible multi-exit loop CFG
build_nested_irreducible :: proc "contextless" (c: ^CFG) {
	cfg_init(c)
	// 0: entry -> 1
	// 1: outer loop header; branches into 2 or 3 (forming inner irreducible 2 <-> 3)
	// 2 -> 3 or 4
	// 3 -> 2 or 5
	// 4 -> 1 (outer backedge) or 6 (early exit)
	// 5 -> 1 (outer backedge) or 6 (early exit)
	// 6: return
	for _ in 0..<7 {
		_ = cfg_new_block(c)
	}
	cfg_add_insn(c, 0, Insn{op = .CONST, dst = 1, imm = 1})
	cfg_add_insn(c, 0, Insn{op = .CONST, dst = 2, imm = 12}) // outer counter
	cfg_add_insn(c, 0, Insn{op = .CONST, dst = 7, imm = 0})  // accumulator
	cfg_set_br(c, 0, 1)

	// 1: outer header
	cfg_add_insn(c, 1, Insn{op = .AND, dst = 3, lhs = 0, rhs = 1})
	cfg_add_insn(c, 1, Insn{op = .CONST, dst = 4, imm = 5}) // inner counter
	cfg_set_br_cond(c, 1, 3, 2, 3)

	// 2: inner A
	cfg_add_insn(c, 2, Insn{op = .ADD, dst = 7, lhs = 7, rhs = 0})
	cfg_add_insn(c, 2, Insn{op = .ADD, dst = 0, lhs = 0, rhs = 1})
	cfg_add_insn(c, 2, Insn{op = .SUB, dst = 4, lhs = 4, rhs = 1})
	cfg_add_insn(c, 2, Insn{op = .CONST, dst = 5, imm = 0})
	cfg_add_insn(c, 2, Insn{op = .SLT, dst = 6, lhs = 5, rhs = 4})
	cfg_set_br_cond(c, 2, 6, 3, 4)

	// 3: inner B
	cfg_add_insn(c, 3, Insn{op = .CONST, dst = 8, imm = 17})
	cfg_add_insn(c, 3, Insn{op = .XOR, dst = 7, lhs = 7, rhs = 8})
	cfg_add_insn(c, 3, Insn{op = .SUB, dst = 4, lhs = 4, rhs = 1})
	cfg_add_insn(c, 3, Insn{op = .CONST, dst = 5, imm = 0})
	cfg_add_insn(c, 3, Insn{op = .SLT, dst = 6, lhs = 5, rhs = 4})
	cfg_set_br_cond(c, 3, 6, 2, 5)

	// 4: outer latch A
	cfg_add_insn(c, 4, Insn{op = .SUB, dst = 2, lhs = 2, rhs = 1})
	cfg_add_insn(c, 4, Insn{op = .CONST, dst = 5, imm = 0})
	cfg_add_insn(c, 4, Insn{op = .SLT, dst = 6, lhs = 5, rhs = 2})
	cfg_set_br_cond(c, 4, 6, 1, 6)

	// 5: outer latch B
	cfg_add_insn(c, 5, Insn{op = .ADD, dst = 7, lhs = 7, rhs = 2})
	cfg_add_insn(c, 5, Insn{op = .SUB, dst = 2, lhs = 2, rhs = 1})
	cfg_add_insn(c, 5, Insn{op = .CONST, dst = 5, imm = 0})
	cfg_add_insn(c, 5, Insn{op = .SLT, dst = 6, lhs = 5, rhs = 2})
	cfg_set_br_cond(c, 5, 6, 1, 6)

	// 6: exit
	cfg_set_ret(c, 6, 7)
}

rng_next :: proc "contextless" (s: ^u64) -> u64 {
	x := s^
	x ~= x << 13
	x ~= x >> 7
	x ~= x << 17
	s^ = x
	return x
}

// Generate rich deterministic CFGs (mixing diamonds, natural loops, multi-level breaks, and irreducible cross-jumps)
// Uses explicit per-loop decrement counters so every generated CFG is guaranteed to terminate quickly!
build_procedural_cfg :: proc "contextless" (c: ^CFG, seed: u64, n_blocks: i32, make_irreducible: bool) {
	cfg_init(c)
	rng := seed | 1
	n := n_blocks
	if n < 12 do n = 12
	if n > 48 do n = 48

	for _ in 0..<n {
		_ = cfg_new_block(c)
	}

	// Entry block 0 initializes registers r1..r7 and loop trip counter r14
	cfg_add_insn(c, 0, Insn{op = .CONST, dst = 1, imm = 1})
	cfg_add_insn(c, 0, Insn{op = .CONST, dst = 2, imm = 3})
	cfg_add_insn(c, 0, Insn{op = .CONST, dst = 3, imm = 7})
	cfg_add_insn(c, 0, Insn{op = .CONST, dst = 4, imm = 0})
	cfg_add_insn(c, 0, Insn{op = .CONST, dst = 14, imm = 18}) // global fuel counter to ensure bounded cycles
	cfg_add_insn(c, 0, Insn{op = .MOV, dst = 5, lhs = 0})

	// Exit block is n-1
	exit_bb := n - 1
	cfg_add_insn(c, exit_bb, Insn{op = .ADD, dst = 0, lhs = 5, rhs = 4})
	cfg_set_ret(c, exit_bb, 0)

	for i in 0..<(n - 1) {
		if i > 0 {
			// Populate 2-4 deterministic arithmetic instructions per block
			num_ops := 2 + i32(rng_next(&rng) % 3)
			for _ in 0..<num_ops {
				op_sel := rng_next(&rng) % 5
				dst := u8(4 + (rng_next(&rng) % 4)) // r4..r7
				lhs := u8(1 + (rng_next(&rng) % 6))
				rhs := u8(1 + (rng_next(&rng) % 6))
				switch op_sel {
				case 0:
					cfg_add_insn(c, i, Insn{op = .ADD, dst = dst, lhs = lhs, rhs = rhs})
				case 1:
					cfg_add_insn(c, i, Insn{op = .SUB, dst = dst, lhs = lhs, rhs = rhs})
				case 2:
					cfg_add_insn(c, i, Insn{op = .XOR, dst = dst, lhs = lhs, rhs = rhs})
				case 3:
					cfg_add_insn(c, i, Insn{op = .MUL, dst = dst, lhs = lhs, rhs = 2})
				case 4:
					cfg_add_insn(c, i, Insn{op = .AND, dst = dst, lhs = lhs, rhs = 3})
				}
			}
			// Always decrement fuel r14 by 1
			cfg_add_insn(c, i, Insn{op = .SUB, dst = 14, lhs = 14, rhs = 1})
		}

		// Compute condition into r13: (r14 > 0) AND/XOR branch bit
		cfg_add_insn(c, i, Insn{op = .CONST, dst = 11, imm = 0})
		cfg_add_insn(c, i, Insn{op = .SLT, dst = 12, lhs = 11, rhs = 14}) // r12 = (0 < r14)

		// Decide edges
		if i == n - 2 {
			cfg_set_br(c, i, exit_bb)
		} else {
			fwd1 := i + 1 + i32(rng_next(&rng) % u64(min(4, (n - 1) - i)))
			if fwd1 >= n do fwd1 = exit_bb

			r := rng_next(&rng) % 10
			if r < 3 && i >= 2 {
				// Back-edge (either reducible or irreducible depending on target)
				back := 1 + i32(rng_next(&rng) % u64(i))
				if !make_irreducible && back < i - 3 {
					back = i - 2
				}
				// Guard back-edge with fuel r12 so loops always terminate!
				cfg_add_insn(c, i, Insn{op = .AND, dst = 10, lhs = 5, rhs = 1})
				cfg_add_insn(c, i, Insn{op = .AND, dst = 13, lhs = 12, rhs = 10})
				cfg_set_br_cond(c, i, 13, back, fwd1)
			} else if r < 8 {
				fwd2 := i + 1 + i32(rng_next(&rng) % u64(min(5, (n - 1) - i)))
				if fwd2 >= n do fwd2 = exit_bb
				if fwd2 == fwd1 && fwd1 + 1 < n {
					fwd2 = fwd1 + 1
				}
				cfg_add_insn(c, i, Insn{op = .AND, dst = 10, lhs = 5, rhs = 1})
				cfg_set_br_cond(c, i, 10, fwd1, fwd2)
			} else {
				cfg_set_br(c, i, fwd1)
			}
		}
	}

	// Inject explicit irreducible cross-entry if requested
	if make_irreducible && n >= 10 {
		h1 := i32(3)
		h2 := i32(5)
		// Ensure entry path can jump directly to both h1 and h2
		cfg_add_insn(c, 1, Insn{op = .AND, dst = 10, lhs = 5, rhs = 1})
		cfg_set_br_cond(c, 1, 10, h1, h2)
		// And make h2+1 jump back to h1 (guarded by fuel r12)
		cfg_add_insn(c, h2 + 1, Insn{op = .CONST, dst = 11, imm = 0})
		cfg_add_insn(c, h2 + 1, Insn{op = .SLT, dst = 12, lhs = 11, rhs = 14})
		cfg_set_br_cond(c, h2 + 1, 12, h1, h2 + 2)
		// And h1+1 jump back to h2 (guarded by fuel r12)
		cfg_add_insn(c, h1 + 1, Insn{op = .CONST, dst = 11, imm = 0})
		cfg_add_insn(c, h1 + 1, Insn{op = .SLT, dst = 12, lhs = 11, rhs = 14})
		cfg_set_br_cond(c, h1 + 1, 12, h2, h1 + 2)
	}
}
