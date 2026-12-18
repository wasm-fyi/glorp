package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 0x100000001b3
	}
	return acc
}

// Builds a diamond + loop SSA CFG with redundant copies and trivial self-referential phis.
build_sample_ssa_loop :: proc "contextless" (f: ^SSA_Func, seed: u64) {
	ssa_init(f)

	b_entry := ssa_new_block(f) // 0
	b_loop  := ssa_new_block(f) // 1
	b_then  := ssa_new_block(f) // 2
	b_else  := ssa_new_block(f) // 3
	b_join  := ssa_new_block(f) // 4
	b_exit  := ssa_new_block(f) // 5

	// Entry constants + copy chain
	c_init  := ssa_add_insn(f, b_entry, .Const, 0, i32(seed & 0xFFFF) + 7)
	c_copy1 := ssa_add_insn(f, b_entry, .Copy, c_init, 0)
	c_copy2 := ssa_add_insn(f, b_entry, .Copy, c_copy1, 0)
	c_zero  := ssa_add_insn(f, b_entry, .Const, 0, 0)
	c_one   := ssa_add_insn(f, b_entry, .Const, 0, 1)
	c_steps := ssa_add_insn(f, b_entry, .Const, 0, 12)
	c_mask  := ssa_add_insn(f, b_entry, .Const, 0, 0x9E37)

	f.blocks[b_entry].succ0 = b_loop

	// Loop header predecessors: entry (0), join (4)
	f.blocks[b_loop].num_preds = 2
	f.blocks[b_loop].preds[0] = b_entry
	f.blocks[b_loop].preds[1] = b_join

	// Trivial phi: phi(c_copy2, self) -> collapses to c_init!
	// Plus non-trivial induction phis
	phi_const := ssa_add_phi(f, b_loop, []i32{c_copy2, -1})
	f.phis[0].args[1] = phi_const

	phi_idx := ssa_add_phi(f, b_loop, []i32{c_steps, -1})
	phi_acc := ssa_add_phi(f, b_loop, []i32{c_zero, -1})

	// Check loop condition: idx & 1 chooses then vs else inside body, exit when idx == 0
	// Wait: use b_loop to branch on idx != 0 -> then/else? Let's branch b_loop on idx -> b_then / b_else?
	// Better: b_loop checks idx (Wait: loop terminates when idx == 0 -> b_exit; else b_then/b_else).
	// Wait: our conditional branch tests (val & 1) != 0, so let's make b_loop branch on parity of idx?
	// Even cleaner: b_loop -> b_then (if idx&1) or b_else, then b_join decrements & branches back or exits!
	f.blocks[b_loop].cond_val = phi_idx
	f.blocks[b_loop].succ0 = b_then
	f.blocks[b_loop].succ1 = b_else

	f.blocks[b_then].num_preds = 1
	f.blocks[b_then].preds[0] = b_loop
	t0 := ssa_add_insn(f, b_then, .Add, phi_acc, phi_const)
	t1 := ssa_add_insn(f, b_then, .Copy, t0, 0)
	f.blocks[b_then].succ0 = b_join

	f.blocks[b_else].num_preds = 1
	f.blocks[b_else].preds[0] = b_loop
	e0 := ssa_add_insn(f, b_else, .Xor, phi_acc, c_mask)
	e1 := ssa_add_insn(f, b_else, .Mul, e0, c_copy2)
	f.blocks[b_else].succ0 = b_join

	f.blocks[b_join].num_preds = 2
	f.blocks[b_join].preds[0] = b_then
	f.blocks[b_join].preds[1] = b_else
	phi_body := ssa_add_phi(f, b_join, []i32{t1, e1})
	phi_body_copy := ssa_add_insn(f, b_join, .Copy, phi_body, 0)
	next_idx := ssa_add_insn(f, b_join, .Sub, phi_idx, c_one)

	// Patch loop back-edge phis
	// phi_idx is phi #1, phi_acc is phi #2
	f.phis[1].args[1] = next_idx
	f.phis[2].args[1] = phi_body_copy

	f.blocks[b_join].cond_val = next_idx
	f.blocks[b_join].succ0 = b_loop
	f.blocks[b_join].succ1 = b_exit

	f.blocks[b_exit].num_preds = 1
	f.blocks[b_exit].preds[0] = b_join
	ret_copy := ssa_add_insn(f, b_exit, .Copy, phi_body_copy, 0)
	f.blocks[b_exit].ret_val = ret_copy
}

