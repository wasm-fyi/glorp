package main

g_fn_orig: Function
g_fn_opt:  Function
g_eg:      EGraph

fnv1a64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

verify_kat :: proc "contextless" () -> u64 {
	// 1. Diamond algebraic + GVN + strength reduction + sext chain
	build_diamond_algebraic(&g_fn_orig)
	g_fn_opt = g_fn_orig

	args := [2]i64{13, 27}
	pre, ok0 := eval_ir(&g_fn_orig, args[:])
	if !ok0 { return 0xDEAD0001 }

	run_aegraph_pass(&g_fn_opt, &g_eg)
	post, ok1 := eval_ir(&g_fn_opt, args[:])
	if !ok1 || pre != post { return 0xDEAD0002 }
	if g_eg.rules_fired < 4 || g_eg.gvn_hits == 0 { return 0xDEAD0003 }

	// Also test other branch direction (x >= y)
	args2 := [2]i64{42, 10}
	pre2, ok2 := eval_ir(&g_fn_orig, args2[:])
	post2, ok3 := eval_ir(&g_fn_opt, args2[:])
	if !ok2 || !ok3 || pre2 != post2 { return 0xDEAD0004 }

	// 2. Loop LICM + multi-value params
	build_loop_licm(&g_fn_orig)
	g_fn_opt = g_fn_orig
	largs := [2]i64{8, 123}
	lpre, lok0 := eval_ir(&g_fn_orig, largs[:])
	run_aegraph_pass(&g_fn_opt, &g_eg)
	lpost, lok1 := eval_ir(&g_fn_opt, largs[:])
	if !lok0 || !lok1 || lpre != lpost { return 0xDEAD0005 }
	if g_eg.licm_hoisted == 0 { return 0xDEAD0006 }

	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	err := verify_kat()
	if err != 0 { return err }

	h: u64 = 14695981039346656037

	for pass in 0..<4 {
		// Diamond algebraic across varying inputs
		build_diamond_algebraic(&g_fn_orig)
		g_fn_opt = g_fn_orig
		run_aegraph_pass(&g_fn_opt, &g_eg)
		h = fnv1a64(h, u64(g_eg.gvn_hits))
		h = fnv1a64(h, u64(g_eg.rules_fired))
		h = fnv1a64(h, u64(g_eg.unions_made))
		for s in 0..<4 {
			args := [2]i64{i64(pass * 17 + s * 5 - 30), i64(s * 13 + 7)}
			v0, ok0 := eval_ir(&g_fn_orig, args[:])
			v1, ok1 := eval_ir(&g_fn_opt, args[:])
			if !ok0 || !ok1 || v0 != v1 { return 0xDEAD0010 }
			h = fnv1a64(h, u64(v1))
		}

		// Loop LICM
		build_loop_licm(&g_fn_orig)
		g_fn_opt = g_fn_orig
		run_aegraph_pass(&g_fn_opt, &g_eg)
		h = fnv1a64(h, u64(g_eg.licm_hoisted))
		for s in 0..<3 {
			args := [2]i64{i64(5 + s * 3 + pass), i64(100 + s * 71)}
			v0, ok0 := eval_ir(&g_fn_orig, args[:])
			v1, ok1 := eval_ir(&g_fn_opt, args[:])
			if !ok0 || !ok1 || v0 != v1 { return 0xDEAD0020 }
			h = fnv1a64(h, u64(v1))
		}

		// Procedural multi-block CFGs
		for g in 0..<6 {
			build_procedural_fn(&g_fn_orig, u32(pass * 16 + g + 1))
			g_fn_opt = g_fn_orig
			run_aegraph_pass(&g_fn_opt, &g_eg)
			args := [2]i64{i64(19 + g * 7), i64(25 + pass * 11)}
			v0, ok0 := eval_ir(&g_fn_orig, args[:])
			v1, ok1 := eval_ir(&g_fn_opt, args[:])
			if !ok0 || !ok1 || v0 != v1 { return 0xDEAD0030 + u64(g) }
			h = fnv1a64(h, u64(v1))
			h = fnv1a64(h, u64(g_fn_opt.num_insts))
			h = fnv1a64(h, u64(g_eg.rules_fired))
			h = fnv1a64(h, u64(g_eg.gvn_hits))
		}
	}

	return h
}
