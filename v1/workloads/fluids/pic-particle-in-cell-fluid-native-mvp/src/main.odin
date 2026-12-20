package main

import "core:simd"

g_grid: MacGrid
g_ps: ParticleSystem

fnv1a64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

verify_kat :: proc "contextless" () -> u64 {
	// 1. Quadratic B-spline partition of unity check across fractional offsets
	for k in 0 ..< 16 {
		coord := 10.0 + f32(k) * 0.0625
		_, w := bspline_weights_simd(coord)
		sum := simd.reduce_add_ordered(w)
		err := sum - 1.0
		if err < -1e-5 || err > 1e-5 {
			return 0xDEAD0001
		}
	}

	// 2. Verify projection removes divergence in an interior fluid block
	grid_init(&g_grid, false)
	g_ps.count = 0
	for y in 4 ..< 16 {
		for x in 4 ..< 16 {
			for sy in 0 ..< 2 {
				for sx in 0 ..< 2 {
					if g_ps.count < MAX_PARTICLES {
						idx := g_ps.count
						g_ps.px[idx] = f32(x) + 0.25 + f32(sx) * 0.5
						g_ps.py[idx] = f32(y) + 0.25 + f32(sy) * 0.5
						g_ps.vx[idx] = 2.5 * (f32(x) - 10.0) * 0.1
						g_ps.vy[idx] = -1.8
						g_ps.count += 1
					}
				}
			}
		}
	}
	particles_to_grid(&g_ps, &g_grid)
	div_before := grid_compute_divergence(&g_grid, 1.0)
	grid_project_pressure(&g_grid, 1.0, 0.02, 24)
	div_after := grid_compute_divergence(&g_grid, 1.0)
	if !(div_before > 0.01 && div_after < div_before * 0.25) {
		return 0xDEAD0002
	}
	return 0
}

run_pouring_scenario :: proc "contextless" (
	viscosity: f32,
	flip_blend: f32,
	has_step: bool,
	steps: int,
	inject_per_step: int,
) -> u64 {
	grid_init(&g_grid, has_step)
	g_ps.count = 0

	// Seed an initial shallow pool at the bottom
	for y in 2 ..< 6 {
		for x in 6 ..< 42 {
			if g_ps.count < MAX_PARTICLES {
				idx := g_ps.count
				g_ps.px[idx] = f32(x) + 0.5
				g_ps.py[idx] = f32(y) + 0.5
				g_ps.vx[idx] = 0.0
				g_ps.vy[idx] = 0.0
				g_ps.count += 1
			}
		}
	}

	dt: f32 = 0.035
	dx: f32 = 1.0
	grav: f32 = -9.81
	alpha := viscosity * dt / (dx * dx)

	h: u64 = 14695981039346656037
	for step in 0 ..< steps {
		// Pour viscous stream from top nozzle
		if g_ps.count + inject_per_step <= MAX_PARTICLES {
			for k in 0 ..< inject_per_step {
				idx := g_ps.count
				g_ps.px[idx] = 21.5 + f32(k % 5) * 0.6 + f32((step + k) & 1) * 0.15
				g_ps.py[idx] = 43.0 - f32(k / 5) * 0.55
				g_ps.vx[idx] = 0.4 * f32(((step % 7) - 3))
				g_ps.vy[idx] = -3.2
				g_ps.count += 1
			}
		}

		particles_to_grid(&g_ps, &g_grid)
		grid_apply_gravity(&g_grid, grav * dt)
		grid_enforce_bc(&g_grid)
		grid_diffuse_viscosity(&g_grid, alpha, 4)
		grid_project_pressure(&g_grid, dx, dt, 14)
		grid_to_particles_and_advect(&g_ps, &g_grid, dt, flip_blend, has_step)

		// Sample per-step diagnostic into hash using signed cell-type sign extension
		cx := clamp_int(int(g_ps.px[step % g_ps.count]), 0, NX - 1)
		cy := clamp_int(int(g_ps.py[step % g_ps.count]), 0, NY - 1)
		ct_sext := i64(g_grid.ctype[cy * NX + cx]) // exercises Wasm sign-extension
		h = fnv1a64(h, u64(ct_sext))
	}

	// Hash final particle state and MAC grid fields
	for p in 0 ..< g_ps.count {
		qx := i64(i32(g_ps.px[p] * 1024.0))
		qy := i64(i32(g_ps.py[p] * 1024.0))
		qu := i64(i32(g_ps.vx[p] * 1024.0))
		qv := i64(i32(g_ps.vy[p] * 1024.0))
		h = fnv1a64(h, u64(qx ~ (qy << 16)))
		h = fnv1a64(h, u64(qu ~ (qv << 16)))
	}
	for i in 0 ..< NCELLS {
		qp := i64(i16(clamp_f32(g_grid.p[i] * 64.0, -32000.0, 32000.0)))
		h = fnv1a64(h, u64(qp))
	}
	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	err := verify_kat()
	if err != 0 { return err }

	// Scenario 1: Viscous honey pouring onto stepped obstacle (PIC-dominant)
	h1 := run_pouring_scenario(0.85, 0.25, true, 48, 12)
	// Scenario 2: Low-viscosity water pouring into tank (FLIP/PIC hybrid)
	h2 := run_pouring_scenario(0.04, 0.85, false, 48, 12)

	h := fnv1a64(14695981039346656037, h1)
	h = fnv1a64(h, h2)
	return h
}
