package main

import "core:math"

g_box: SimBox
g_pos: [N_ATOMS][4]f64
g_pos0: [N_ATOMS][4]f64
g_unwrap: [N_ATOMS][4]f64
g_vel: [N_ATOMS][4]f64
g_force: [N_ATOMS][4]f64
g_rdf: [32]u32

mix64 :: proc "contextless" (x_in: u64) -> u64 {
	x := x_in + 0x9E3779B97F4A7C15
	x = (x ~ (x >> 30)) * 0xBF58476D1CE4E5B9
	x = (x ~ (x >> 27)) * 0x94D049BB133111EB
	return x ~ (x >> 31)
}

fnv1a64 :: proc "contextless" (h, v: u64) -> u64 {
	x := h
	w := v
	for _i := 0; _i < 8; _i += 1 {
		x = (x ~ (w & 0xFF)) * 1099511628211
		w >>= 8
	}
	return x
}

quantize_f64 :: proc "contextless" (x, scale: f64) -> u64 {
	s := x * scale
	r := i64(s + 0.5) if s >= 0.0 else i64(s - 0.5)
	return u64(r)
}

uniform01 :: proc "contextless" (rng: ^u64) -> f64 {
	rng^ = mix64(rng^)
	u := f64(rng^ >> 11) / 9007199254740992.0
	if u < 1.0e-12 {
		u = 1.0e-12
	}
	return u
}

