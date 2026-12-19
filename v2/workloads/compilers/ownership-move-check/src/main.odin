package main

g_fn:   MirFunc
g_dfa:  DataflowResult
g_elab: DropElabResult

mix64 :: proc "contextless" (h: u64, x: u64) -> u64 {
	v := h ~ x
	v *= 0x100000001b3
	v ~= v >> 33
	v *= 0xff51afd7ed558ccd
	v ~= v >> 33
	return v
}

hash_results :: proc "contextless" (h: u64, dfa: ^DataflowResult, elab: ^DropElabResult) -> u64 {
	acc := h
	acc = mix64(acc, u64(dfa.iterations))
	acc = mix64(acc, u64(dfa.err_count))
	for i in 0 ..< int(dfa.err_count) {
		e := &dfa.errors[i]
		packed := (u64(e.block) << 24) | (u64(e.stmt) << 16) | (u64(e.local) << 8) | (u64(e.field) << 4) | u64(e.kind)
		acc = mix64(acc, packed)
	}
	acc = mix64(acc, u64(elab.flag_count))
	acc = mix64(acc, (u64(elab.static_cnt) << 32) | (u64(elab.elided_cnt) << 16) | u64(elab.cond_cnt))
	acc = mix64(acc, u64(elab.setflag_cnt))
	for i in 0 ..< int(elab.op_count) {
		op := &elab.ops[i]
		packed := (u64(op.kind) << 48) | (u64(op.block) << 40) | (u64(op.stmt) << 32) | (u64(op.local) << 24) | (u64(op.flag_id) << 16) | u64(op.field_mask)
		acc = mix64(acc, packed)
	}
	return acc
}

@(export)
benchmark :: proc "c" () -> u64 {
	digest: u64 = 0xcbf29ce484222325

	// KAT 1: conditional move requiring DropFlag + CondDrop, sound on all branch paths
	build_kat_conditional_drop(&g_fn)
	run_dataflow(&g_fn, &g_dfa)
	elaborate_drops(&g_fn, &g_dfa, &g_elab)
	if g_dfa.err_count != 0 || g_elab.flag_count != 1 || g_elab.cond_cnt != 1 {
		return 0xDEAD0001
	}
	for p: u32 = 0; p < 4; p += 1 {
		ok, dc := verify_drop_paths(&g_fn, &g_elab, p)
		if !ok do return 0xDEAD0002
		digest = mix64(digest, u64(dc))
	}
	digest = hash_results(digest, &g_dfa, &g_elab)

	// KAT 2: partial move + field reinit -> 0 errors, static drop
	build_kat_partial_reinit(&g_fn)
	run_dataflow(&g_fn, &g_dfa)
	elaborate_drops(&g_fn, &g_dfa, &g_elab)
	if g_dfa.err_count != 0 || g_elab.flag_count != 0 || g_elab.static_cnt < 2 {
		return 0xDEAD0003
	}
	ok2, dc2 := verify_drop_paths(&g_fn, &g_elab, 0)
	if !ok2 do return 0xDEAD0004
	digest = mix64(digest, u64(dc2))
	digest = hash_results(digest, &g_dfa, &g_elab)

	// KAT 3: illegal use-after-move across branch -> must catch >= 2 errors
	build_kat_illegal_use(&g_fn)
	run_dataflow(&g_fn, &g_dfa)
	elaborate_drops(&g_fn, &g_dfa, &g_elab)
	if g_dfa.err_count < 2 {
		return 0xDEAD0005
	}
	digest = hash_results(digest, &g_dfa, &g_elab)

	// KAT 4: loop-carried move + reinit -> 0 errors, static drop on exit
	build_kat_loop_reinit(&g_fn)
	run_dataflow(&g_fn, &g_dfa)
	elaborate_drops(&g_fn, &g_dfa, &g_elab)
	if g_dfa.err_count != 0 || g_elab.flag_count != 0 {
		return 0xDEAD0006
	}
	digest = hash_results(digest, &g_dfa, &g_elab)

	// Procedural corpus of 28 multi-diamond MIR functions
	for c: u32 = 0; c < 28; c += 1 {
		build_procedural_mir(&g_fn, c)
		run_dataflow(&g_fn, &g_dfa)
		elaborate_drops(&g_fn, &g_dfa, &g_elab)
		if (c % 3) == 1 {
			if g_dfa.err_count == 0 do return 0xDEAD2000 | u64(c)
		} else {
			if g_dfa.err_count != 0 do return 0xDEAD3000 | u64(c)
		}
		for p: u32 = 0; p < 8; p += 1 {
			okp, dcp := verify_drop_paths(&g_fn, &g_elab, p)
			if !okp do return 0xDEAD1000 | u64(c)
			digest = mix64(digest, u64(dcp))
		}
		digest = hash_results(digest, &g_dfa, &g_elab)
	}

	return digest
}
