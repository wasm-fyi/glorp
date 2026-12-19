package main

import "core:simd"

SimParams :: struct {
	dt:          f32,
	alpha_smoke: f32, // heavy-smoke downward weight coefficient
	beta_temp:   f32, // thermal upward Boussinesq buoyancy coefficient
	eps_vort:    f32, // vorticity confinement strength
	temp_cool:   f32, // radiative cooling decay rate
	dens_decay:  f32, // ambient smoke dissipation rate
	sor_omega:   f32, // Red-Black SOR over-relaxation parameter
	sor_iters:   i32, // Red-Black pressure solver iterations
	emitter_mode: i32,
}

// Inject heated smoke plume & swirling jet momentum at the bottom nozzle(s)
inject_plume_sources :: proc "contextless" (g: ^SmokeGrid, p: ^SimParams, step: i32) {
	// Deterministic time-varying swirl phase using polynomial waves (no trig imports needed)
	phase := f32((step * 7) & 15) * 0.125 - 1.0
	swirl := 0.35 * phase

	for z: i32 = 2; z < NZ - 2; z += 1 {
		for y: i32 = 1; y <= 4; y += 1 {
			for x: i32 = 2; x < NX - 2; x += 1 {
				idx := cell_idx(x, y, z)
				if g.solid[idx] != 0 {
					continue
				}

				if p.emitter_mode == 0 {
					// Central heated circular burner nozzle at (11.5, 2.0, 11.5)
					dx := f32(x) - 11.5
					dz := f32(z) - 11.5
					r2 := dx*dx + dz*dz
					if r2 <= 10.5 && y <= 3 {
						falloff := 1.0 - r2 / 11.0
						g.density[idx] = clamp_f32(g.density[idx] + 1.35 * falloff * p.dt, 0.0, 2.5)
						g.temp[idx]    = clamp_f32(g.temp[idx] + 2.40 * falloff * p.dt, 0.0, 4.0)

						// Upward jet injection on staggered v-face + slight cross-swirl
						vi := v_idx(x, y + 1, z)
						g.v[vi] += (3.8 * falloff) * p.dt
						ui := u_idx(x, y, z)
						wi := w_idx(x, y, z)
						g.u[ui] += (-dz * 0.25 + swirl) * falloff * p.dt
						g.w[wi] += (dx * 0.25 - 0.5 * swirl) * falloff * p.dt
					}
				} else {
					// Dual colliding heated plumes at (7.5, 2, 11.5) and (15.5, 2, 11.5)
					dx1 := f32(x) - 7.5
					dx2 := f32(x) - 15.5
					dz := f32(z) - 11.5
					r2_1 := dx1*dx1 + dz*dz
					r2_2 := dx2*dx2 + dz*dz
					if y <= 3 {
						if r2_1 <= 7.5 {
							f1 := 1.0 - r2_1 / 8.0
							g.density[idx] = clamp_f32(g.density[idx] + 1.5 * f1 * p.dt, 0.0, 2.5)
							g.temp[idx]    = clamp_f32(g.temp[idx] + 2.6 * f1 * p.dt, 0.0, 4.0)
							g.v[v_idx(x, y + 1, z)] += 3.5 * f1 * p.dt
							g.u[u_idx(x + 1, y, z)] += 1.4 * f1 * p.dt
						}
						if r2_2 <= 7.5 {
							f2 := 1.0 - r2_2 / 8.0
							g.density[idx] = clamp_f32(g.density[idx] + 1.4 * f2 * p.dt, 0.0, 2.5)
							g.temp[idx]    = clamp_f32(g.temp[idx] + 2.2 * f2 * p.dt, 0.0, 4.0)
							g.v[v_idx(x, y + 1, z)] += 3.2 * f2 * p.dt
							g.u[u_idx(x, y, z)] -= 1.3 * f2 * p.dt
						}
					}
				}
			}
		}
	}
}

// Apply Boussinesq thermal buoyancy to staggered v-faces in 4-wide SIMD:
// dv/dt = -alpha * rho_avg + beta * T_avg
apply_buoyancy_simd :: proc "contextless" (g: ^SmokeGrid, p: ^SimParams) {
	v_half  := F32x4{0.5, 0.5, 0.5, 0.5}
	v_alpha := F32x4{p.alpha_smoke * p.dt, p.alpha_smoke * p.dt, p.alpha_smoke * p.dt, p.alpha_smoke * p.dt}
	v_beta  := F32x4{p.beta_temp * p.dt, p.beta_temp * p.dt, p.beta_temp * p.dt, p.beta_temp * p.dt}

	for z: i32 = 0; z < NZ; z += 1 {
		for y: i32 = 1; y < NY; y += 1 {
			c_lo_base := cell_idx(0, y - 1, z)
			c_hi_base := cell_idx(0, y, z)
			v_base    := v_idx(0, y, z)
			for x: i32 = 0; x < NX; x += 4 {
				d_avg := (load_f4(g.density[:], c_lo_base + x) + load_f4(g.density[:], c_hi_base + x)) * v_half
				t_avg := (load_f4(g.temp[:], c_lo_base + x) + load_f4(g.temp[:], c_hi_base + x)) * v_half
				v_cur := load_f4(g.v[:], v_base + x)
				v_new := v_cur + (v_beta * t_avg - v_alpha * d_avg)
				store_f4(g.v[:], v_base + x, v_new)
			}
		}
	}
}

// Apply radiative thermal cooling & ambient smoke dissipation in 4-wide SIMD
apply_dissipation_simd :: proc "contextless" (g: ^SmokeGrid, p: ^SimParams) {
	d_keep := clamp_f32(1.0 - p.dens_decay * p.dt, 0.5, 1.0)
	t_keep := clamp_f32(1.0 - p.temp_cool * p.dt, 0.5, 1.0)
	v_dk := F32x4{d_keep, d_keep, d_keep, d_keep}
	v_tk := F32x4{t_keep, t_keep, t_keep, t_keep}

	for i: i32 = 0; i < NCELLS; i += 4 {
		store_f4(g.density[:], i, load_f4(g.density[:], i) * v_dk)
		store_f4(g.temp[:], i, load_f4(g.temp[:], i) * v_tk)
	}
}
