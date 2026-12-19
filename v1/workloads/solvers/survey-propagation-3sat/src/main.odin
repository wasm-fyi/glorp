package main

import "base:intrinsics"

fnv1a64_u64 :: proc "contextless" (h_in, v: u64) -> u64 {
	h := h_in
	x := v
	for i := 0; i < 8; i += 1 {
		h ~= (x & 0xFF)
		h *= 1099511628211
		x >>= 8
	}
	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	specs := [4]Sat_Spec{
		{n_vars = 120, n_clauses = 492, seed = 0x13572468AABBCCDD},
		{n_vars = 200, n_clauses = 830, seed = 0x2468135711223344},
		{n_vars = 320, n_clauses = 1338, seed = 0x9988776655443322},
		{n_vars = 450, n_clauses = 1885, seed = 0xCAFEBABEDEADBEEF},
	}

	h: u64 = 14695981039346656037

	for idx := 0; idx < len(specs); idx += 1 {
		spec := specs[idx]
		build_threshold_3sat(&g_fg, spec)

		solved := false
		ws_res: Walksat_Result
		sp_res: Sp_Stats

		// Up to 3 SP-guided decimation attempts; fall back to full WalkSAT if SP hits rare conflict
		for attempt := 0; attempt < 3; attempt += 1 {
			fg_reset_state(&g_fg, spec.seed ~ u64(attempt+1)*0x9e3779b97f4a7c15)
			sp_res = sp_decimate_run(&g_fg, 160)
			if !sp_res.conflict_abort {
				ws_res = walksat_solve(&g_fg, 150000, spec.seed + u64(attempt+17), true)
				if ws_res.solved {
					solved = true
					break
				}
			}
		}

		if !solved {
			// Full-formula WalkSAT fallback if SP decimation conflicted
			fg_reset_state(&g_fg, spec.seed)
			ws_res = walksat_solve(&g_fg, 250000, spec.seed ~ 0x517CC1B727220A95, false)
			solved = ws_res.solved
		}

		if !solved || !verify_sat_assignment(&g_fg, &ws_res.assign) {
			intrinsics.trap()
		}

		h = fnv1a64_u64(h, u64(spec.n_vars))
		h = fnv1a64_u64(h, u64(spec.n_clauses))
		h = fnv1a64_u64(h, sp_res.sweeps)
		h = fnv1a64_u64(h, sp_res.decimations)
		h = fnv1a64_u64(h, sp_res.unit_props)
		h = fnv1a64_u64(h, ws_res.flips)

		pos_cnt: u64 = 0
		for v: i32 = 0; v < spec.n_vars; v += 1 {
			if ws_res.assign[v] > 0 {
				pos_cnt += 1
			}
			h = fnv1a64_u64(h, u64(ws_res.assign[v] > 0 ? 1 : 0))
		}
		h = fnv1a64_u64(h, pos_cnt)
	}

	return h
}
