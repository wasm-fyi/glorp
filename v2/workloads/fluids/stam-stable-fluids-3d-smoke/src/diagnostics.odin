package main

import "core:simd"

PlumeDiagnostics :: struct {
	total_smoke:     f32,
	total_thermal:   f32,
	com_height_y:    f32,
	max_v_up:        f32,
	kinetic_energy:  f32,
	enstrophy:       f32,
	rms_divergence:  f32,
	active_plume_cells: i32,
}

// Compute global physical smoke plume telemetry and post-projection incompressibility error
compute_plume_diagnostics :: proc "contextless" (g: ^SmokeGrid) -> PlumeDiagnostics {
	interpolate_vel_to_centers_simd(g)
	compute_divergence_simd(g)

	d: PlumeDiagnostics
	smoke_y_sum: f32 = 0.0
	div2_sum: f32 = 0.0
	fluid_cells: i32 = 0

	for z: i32 = 0; z < NZ; z += 1 {
		for y: i32 = 0; y < NY; y += 1 {
			row := cell_idx(0, y, z)
			fy := f32(y) + 0.5
			for x: i32 = 0; x < NX; x += 1 {
				idx := row + x
				if g.solid[idx] != 0 {
					continue
				}
				fluid_cells += 1
				rho := g.density[idx]
				tmp := g.temp[idx]
				d.total_smoke += rho
				d.total_thermal += tmp
				smoke_y_sum += rho * fy
				if rho > 0.05 {
					d.active_plume_cells += 1
				}

				u := g.uc[idx]
				v := g.vc[idx]
				w := g.wc[idx]
				if v > d.max_v_up {
					d.max_v_up = v
				}
				d.kinetic_energy += 0.5 * (u*u + v*v + w*w)

				ox := g.curl_x[idx]
				oy := g.curl_y[idx]
				oz := g.curl_z[idx]
				d.enstrophy += 0.5 * (ox*ox + oy*oy + oz*oz)

				dv := g.divergence[idx]
				div2_sum += dv * dv
			}
		}
	}

	if d.total_smoke > 1e-5 {
		d.com_height_y = smoke_y_sum / d.total_smoke
	}
	if fluid_cells > 0 {
		d.rms_divergence = sqrt_f32(div2_sum / f32(fluid_cells))
	}
	return d
}

// Known-Answer Tests:
// 1. Verify SIMD trilinear sampler reproduces an exact affine 3D linear field
// 2. Verify Red-Black SOR pressure projection reduces RMS divergence by >90%
run_smoke_kat :: proc "contextless" (g: ^SmokeGrid) -> u64 {
	reset_grid(g)

	// KAT 1: Affine field f(x,y,z) = 1.25 + 0.5*x - 0.25*y + 0.75*z
	for z: i32 = 0; z < NZ; z += 1 {
		for y: i32 = 0; y < NY; y += 1 {
			for x: i32 = 0; x < NX; x += 1 {
				g.density[cell_idx(x, y, z)] = 1.25 + 0.5*f32(x) - 0.25*f32(y) + 0.75*f32(z)
			}
		}
	}
	px := F32x4{3.25, 7.50, 12.75, 18.125}
	py := F32x4{4.50, 10.25, 19.75, 25.50}
	pz := F32x4{2.75, 8.125, 14.50, 20.25}
	val, _, _ := sample_trilinear_4(g.density[:], px, py, pz)
	expected := F32x4{1.25, 1.25, 1.25, 1.25} + F32x4{0.5, 0.5, 0.5, 0.5}*px - F32x4{0.25, 0.25, 0.25, 0.25}*py + F32x4{0.75, 0.75, 0.75, 0.75}*pz
	va := simd.to_array(val - expected)
	for i in 0..<4 {
		if abs_f32(va[i]) > 1e-4 {
			return 0xDEAD1001
		}
	}

	// KAT 2: Synthetic divergent jet -> verify Red-Black SOR projection crushes divergence
	reset_grid(g)
	for z: i32 = 8; z <= 15; z += 1 {
		for y: i32 = 6; y <= 14; y += 1 {
			for x: i32 = 8; x <= 15; x += 1 {
				g.v[v_idx(x, y, z)] = 2.0
				g.u[u_idx(x, y, z)] = 0.5 * f32(x - 11)
			}
		}
	}
	enforce_solid_bc(g)
	compute_divergence_simd(g)
	div_before: f32 = 0.0
	for i: i32 = 0; i < NCELLS; i += 1 {
		div_before += g.divergence[i] * g.divergence[i]
	}
	project_incompressible_rb_sor(g, 1.65, 28)
	compute_divergence_simd(g)
	div_after: f32 = 0.0
	for i: i32 = 0; i < NCELLS; i += 1 {
		div_after += g.divergence[i] * g.divergence[i]
	}
	if div_before <= 1.0 || div_after > div_before * 0.05 {
		return 0xDEAD1002
	}

	return 0
}
