package main

/// 0: Redundant algebraic + strength reduction + sign-extension diamond CFG
build_diamond_algebraic :: proc "contextless" (f: ^Function) {
	reset_function(f)
	b0 := new_block(f)
	b1 := new_block(f)
	b2 := new_block(f)
	b3 := new_block(f)

	x := add_block_param(f, b0)
	y := add_block_param(f, b0)

	c8 := emit_pure(f, b0, .Iconst, -1, -1, -1, 8)
	c0 := emit_pure(f, b0, .Iconst, -1, -1, -1, 0)
	c1 := emit_pure(f, b0, .Iconst, -1, -1, -1, 1)
	c5 := emit_pure(f, b0, .Iconst, -1, -1, -1, 5)
	c11 := emit_pure(f, b0, .Iconst, -1, -1, -1, 11)

	// Strength reduction + identity + reassociation + xor cancel + sext chain
	m1 := emit_pure(f, b0, .Imul, x, c8)         // -> x << 3
	m2 := emit_pure(f, b0, .Imul, x, c1)         // -> x
	a1 := emit_pure(f, b0, .Iadd, m2, c5)
	a2 := emit_pure(f, b0, .Iadd, a1, c11)       // -> x + 16
	x1 := emit_pure(f, b0, .Bxor, y, c11)
	x2 := emit_pure(f, b0, .Bxor, x1, c11)       // -> y
	s1 := emit_pure(f, b0, .Sext8, x2)
	s2 := emit_pure(f, b0, .Sext16, s1)          // -> sext8(y)
	dead := emit_pure(f, b0, .Isub, a2, a2)      // dead + folds to 0
	_ = dead
	cond := emit_pure(f, b0, .IcmpSlt, x, y)
	emit_brif(f, b0, cond, b1, {m1, s2}, b2, {a2, c0})

	// b1: redundant x * 8 (GVN hit with m1!)
	p1_a := add_block_param(f, b1)
	p1_b := add_block_param(f, b1)
	c8_b1 := emit_pure(f, b1, .Iconst, -1, -1, -1, 8)
	m1_dup := emit_pure(f, b1, .Imul, x, c8_b1)  // GVN hit -> m1!
	sum1 := emit_pure(f, b1, .Iadd, p1_a, m1_dup)
	r1 := emit_pure(f, b1, .Iadd, sum1, p1_b)
	emit_jump(f, b1, b3, {r1, c1})

	// b2: select(c, v, v) + bor(v, 0)
	p2_a := add_block_param(f, b2)
	p2_b := add_block_param(f, b2)
	sel := emit_pure(f, b2, .Select, cond, p2_a, p2_a) // -> p2_a
	r2 := emit_pure(f, b2, .Bor, sel, p2_b)            // -> sel
	emit_jump(f, b2, b3, {r2, c5})

	// b3: multi-value join params (res, tag)
	j_res := add_block_param(f, b3)
	j_tag := add_block_param(f, b3)
	fin := emit_pure(f, b3, .Iadd, j_res, j_tag)
	emit_return(f, b3, fin)
}

/// 1: Loop with loop-invariant computation + multi-value induction variables
build_loop_licm :: proc "contextless" (f: ^Function) {
	reset_function(f)
	b_entry := new_block(f)
	b_pre := new_block(f)
	b_hdr := new_block(f)
	b_body := new_block(f)
	b_exit := new_block(f)

	n := add_block_param(f, b_entry)
	base := add_block_param(f, b_entry)
	c0 := emit_pure(f, b_entry, .Iconst, -1, -1, -1, 0)
	emit_jump(f, b_entry, b_pre, {})

	emit_jump(f, b_pre, b_hdr, {c0, c0})

	// b_hdr(i, acc)
	i_val := add_block_param(f, b_hdr)
	acc_val := add_block_param(f, b_hdr)
	cond := emit_pure(f, b_hdr, .IcmpSlt, i_val, n)
	emit_brif(f, b_hdr, cond, b_body, {}, b_exit, {acc_val})

	// b_body: loop-invariant stride * 4 + sext32(sext16(base)) + dead code
	c4 := emit_pure(f, b_body, .Iconst, -1, -1, -1, 4)
	c1 := emit_pure(f, b_body, .Iconst, -1, -1, -1, 1)
	c16 := emit_pure(f, b_body, .Iconst, -1, -1, -1, 16)
	inv_mul := emit_pure(f, b_body, .Imul, base, c4)
	inv_sext1 := emit_pure(f, b_body, .Sext16, inv_mul)
	inv_sext2 := emit_pure(f, b_body, .Sext32, inv_sext1)
	inv_off := emit_pure(f, b_body, .Iadd, inv_sext2, c16)
	dead_xor := emit_pure(f, b_body, .Bxor, i_val, i_val)
	_ = dead_xor
	step_val := emit_pure(f, b_body, .Iadd, inv_off, i_val)
	next_acc := emit_pure(f, b_body, .Iadd, acc_val, step_val)
	next_i := emit_pure(f, b_body, .Iadd, i_val, c1)
	emit_jump(f, b_body, b_hdr, {next_i, next_acc})

	// b_exit(final_acc)
	fin_acc := add_block_param(f, b_exit)
	emit_return(f, b_exit, fin_acc)
}

