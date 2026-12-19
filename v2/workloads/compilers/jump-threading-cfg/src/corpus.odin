package main

// Case 0: Diamond-to-diamond correlated predicates: if (x < 0) ... ; if (x < 0) ...
build_correlated_diamonds :: proc "contextless" (c: ^CFG, seed: i32) {
	cfg_init(c)
	b0 := cfg_new_block(c) // 0
	b1 := cfg_new_block(c) // 1
	b2 := cfg_new_block(c) // 2
	b3 := cfg_new_block(c) // 3 (join -> tests correlated condition!)
	b4 := cfg_new_block(c) // 4
	b5 := cfg_new_block(c) // 5
	b6 := cfg_new_block(c) // 6

	a0 := cfg_new_val(c)
	a1 := cfg_new_val(c)
	c0 := cfg_new_val(c)
	ck := cfg_new_val(c)
	cond0 := cfg_new_val(c)
	v1 := cfg_new_val(c)
	v2 := cfg_new_val(c)
	vp := cfg_new_val(c)
	cond1 := cfg_new_val(c)
	v4 := cfg_new_val(c)
	v5 := cfg_new_val(c)
	vp2 := cfg_new_val(c)
	vout := cfg_new_val(c)

	cfg_emit(c, b0, .Arg, a0, -1, -1, 0, 0)
	cfg_emit(c, b0, .Arg, a1, -1, -1, 1, 0)
	cfg_emit(c, b0, .Const, c0, -1, -1, 0, 0)
	cfg_emit(c, b0, .Const, ck, -1, -1, (seed & 15) + 5, 0)
	cfg_emit(c, b0, .CmpLt, cond0, a0, c0, 0, 0)
	cfg_emit(c, b0, .BrCond, -1, cond0, -1, b1, b2)

	cfg_emit(c, b1, .Sub, v1, c0, a0, 0, 0)
	cfg_emit(c, b1, .Br, -1, -1, -1, b3, 0)

	cfg_emit(c, b2, .Add, v2, a0, ck, 0, 0)
	cfg_emit(c, b2, .Br, -1, -1, -1, b3, 0)

	// b3 has small computation + correlated test (a0 < 0 again!)
	cfg_emit_phi(c, b3, vp, b1, v1, b2, v2)
	cfg_emit(c, b3, .CmpLt, cond1, a0, c0, 0, 0)
	cfg_emit(c, b3, .BrCond, -1, cond1, -1, b4, b5)

	cfg_emit(c, b4, .Xor, v4, vp, ck, 0, 0)
	cfg_emit(c, b4, .Br, -1, -1, -1, b6, 0)

	cfg_emit(c, b5, .Mul, v5, vp, ck, 0, 0)
	cfg_emit(c, b5, .Br, -1, -1, -1, b6, 0)

	cfg_emit_phi(c, b6, vp2, b4, v4, b5, v5)
	cfg_emit(c, b6, .Add, vout, vp2, a1, 0, 0)
	cfg_emit(c, b6, .Ret, -1, vout, -1, 0, 0)
}

