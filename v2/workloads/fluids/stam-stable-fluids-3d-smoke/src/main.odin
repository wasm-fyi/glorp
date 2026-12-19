package main

g_smoke: SmokeGrid

fnv1a64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

hash_quantized :: proc "contextless" (h: u64, x: f32, scale: f32) -> u64 {
	// Saturating float-to-int quantization for deterministic cross-runtime checksums
	q := i64(x * scale)
	return fnv1a64(h, transmute(u64)q)
}

run_smoke_scenario :: proc "contextless" (g: ^SmokeGrid, p: ^SimParams, steps: i32, h_in: u64) -> u64 {
	reset_grid(g)
	solid_cells := build_obstacles(g, p.emitter_mode)
	h := fnv1a64(h_in, u64(solid_cells))

	for step: i32 = 0; step < steps; step += 1 {
		// 1. Inject heated buoyant smoke & swirl jet momentum
		inject_plume_sources(g, p, step)
		// 2. Apply Boussinesq thermal buoyancy on staggered v-faces (SIMD)
		apply_buoyancy_simd(g, p)
		// 3. Fedkiw-Stam-Jensen vorticity confinement for rolling Kelvin-Helmholtz billows (SIMD)
		apply_vorticity_confinement_simd(g, p)
		// 4. First projection to make advecting velocity field divergence-free
		project_incompressible_rb_sor(g, p.sor_omega, p.sor_iters)
		// 5. Interpolate projected velocity to cell centers and advect density (MacCormack SIMD) + temperature (SL SIMD)
		interpolate_vel_to_centers_simd(g)
		advect_density_maccormack_simd(g, p.dt)
		advect_scalar_sl_simd(g, g.temp[:], g.temp_tmp[:], p.dt)
		for i: i32 = 0; i < NCELLS; i += 4 {
			store_f4(g.temp[:], i, load_f4(g.temp_tmp[:], i))
		}
		// 6. Self-advect staggered MAC velocity fields (RK2 midpoint semi-Lagrangian)
		advect_mac_velocity(g, p.dt)
		// 7. Second incompressible projection
		project_incompressible_rb_sor(g, p.sor_omega, p.sor_iters)
		// 8. Thermal cooling & ambient smoke dissipation (SIMD)
		apply_dissipation_simd(g, p)

		// Mid-simulation plume telemetry probe
		if (step & 3) == 3 {
			mid_idx := cell_idx(NX / 2, 10 + (step % 14), NZ / 2)
			h = hash_quantized(h, g.density[mid_idx], 100000.0)
			h = hash_quantized(h, g.temp[mid_idx], 100000.0)
		}
	}

	diag := compute_plume_diagnostics(g)
	h = hash_quantized(h, diag.total_smoke, 10000.0)
	h = hash_quantized(h, diag.total_thermal, 10000.0)
	h = hash_quantized(h, diag.com_height_y, 100000.0)
	h = hash_quantized(h, diag.max_v_up, 100000.0)
	h = hash_quantized(h, diag.kinetic_energy, 10000.0)
	h = hash_quantized(h, diag.enstrophy, 10000.0)
	h = hash_quantized(h, diag.rms_divergence, 1000000.0)
	h = fnv1a64(h, u64(diag.active_plume_cells))

	// Hash volumetric 3D plume slice samples across height and width
	for y: i32 = 4; y < NY - 2; y += 5 {
		for x: i32 = 4; x < NX - 2; x += 5 {
			idx := cell_idx(x, y, NZ / 2)
			h = hash_quantized(h, g.density[idx], 100000.0)
			h = hash_quantized(h, g.vc[idx], 100000.0)
			h = hash_quantized(h, g.pressure[idx], 100000.0)
		}
	}

	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	err := run_smoke_kat(&g_smoke)
	if err != 0 {
		return err
	}

	h: u64 = 14695981039346656037

	// Scenario 1: Single buoyant heated smoke plume rising around suspended spherical deflector
	p1 := SimParams{
		dt           = 0.16,
		alpha_smoke  = 0.18,
		beta_temp    = 1.45,
		eps_vort     = 1.85,
		temp_cool    = 0.14,
		dens_decay   = 0.05,
		sor_omega    = 1.62,
		sor_iters    = 14,
		emitter_mode = 0,
	}
	h = run_smoke_scenario(&g_smoke, &p1, 10, h)

	// Scenario 2: Dual colliding heated plumes deflected through staggered louver baffles
	p2 := SimParams{
		dt           = 0.16,
		alpha_smoke  = 0.15,
		beta_temp    = 1.60,
		eps_vort     = 2.10,
		temp_cool    = 0.12,
		dens_decay   = 0.04,
		sor_omega    = 1.62,
		sor_iters    = 14,
		emitter_mode = 1,
	}
	h = run_smoke_scenario(&g_smoke, &p2, 10, h)

	return h
}
