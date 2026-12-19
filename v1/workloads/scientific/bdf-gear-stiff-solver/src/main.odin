package main

g_solver: Bdf_Solver

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

quantize_f64 :: proc "contextless" (x: f64, scale: f64) -> u64 {
	c := w_clamp(x, -1e9, 1e9) * scale
	return u64(i64(c >= 0.0 ? c + 0.5 : c - 0.5))
}

integrate_system :: proc "contextless" (sys: Chem_System_Id, n_samples: int, h_hash: ^u64) -> bool {
	y0: [MAX_DIM]f64
	y_interp: [MAX_DIM]f64
	t0, t1, rtol, atol := system_init(sys, &y0)
	bdf_init(&g_solver, sys, &y0, t0, t1, rtol, atol)

	next_sample := 1
	for g_solver.t < t1 {
		if !bdf_step(&g_solver) {
			return false
		}
		for next_sample <= n_samples {
			t_out := t0 + (t1 - t0) * f64(next_sample) / f64(n_samples)
			if t_out > g_solver.t {
				break
			}
			nordsieck_interp(&g_solver, t_out, &y_interp)
			for i := 0; i < g_solver.dim; i += 1 {
				h_hash^ = fnv1a64_u64(h_hash^, quantize_f64(y_interp[i], 65536.0))
			}
			next_sample += 1
		}
		if g_solver.stats.nsteps > 25000 {
			return false
		}
	}

	// Self-check invariants per system
	nordsieck_interp(&g_solver, t1, &y_interp)
	switch sys {
	case .Robertson:
		// Mass conservation y0 + y1 + y2 == 1.0, and y2 approaches 1.0 at t=1e5
		mass := y_interp[0] + y_interp[1] + y_interp[2]
		if w_abs(mass - 1.0) > 1.0e-5 do return false
		if y_interp[2] < 0.75 || y_interp[0] < 0.0 do return false
	case .Oregonator:
		for i := 0; i < 3; i += 1 {
			if y_interp[i] < 0.0 do return false
		}
	case .Hires:
		// Hairer & Wanner HIRES reference check at t=321.8122: y[0] ~= 0.00073713, y[6]+y[7] == 0.0057
		if w_abs(y_interp[0] - 0.00073713) > 1.0e-5 do return false
		if w_abs((y_interp[6] + y_interp[7]) - 0.0057) > 1.0e-6 do return false
		if w_abs(y_interp[7] - 0.002850) > 1.0e-4 do return false
		if g_solver.stats.max_ord < 3 do return false
	case .Stratospheric_Ozone:
		// NOx conservation: NO + NO2 == 0.020
		nox := y_interp[2] + y_interp[3]
		if w_abs(nox - 0.020) > 1.0e-5 do return false
		if y_interp[1] <= 0.0 do return false
	}

	h_hash^ = fnv1a64_u64(h_hash^, u64(g_solver.stats.nsteps))
	h_hash^ = fnv1a64_u64(h_hash^, u64(g_solver.stats.max_ord))
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 14695981039346656037

	systems := [4]Chem_System_Id{
		.Robertson,
		.Oregonator,
		.Hires,
		.Stratospheric_Ozone,
	}
	sample_counts := [4]int{64, 96, 80, 96}

	for idx := 0; idx < 4; idx += 1 {
		if !integrate_system(systems[idx], sample_counts[idx], &checksum) {
			return 0xDEAD000100000000 | u64(idx)
		}
	}

	return checksum
}
