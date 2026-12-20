package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

// SIMD128 digest lane combiner (ensures Wasm 2.0 SIMD128 emission)
simd_digest :: proc "contextless" (a, b, c, d: i32) -> u64 {
	v1 := #simd[4]i32{a, b, c, d}
	v2 := #simd[4]i32{c ~ 0x5555, d + 17, a * 3, b - 11}
	v3 := (v1 + v2) ~ #simd[4]i32{0x1357, 0x2468, 0x369c, 0x48bf}
	arr := transmute([4]u32)v3
	return (u64(arr[0]) << 32) | u64(arr[1] ~ arr[2] ~ arr[3])
}

g_cfg: CFG

@export
benchmark :: proc "contextless" () -> u64 {
	h: u64 = 14695981039346656037
	rng: u64 = 0x9e3779b97f4a7c15

	for round: i32 = 0; round < 16; round += 1 {
		for kind: i32 = 0; kind < 4; kind += 1 {
			build_jt_corpus(&g_cfg, kind, round * 9 + kind)

			r0 := i32(splitmix64(&rng) & 31) - 10
			r1 := i32(splitmix64(&rng) & 31) - 10
			// Exercise x == 0 and mode == 0, 1, 2 across rounds
			t0 := (round % 3) == 0 ? 0 : ((round % 3) == 1 ? 1 : r0)
			inputs := [4][4]i32{
				{t0, r1, 3, 7},
				{0, r1 + 5, -2, 1},
				{1, -r1, 9, 4},
				{12, r0, 0, -5},
			}

			before_res: [4]i64
			for t: i32 = 0; t < 4; t += 1 {
				before_res[t] = eval_cfg(&g_cfg, inputs[t])
			}
			br_before := cfg_count_cond_branches(&g_cfg)

			stats := run_jump_threading(&g_cfg)
			br_after := cfg_count_cond_branches(&g_cfg)

			if stats.threaded_edges == 0 && stats.folded_branches == 0 {
				return 0xDEAD1000 | u64(kind)
			}
			if br_after >= br_before && kind != 3 {
				return 0xDEAD2000 | u64(kind)
			}

			for t: i32 = 0; t < 4; t += 1 {
				after := eval_cfg(&g_cfg, inputs[t])
				if after != before_res[t] {
					return 0xDEAD3000 | (u64(kind) << 4) | u64(t)
				}
				h = fnv1a64_u64(h, u64(after))
			}

			h = fnv1a64_u64(h, simd_digest(stats.threaded_edges, stats.folded_branches, stats.blocks_duped, stats.blocks_pruned))
			h = fnv1a64_u64(h, u64(br_after))

			for b: i32 = 0; b < g_cfg.n_blocks; b += 1 {
				if !g_cfg.blocks[b].alive do continue
				h = fnv1a64_u64(h, u64(g_cfg.blocks[b].n_insts))
				for i: i32 = 0; i < g_cfg.blocks[b].n_insts; i += 1 {
					id := g_cfg.blocks[b].insts[i]
					h = fnv1a64_u64(h, u64(g_cfg.insts[id].op))
				}
			}
		}
	}
	return h
}