test_parallel_copy_suite :: proc "contextless" (checksum: ^u64) -> bool {
	init_regs: [MAX_REGS + 1]u64
	for i in 0..<MAX_REGS {
		init_regs[i] = 0x100000 + u64(i) * 0x9e3779b9
	}
	init_regs[MAX_REGS] = 0

	moves: [MAX_MOVES]Seq_Move

	// 1. Pure swap 2-cycle + 3-cycle + self-copy
	case1 := [?]Par_Copy{
		{0, 1}, {1, 0},
		{2, 3}, {3, 4}, {4, 2},
		{5, 5},
		{6, 0}, // fan-out reading from cycle element 0!
	}
	mc1, ok1 := sequentialize_parallel_copies(case1[:], MAX_REGS, moves[:])
	if !ok1 || !verify_parallel_copy_seq(case1[:], moves[:mc1], init_regs[:]) do return false
	checksum^ = fnv1a64_u64(checksum^, u64(mc1))

	// 2. Overlapping tree + 5-cycle + lost-copy chain
	case2 := [?]Par_Copy{
		{10, 11}, {11, 12}, {12, 13}, {13, 14}, {14, 10}, // 5-cycle
		{15, 10}, {16, 15}, {17, 16},                     // chain from 10
		{18, 12}, {19, 12},                               // fan-out from 12
	}
	mc2, ok2 := sequentialize_parallel_copies(case2[:], MAX_REGS, moves[:])
	if !ok2 || !verify_parallel_copy_seq(case2[:], moves[:mc2], init_regs[:]) do return false
	checksum^ = fnv1a64_u64(checksum^, u64(mc2))

	// 3. Deterministic pseudo-random permutation + tree parallel copies (32 rounds)
	rng: u64 = 0x517cc1b727220a95
	copies: [MAX_COPIES]Par_Copy
	for round: u64 = 0; round < 32; round += 1 {
		n := 12 + int(round % 24)
		for i in 0..<n {
			rng = rng * 6364136223846793005 + 1442695040888963407
			src := u8((rng >> 32) % u64(n))
			copies[i] = Par_Copy{dst = u8(i), src = src}
		}
		mc, ok := sequentialize_parallel_copies(copies[:n], MAX_REGS, moves[:])
		if !ok || !verify_parallel_copy_seq(copies[:n], moves[:mc], init_regs[:]) do return false
		for m_i: i32 = 0; m_i < mc; m_i += 1 {
			packed := (u64(moves[m_i].dst) << 8) | u64(moves[m_i].src)
			checksum^ = fnv1a64_u64(checksum^, packed)
		}
	}

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 0xcbf29ce484222325
	f: SSA_Func

	for round: u64 = 0; round < 24; round += 1 {
		build_sample_ssa_loop(&f, round * 31337 + 1)
		before_val, ok_before := ssa_eval(&f, 1024)
		if !ok_before do return 0

		stats := ssa_copy_prop_and_simplify(&f)
		after_val, ok_after := ssa_eval(&f, 1024)
		if !ok_after || before_val != after_val do return 0

		checksum = fnv1a64_u64(checksum, after_val)
		checksum = fnv1a64_u64(checksum, u64(stats.copies_eliminated))
		checksum = fnv1a64_u64(checksum, u64(stats.phis_eliminated))
		checksum = fnv1a64_u64(checksum, u64(stats.rewrites))
	}

	if !test_parallel_copy_suite(&checksum) do return 0
	return checksum
}
