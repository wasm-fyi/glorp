package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h
	w := v
	for _ in 0 ..< 8 {
		x = (x ~ (w & 0xFF)) * 1099511628211
		w >>= 8
	}
	return x
}

step_branch :: proc "contextless" (u: ^GShareBtbUnit, pc: u32, kind: BranchKind, taken: bool, target: u32) {
	pred := predictor_predict(u, pc)
	predictor_resolve(u, pc, kind, taken, target, pred)
}

@(export)
benchmark :: proc "c" () -> u64 {
	u := &g_pred
	predictor_reset(u)

	// Workload 1: Nested loop nest (outer 24 x inner 10) + correlated conditional branches
	for outer in 0 ..< 24 {
		// Correlated predicate A vs B (tests GShare XOR history sensitivity)
		cond_a := ((outer % 3) == 0) || ((outer & 7) == 5)
		step_branch(u, 0x00401000, .COND, cond_a, 0x00401020)

		for inner in 0 ..< 10 {
			// Inner loop body: correlated branch that depends on cond_a and inner parity
			cond_b := cond_a && ((inner & 1) == 0)
			step_branch(u, 0x00401040, .COND, cond_b, 0x00401060)

			// Deep call/return chain exercising 16-entry RAS + overflow (>16 levels on outer==7)
			depth := 18 if outer == 7 else 4
			for d in 0 ..< depth {
				call_pc := u32(0x00402000 + d * 0x20)
				callee_pc := u32(0x00403000 + d * 0x40)
				step_branch(u, call_pc, .CALL, true, callee_pc)
			}
			for d := depth - 1; d >= 0; d -= 1 {
				ret_pc := u32(0x00403028 + d * 0x40)
				caller_next := u32(0x00402000 + d * 0x20 + 4)
				step_branch(u, ret_pc, .RET, true, caller_next)
			}

			// Inner loop back-edge
			step_branch(u, 0x00401090, .COND, inner < 9, 0x00401030)
		}

		// Correlated post-loop branch sharing same PC modulo aliasing check
		cond_c := !cond_a
		step_branch(u, 0x004010B0, .COND, cond_c, 0x004010D0)

		// Outer loop back-edge
		step_branch(u, 0x004010F0, .COND, outer < 23, 0x00401000)
	}

	// Workload 2: Polymorphic indirect jump / switch table + BTB capacity pressure (300 distinct PCs > 256-entry BTB)
	rng := u32(0x13579BDF)
	for step in 0 ..< 400 {
		rng = rng * 1664525 + 1013904223
		// 300 distinct branch PCs forcing 2-way BTB LRU evictions
		bpc := u32(0x00410000 + (step % 300) * 8)
		if (step & 3) == 0 {
			// Indirect dispatch across 4 targets
			target := u32(0x00420000 + ((rng >> 28) & 3) * 0x80)
			step_branch(u, bpc, .INDIRECT, true, target)
		} else {
			taken := ((rng >> 16) & 3) != 0
			step_branch(u, bpc, .COND, taken, bpc + 0x24)
		}
	}

	// Compute floating-point accuracy scaled to basis points (exercises nontrapping-fptoint)
	acc_pct := (f64(u.stats.dir_correct) * 10000.0) / f64(u.stats.total_branches)
	acc_bps := u64(i64(acc_pct))

	h := u64(14695981039346656037)
	h = fnv1a64_u64(h, u.stats.total_branches)
	h = fnv1a64_u64(h, u.stats.dir_correct)
	h = fnv1a64_u64(h, u.stats.dir_mispred)
	h = fnv1a64_u64(h, u.stats.btb_hits)
	h = fnv1a64_u64(h, u.stats.btb_misses)
	h = fnv1a64_u64(h, u.stats.target_mispred)
	h = fnv1a64_u64(h, u.stats.ras_hits)
	h = fnv1a64_u64(h, u.stats.ras_mispred)
	h = fnv1a64_u64(h, u.stats.pipeline_flushes)
	h = fnv1a64_u64(h, acc_bps)

	// Fold PHT & BTB final microarchitectural state into checksum
	for i := 0; i < PHT_SIZE; i += 8 {
		word := u64(u.pht[i + 0]) | (u64(u.pht[i + 1]) << 2) |
		        (u64(u.pht[i + 2]) << 4) | (u64(u.pht[i + 3]) << 6) |
		        (u64(u.pht[i + 4]) << 8) | (u64(u.pht[i + 5]) << 10) |
		        (u64(u.pht[i + 6]) << 12) | (u64(u.pht[i + 7]) << 14)
		h = fnv1a64_u64(h, word)
	}
	for s in 0 ..< BTB_SETS {
		for w in 0 ..< BTB_WAYS {
			e := u.btb[s][w]
			if e.valid {
				h = fnv1a64_u64(h, (u64(e.tag) << 32) | u64(e.target) | u64(e.kind))
			}
		}
	}
	return h
}
