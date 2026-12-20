package main

g_cfg: CFG
g_dfa: DFAState

fnv1a_u64 :: #force_inline proc "contextless" (h_in, v: u64) -> u64 {
	h := h_in ~ v
	return h * 1099511628211
}

verify_kat :: proc "contextless" () -> bool {
	// Classic loop CFG:
	// B0: v0 = ... (def0); v1 = ... (def1) -> B1
	// B1: use v0, v1; v2 = v0 + v1 (def2) -> B2, B3
	// B2: v1 = v2 (def3); -> B1 (backedge)
	// B3: use v2; v3 = v2 (def4, dead!)
	cfg_reset(&g_cfg)
	g_cfg.num_blocks = 4
	g_cfg.num_vars = 4
	g_cfg.num_defs = 5

	g_cfg.insns[0] = Insn{def_var = 0, use1 = -1, use2 = -1, def_id = 0}
	g_cfg.insns[1] = Insn{def_var = 1, use1 = -1, use2 = -1, def_id = 1}
	g_cfg.blocks[0] = Block{insn_start = 0, insn_count = 2}

	g_cfg.insns[2] = Insn{def_var = 2, use1 = 0, use2 = 1, def_id = 2}
	g_cfg.blocks[1] = Block{insn_start = 2, insn_count = 1}

	g_cfg.insns[3] = Insn{def_var = 1, use1 = 2, use2 = -1, def_id = 3}
	g_cfg.blocks[2] = Block{insn_start = 3, insn_count = 1}

	g_cfg.insns[4] = Insn{def_var = 3, use1 = 2, use2 = -1, def_id = 4}
	g_cfg.blocks[3] = Block{insn_start = 4, insn_count = 1}
	g_cfg.num_insns = 5

	cfg_add_edge(&g_cfg, 0, 1)
	cfg_add_edge(&g_cfg, 1, 2)
	cfg_add_edge(&g_cfg, 1, 3)
	cfg_add_edge(&g_cfg, 2, 1)
	cfg_compute_orders(&g_cfg)

	res := dfa_solve(&g_cfg, &g_dfa)
	if !res.valid_fp {
		return false
	}
	// v0 and v1 must be live-in at B1 (v0 is loop-invariant live-through B1/B2!)
	if !bv_test(&g_dfa.live_in[1], 0) || !bv_test(&g_dfa.live_in[1], 1) {
		return false
	}
	// v0 must be live-out at B2 because of backedge B2 -> B1
	if !bv_test(&g_dfa.live_out[2], 0) {
		return false
	}
	// def4 (v3) in B3 is dead
	if res.dead_defs != 1 {
		return false
	}
	// Reaching defs at B1 input: def0, def1 (from B0), def2, def3 (from B2 backedge)
	if !bv_test(&g_dfa.rd_in[1], 0) || !bv_test(&g_dfa.rd_in[1], 1) || !bv_test(&g_dfa.rd_in[1], 3) {
		return false
	}
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_kat() {
		return 0xDEAD0001
	}

	acc: u64 = 14695981039346656037
	for trial in 0 ..< 16 {
		nblocks := 64 + ((trial * 11) % 64)
		nvars := 96 + ((trial * 17) % 96)
		cfg_generate(&g_cfg, nblocks, nvars, 0x20260700 + u64(trial)*997)

		res := dfa_solve(&g_cfg, &g_dfa)
		if !res.valid_fp {
			return 0xDEAD0002 + u64(trial)
		}

		acc = fnv1a_u64(acc, u64(res.live_iters))
		acc = fnv1a_u64(acc, u64(res.reach_iters))
		acc = fnv1a_u64(acc, u64(res.dead_defs))
		acc = fnv1a_u64(acc, u64(res.live_bits))
		acc = fnv1a_u64(acc, u64(res.reach_bits))

		for b in 0 ..< g_cfg.num_blocks {
			for w in 0 ..< BV_WORDS {
				acc = fnv1a_u64(acc, g_dfa.live_in[b].w[w] ~ g_dfa.rd_out[b].w[w])
			}
		}
	}
	return acc
}