/// 2..7: Procedural multi-block CFG with nested diamonds, bitmasks, sext chains, and loops
build_procedural_fn :: proc "contextless" (f: ^Function, seed: u32) {
	reset_function(f)
	b0 := new_block(f)
	b1 := new_block(f)
	b2 := new_block(f)
	b3 := new_block(f)
	b4 := new_block(f)
	b5 := new_block(f)

	p0 := add_block_param(f, b0)
	p1 := add_block_param(f, b0)

	rng := seed * 0x9E3779B9 + 0x243F6A88
	next_u :: proc "contextless" (r: ^u32) -> u32 {
		v := r^
		v ~= v << 13
		v ~= v >> 17
		v ~= v << 5
		r^ = v
		return v
	}

	k0 := emit_pure(f, b0, .Iconst, -1, -1, -1, i64(next_u(&rng) & 0xFF))
	k1 := emit_pure(f, b0, .Iconst, -1, -1, -1, 16)
	k_mask := emit_pure(f, b0, .Iconst, -1, -1, -1, 0x7FFF)
	k0_v := emit_pure(f, b0, .Iconst, -1, -1, -1, 0)

	// Build redundant expressions + sext + bitmask + strength reduction
	t0 := emit_pure(f, b0, .Imul, p0, k1)
	t1 := emit_pure(f, b0, .Iadd, t0, k0)
	t2 := emit_pure(f, b0, .Band, t1, k_mask)
	t3 := emit_pure(f, b0, .Sext16, t2)
	t4 := emit_pure(f, b0, .Sext32, t3)
	t5 := emit_pure(f, b0, .Iadd, t4, k0_v) // + 0
	cond := emit_pure(f, b0, .IcmpSlt, p0, p1)
	emit_brif(f, b0, cond, b1, {t5}, b2, {t2})

	// b1: redundant copy of t0 + dead chain
	b1_in := add_block_param(f, b1)
	k1_dup := emit_pure(f, b1, .Iconst, -1, -1, -1, 16)
	dup_t0 := emit_pure(f, b1, .Imul, p0, k1_dup)
	d_dead := emit_pure(f, b1, .Isub, dup_t0, dup_t0)
	_ = d_dead
	b1_out := emit_pure(f, b1, .Iadd, b1_in, dup_t0)
	emit_jump(f, b1, b3, {b1_out, p1})

	// b2: xor cancel + sext8
	b2_in := add_block_param(f, b2)
	x_a := emit_pure(f, b2, .Bxor, b2_in, k_mask)
	x_b := emit_pure(f, b2, .Bxor, x_a, k_mask)
	s_a := emit_pure(f, b2, .Sext8, x_b)
	s_b := emit_pure(f, b2, .Sext16, s_a)
	emit_jump(f, b2, b3, {s_b, p0})

	// b3 -> loop header b4(iter, acc)
	j_a := add_block_param(f, b3)
	j_b := add_block_param(f, b3)
	c_limit := emit_pure(f, b3, .Iconst, -1, -1, -1, 6)
	c_one := emit_pure(f, b3, .Iconst, -1, -1, -1, 1)
	emit_jump(f, b3, b4, {k0_v, j_a})

	// b4(iter, acc)
	it := add_block_param(f, b4)
	ac := add_block_param(f, b4)
	l_cond := emit_pure(f, b4, .IcmpSlt, it, c_limit)
	l_inv := emit_pure(f, b4, .Iadd, j_b, k0)
	l_step := emit_pure(f, b4, .Iadd, ac, l_inv)
	l_next := emit_pure(f, b4, .Iadd, it, c_one)
	emit_brif(f, b4, l_cond, b4, {l_next, l_step}, b5, {ac})

	// b5(ret)
	fin := add_block_param(f, b5)
	emit_return(f, b5, fin)
}