// Case 1: Phi-correlated error-flag threading: err = (x == 0) ? 1 : 0; join; if (err != 0)
build_phi_flag_threading :: proc "contextless" (c: ^CFG, seed: i32) {
	cfg_init(c)
	b0 := cfg_new_block(c) // 0
	b1 := cfg_new_block(c) // 1 (x == 0 -> err = 1)
	b2 := cfg_new_block(c) // 2 (x != 0 -> err = 0)
	b3 := cfg_new_block(c) // 3 (join: checks err != 0!)
	b4 := cfg_new_block(c) // 4 (error path)
	b5 := cfg_new_block(c) // 5 (ok path)
	b6 := cfg_new_block(c) // 6 (exit)

	a0 := cfg_new_val(c)
	a1 := cfg_new_val(c)
	c0 := cfg_new_val(c)
	c1 := cfg_new_val(c)
	ck := cfg_new_val(c)
	is_zero := cfg_new_val(c)
	v_ok := cfg_new_val(c)
	v_err := cfg_new_val(c)
	v_val := cfg_new_val(c)
	cond_err := cfg_new_val(c)
	r_err := cfg_new_val(c)
	r_ok := cfg_new_val(c)
	r_phi := cfg_new_val(c)

	cfg_emit(c, b0, .Arg, a0, -1, -1, 0, 0)
	cfg_emit(c, b0, .Arg, a1, -1, -1, 1, 0)
	cfg_emit(c, b0, .Const, c0, -1, -1, 0, 0)
	cfg_emit(c, b0, .Const, c1, -1, -1, 1, 0)
	cfg_emit(c, b0, .Const, ck, -1, -1, (seed & 31) + 9, 0)
	cfg_emit(c, b0, .CmpEq, is_zero, a0, c0, 0, 0)
	cfg_emit(c, b0, .BrCond, -1, is_zero, -1, b1, b2)

	cfg_emit(c, b1, .Br, -1, -1, -1, b3, 0)

	cfg_emit(c, b2, .Add, v_ok, a0, a1, 0, 0)
	cfg_emit(c, b2, .Br, -1, -1, -1, b3, 0)

	cfg_emit_phi(c, b3, v_err, b1, c1, b2, c0)
	cfg_emit_phi(c, b3, v_val, b1, ck, b2, v_ok)
	cfg_emit(c, b3, .CmpNe, cond_err, v_err, c0, 0, 0)
	cfg_emit(c, b3, .BrCond, -1, cond_err, -1, b4, b5)

	cfg_emit(c, b4, .Xor, r_err, v_val, ck, 0, 0)
	cfg_emit(c, b4, .Br, -1, -1, -1, b6, 0)

	cfg_emit(c, b5, .Mul, r_ok, v_val, ck, 0, 0)
	cfg_emit(c, b5, .Br, -1, -1, -1, b6, 0)

	cfg_emit_phi(c, b6, r_phi, b4, r_err, b5, r_ok)
	cfg_emit(c, b6, .Ret, -1, r_phi, -1, 0, 0)
}

// Case 2: Switch-chain state dispatch followed by correlated cleanup check
build_switch_chain :: proc "contextless" (c: ^CFG, seed: i32) {
	cfg_init(c)
	b0 := cfg_new_block(c) // 0: if mode == 0 -> b1 else b2
	b1 := cfg_new_block(c) // 1
	b2 := cfg_new_block(c) // 2: if mode == 1 -> b3 else b4
	b3 := cfg_new_block(c) // 3
	b4 := cfg_new_block(c) // 4
	b5 := cfg_new_block(c) // 5: join, checks if mode == 0 -> b6 else b7
	b6 := cfg_new_block(c) // 6
	b7 := cfg_new_block(c) // 7
	b8 := cfg_new_block(c) // 8

	mode := cfg_new_val(c)
	x := cfg_new_val(c)
	c0 := cfg_new_val(c)
	c1 := cfg_new_val(c)
	ck := cfg_new_val(c)
	t0 := cfg_new_val(c)
	t1 := cfg_new_val(c)
	t2 := cfg_new_val(c)
	r1 := cfg_new_val(c)
	r3 := cfg_new_val(c)
	r4 := cfg_new_val(c)
	rp := cfg_new_val(c)
	r6 := cfg_new_val(c)
	r7 := cfg_new_val(c)
	rf := cfg_new_val(c)

	cfg_emit(c, b0, .Arg, mode, -1, -1, 0, 0)
	cfg_emit(c, b0, .Arg, x, -1, -1, 1, 0)
	cfg_emit(c, b0, .Const, c0, -1, -1, 0, 0)
	cfg_emit(c, b0, .Const, c1, -1, -1, 1, 0)
	cfg_emit(c, b0, .Const, ck, -1, -1, (seed & 15) + 7, 0)
	cfg_emit(c, b0, .CmpEq, t0, mode, c0, 0, 0)
	cfg_emit(c, b0, .BrCond, -1, t0, -1, b1, b2)

	cfg_emit(c, b1, .Add, r1, x, ck, 0, 0)
	cfg_emit(c, b1, .Br, -1, -1, -1, b5, 0)

	cfg_emit(c, b2, .CmpEq, t1, mode, c1, 0, 0)
	cfg_emit(c, b2, .BrCond, -1, t1, -1, b3, b4)

	cfg_emit(c, b3, .Sub, r3, x, ck, 0, 0)
	cfg_emit(c, b3, .Br, -1, -1, -1, b5, 0)

	cfg_emit(c, b4, .Xor, r4, x, ck, 0, 0)
	cfg_emit(c, b4, .Br, -1, -1, -1, b5, 0)

	// b5 has 3 predecessors (b1, b3, b4) -> threads all 3!
	phi_id := cfg_emit_phi(c, b5, rp, b1, r1, b3, r3)
	c.insts[phi_id].n_phi = 3
	c.insts[phi_id].phi_preds[2] = b4
	c.insts[phi_id].phi_vals[2] = r4
	cfg_emit(c, b5, .CmpEq, t2, mode, c0, 0, 0)
	cfg_emit(c, b5, .BrCond, -1, t2, -1, b6, b7)

	cfg_emit(c, b6, .Add, r6, rp, c1, 0, 0)
	cfg_emit(c, b6, .Br, -1, -1, -1, b8, 0)

	cfg_emit(c, b7, .Mul, r7, rp, ck, 0, 0)
	cfg_emit(c, b7, .Br, -1, -1, -1, b8, 0)

	cfg_emit_phi(c, b8, rf, b6, r6, b7, r7)
	cfg_emit(c, b8, .Ret, -1, rf, -1, 0, 0)
}