init_argon_fcc :: proc "contextless" (rho: f64, t_target: f64, seed: u64) {
	// 4 x 4 x 8 FCC unit cells * 4 basis atoms = 512 argon atoms
	a := pure_cbrt(4.0 / rho)
	lx := 4.0 * a
	ly := 4.0 * a
	lz := 8.0 * a
	init_cell_grid(&g_box, lx, ly, lz)

	basis := [4][3]f64{
		{0.0, 0.0, 0.0},
		{0.5 * a, 0.5 * a, 0.0},
		{0.5 * a, 0.0, 0.5 * a},
		{0.0, 0.5 * a, 0.5 * a},
	}

	rng := seed
	idx := 0
	for iz := 0; iz < 8; iz += 1 {
		for iy := 0; iy < 4; iy += 1 {
			for ix := 0; ix < 4; ix += 1 {
				for b := 0; b < 4; b += 1 {
					// Tiny lattice jitter breaks exact crystalline degeneracy smoothly
					jx := (uniform01(&rng) - 0.5) * 0.03 * a
					jy := (uniform01(&rng) - 0.5) * 0.03 * a
					jz := (uniform01(&rng) - 0.5) * 0.03 * a
					px := wrap_coord(f64(ix) * a + basis[b][0] + jx, lx, g_box.inv_lx)
					py := wrap_coord(f64(iy) * a + basis[b][1] + jy, ly, g_box.inv_ly)
					pz := wrap_coord(f64(iz) * a + basis[b][2] + jz, lz, g_box.inv_lz)
					g_pos[idx] = {px, py, pz, 0.0}
					g_unwrap[idx] = g_pos[idx]
					idx += 1
				}
			}
		}
	}

	// Maxwell-Boltzmann velocities via Box-Muller, then COM zeroing + temperature rescale
	vx_sum, vy_sum, vz_sum := 0.0, 0.0, 0.0
	for i := 0; i < N_ATOMS; i += 1 {
		u1 := uniform01(&rng)
		u2 := uniform01(&rng)
		u3 := uniform01(&rng)
		u4 := uniform01(&rng)
		r1 := math.sqrt(-2.0 * pure_ln(u1))
		r2 := math.sqrt(-2.0 * pure_ln(u3))
		vx := r1 * pure_cos(6.283185307179586 * u2)
		vy := r1 * pure_cos(6.283185307179586 * u2 - 1.5707963267948966)
		vz := r2 * pure_cos(6.283185307179586 * u4)
		g_vel[i] = {vx, vy, vz, 0.0}
		vx_sum += vx
		vy_sum += vy
		vz_sum += vz
	}
	inv_n := 1.0 / f64(N_ATOMS)
	vx_sum *= inv_n
	vy_sum *= inv_n
	vz_sum *= inv_n
	for i := 0; i < N_ATOMS; i += 1 {
		g_vel[i][0] -= vx_sum
		g_vel[i][1] -= vy_sum
		g_vel[i][2] -= vz_sum
	}

	k_now := compute_kinetic_energy_simd(&g_vel)
	t_now := (2.0 * k_now) / f64(3 * N_ATOMS - 3)
	scale := math.sqrt(t_target / t_now)
	for i := 0; i < N_ATOMS; i += 1 {
		g_vel[i][0] *= scale
		g_vel[i][1] *= scale
		g_vel[i][2] *= scale
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	RHO :: 0.8442
	T_TARGET :: 1.15
	DT :: 0.004

	init_argon_fcc(RHO, T_TARGET * 1.85, 0x4152474F4E5F3531)
	for b := 0; b < len(g_rdf); b += 1 {
		g_rdf[b] = 0
	}

	build_cell_and_verlet_lists(&g_box, &g_pos)
	_, _ = compute_lj_shifted_forces(&g_box, &g_pos, &g_force, g_rdf[:], false)

	nhc := init_nhc(T_TARGET, 0.15)

	// 180 NVT equilibration steps
	for _step := 0; _step < 180; _step += 1 {
		_, _, _, _ = verlet_step_nvt(&g_box, &nhc, &g_pos, &g_unwrap, &g_vel, &g_force, DT, g_rdf[:], false)
	}

	for i := 0; i < N_ATOMS; i += 1 {
		g_pos0[i] = g_unwrap[i]
	}

	// 240 NVT production steps
	sum_t := 0.0
	sum_u := 0.0
	sum_p := 0.0
	h_min := 1.0e300
	h_max := -1.0e300
	vol := g_box.lx * g_box.ly * g_box.lz
	ndof := f64(3 * N_ATOMS - 3)

	PROD_STEPS :: 240
	for step := 0; step < PROD_STEPS; step += 1 {
		rec_rdf := (step & 7) == 0
		u_pot, virial, k_kin, h_cons := verlet_step_nvt(&g_box, &nhc, &g_pos, &g_unwrap, &g_vel, &g_force, DT, g_rdf[:], rec_rdf)
		t_inst := (2.0 * k_kin) / ndof
		p_inst := RHO * t_inst + virial / (3.0 * vol)

		sum_t += t_inst
		sum_u += u_pot / f64(N_ATOMS)
		sum_p += p_inst
		if h_cons < h_min { h_min = h_cons }
		if h_cons > h_max { h_max = h_cons }
	}

	mean_t := sum_t / f64(PROD_STEPS)
	mean_u := sum_u / f64(PROD_STEPS)
	mean_p := sum_p / f64(PROD_STEPS)
	h_drift := math.abs(h_max - h_min)

	// Sanity checks: NVT temperature holds near T_TARGET and conserved Hamiltonian drift stays small
	if math.abs(mean_t - T_TARGET) > 0.15 || h_drift > 2.0 {
		return 0xDEAD0001
	}

	msd := 0.0
	for i := 0; i < N_ATOMS; i += 1 {
		dx := g_unwrap[i][0] - g_pos0[i][0]
		dy := g_unwrap[i][1] - g_pos0[i][1]
		dz := g_unwrap[i][2] - g_pos0[i][2]
		msd += dx * dx + dy * dy + dz * dz
	}
	msd /= f64(N_ATOMS)

	h: u64 = 14695981039346656037
	h = fnv1a64(h, u64(g_box.rebuilds))
	h = fnv1a64(h, quantize_f64(mean_t, 1.0e7))
	h = fnv1a64(h, quantize_f64(mean_u, 1.0e7))
	h = fnv1a64(h, quantize_f64(mean_p, 1.0e6))
	h = fnv1a64(h, quantize_f64(h_drift, 1.0e6))
	h = fnv1a64(h, quantize_f64(msd, 1.0e7))
	for b := 0; b < len(g_rdf); b += 1 {
		h = fnv1a64(h, u64(g_rdf[b]))
	}
	for i := 0; i < N_ATOMS; i += 8 {
		h = fnv1a64(h, quantize_f64(g_pos[i][0], 1.0e6))
		h = fnv1a64(h, quantize_f64(g_pos[i][1], 1.0e6))
		h = fnv1a64(h, quantize_f64(g_pos[i][2], 1.0e6))
	}
	return h
}
