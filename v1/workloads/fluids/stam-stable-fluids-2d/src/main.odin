package main

g_fluid: Fluid_Grid

fnv1a64_u64 :: proc "contextless" (h, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 0x100000001b3
	}
	return acc
}

fnv1a64_quant :: proc "contextless" (h: u64, v, scale: f64) -> u64 {
	if v != v do return fnv1a64_u64(h, 0xBADBADBADBAD)
	q := i64(v * scale + (v >= 0.0 ? 0.5 : -0.5))
	return fnv1a64_u64(h, u64(q))
}

inject_jets :: proc "contextless" (g: ^Fluid_Grid, frame: int) {
	for k := 0; k < N_CELLS; k += 1 {
		g.u_prev[k] = 0.0
		g.v_prev[k] = 0.0
		g.dens_prev[k] = 0.0
	}

	// Colliding twin ink jets + thermal buoyancy from bottom emitter
	for j := 17; j <= 23; j += 1 {
		g.u_prev[ix(4, j)] += 4.5
		g.dens_prev[ix(4, j)] += 8.0
		g.u_prev[ix(N_INT - 3, j)] -= 4.2
		g.dens_prev[ix(N_INT - 3, j)] += 8.0
	}

	// Swirling bottom plume with periodic wobble
	sway := (frame % 12 < 6) ? 1.1 : -1.1
	for i := 18; i <= 22; i += 1 {
		g.v_prev[ix(i, 4)] += 5.0
		g.u_prev[ix(i, 4)] += sway
		g.dens_prev[ix(i, 4)] += 10.0
	}

	// Buoyancy force proportional to dye concentration
	for j := 1; j <= N_INT; j += 1 {
		for i := 1; i <= N_INT; i += 1 {
			id := ix(i, j)
			g.v_prev[id] += 0.35 * g.dens[id]
		}
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	reset_grid(&g_fluid)

	dt := 0.06
	visc := 0.00012
	diff := 0.00008

	for frame := 0; frame < 40; frame += 1 {
		inject_jets(&g_fluid, frame)
		vel_step(&g_fluid, visc, dt)
		dens_step(&g_fluid, diff, dt)
	}

	// Verify positive dye mass & bounded divergence residual
	total_dens := 0.0
	max_div := 0.0
	for j := 1; j <= N_INT; j += 1 {
		for i := 1; i <= N_INT; i += 1 {
			id := ix(i, j)
			total_dens += g_fluid.dens[id]
			d := abs_f64(g_fluid.u[ix(i + 1, j)] - g_fluid.u[ix(i - 1, j)] +
			             g_fluid.v[ix(i, j + 1)] - g_fluid.v[ix(i, j - 1)]) * 0.5 * f64(N_INT)
			if d > max_div do max_div = d
		}
	}
	if total_dens <= 1.0 || max_div > 15.0 {
		return 0xDEAD5001
	}

	checksum: u64 = 0xcbf29ce484222325
	checksum = fnv1a64_quant(checksum, total_dens, 1e4)
	checksum = fnv1a64_quant(checksum, max_div, 1e4)
	for k := 0; k < N_CELLS; k += 1 {
		checksum = fnv1a64_quant(checksum, g_fluid.u[k], 1e4)
		checksum = fnv1a64_quant(checksum, g_fluid.v[k], 1e4)
		checksum = fnv1a64_quant(checksum, g_fluid.dens[k], 1e4)
		checksum = fnv1a64_quant(checksum, g_fluid.p[k], 1e4)
	}

	return checksum
}