// Case 3: Inequality transitivity: x >= 10 implies x < 5 is False and x >= 3 is True
build_inequality_transitivity :: proc "contextless" (c: ^CFG, seed: i32) {
	cfg_init(c)
	b0 := cfg_new_block(c)
	b1 := cfg_new_block(c)
	b2 := cfg_new_block(c)
	b3 := cfg_new_block(c)
	b4 := cfg_new_block(c)
	b5 := cfg_new_block(c)
	b6 := cfg_new_block(c)

	x := cfg_new_val(c)
	y := cfg_new_val(c)
	c10 := cfg_new_val(c)
	c5 := cfg_new_val(c)
	ck := cfg_new_val(c)
	g10 := cfg_new_val(c)
	l5 := cfg_new_val(c)
	v1 := cfg_new_val(c)
	v2 := cfg_new_val(c)
	vp := cfg_new_val(c)
	v4 := cfg_new_val(c)
	v5 := cfg_new_val(c)
	vp2 := cfg_new_val(c)

	cfg_emit(c, b0, .Arg, x, -1, -1, 0, 0)
	cfg_emit(c, b0, .Arg, y, -1, -1, 1, 0)
	cfg_emit(c, b0, .Const, c10, -1, -1, 10, 0)
	cfg_emit(c, b0, .Const, c5, -1, -1, 5, 0)
	cfg_emit(c, b0, .Const, ck, -1, -1, (seed & 7) + 3, 0)
	cfg_emit(c, b0, .CmpGe, g10, x, c10, 0, 0)
	cfg_emit(c, b0, .BrCond, -1, g10, -1, b1, b2)

	cfg_emit(c, b1, .Add, v1, x, y, 0, 0)
	cfg_emit(c, b1, .Br, -1, -1, -1, b3, 0)

	cfg_emit(c, b2, .Sub, v2, y, x, 0, 0)
	cfg_emit(c, b2, .Br, -1, -1, -1, b3, 0)

	cfg_emit_phi(c, b3, vp, b1, v1, b2, v2)
	cfg_emit(c, b3, .CmpLt, l5, x, c5, 0, 0)
	cfg_emit(c, b3, .BrCond, -1, l5, -1, b4, b5)

	cfg_emit(c, b4, .Add, v4, vp, ck, 0, 0)
	cfg_emit(c, b4, .Br, -1, -1, -1, b6, 0)

	cfg_emit(c, b5, .Xor, v5, vp, ck, 0, 0)
	cfg_emit(c, b5, .Br, -1, -1, -1, b6, 0)

	cfg_emit_phi(c, b6, vp2, b4, v4, b5, v5)
	cfg_emit(c, b6, .Ret, -1, vp2, -1, 0, 0)
}

build_jt_corpus :: proc "contextless" (c: ^CFG, kind, seed: i32) {
	switch kind % 4 {
	case 0: build_correlated_diamonds(c, seed)
	case 1: build_phi_flag_threading(c, seed)
	case 2: build_switch_chain(c, seed)
	case 3: build_inequality_transitivity(c, seed)
	}
}
