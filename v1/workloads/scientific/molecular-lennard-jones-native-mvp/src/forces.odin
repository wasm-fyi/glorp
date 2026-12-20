package main

import "core:math"
import "core:simd"

F64x2 :: #simd[2]f64

// Shifted-force Lennard-Jones 12-6 potential constants at r_c = 2.5 sigma:
// V_lj(r) = 4*(r^-12 - r^-6), dV/dr = -24*(2*r^-13 - r^-7)
// V_sf(r) = V_lj(r) - V_lj(r_c) - (r - r_c) * V_lj'(r_c)
compute_lj_shifted_forces :: proc "contextless" (
	box: ^SimBox,
	pos: ^[N_ATOMS][4]f64,
	force: ^[N_ATOMS][4]f64,
	rdf_bins: []u32,
	record_rdf: bool,
) -> (u_pot: f64, virial: f64) {
	inv_rc2 :: 1.0 / (RCUT * RCUT)
	inv_rc6 :: inv_rc2 * inv_rc2 * inv_rc2
	v_rc :: 4.0 * inv_rc6 * (inv_rc6 - 1.0)
	dv_rc :: -24.0 * inv_rc6 * (2.0 * inv_rc6 - 1.0) / RCUT

	for i := 0; i < N_ATOMS; i += 1 {
		force[i] = {0.0, 0.0, 0.0, 0.0}
	}

	u_sum := 0.0
	w_sum := 0.0
	lx := box.lx
	ly := box.ly
	lz := box.lz
	inv_lx := box.inv_lx
	inv_ly := box.inv_ly
	inv_lz := box.inv_lz

	n_rdf := len(rdf_bins)
	dr_inv := f64(n_rdf) / 3.0

	for i := 0; i < N_ATOMS; i += 1 {
		pix := pos[i][0]
		piy := pos[i][1]
		piz := pos[i][2]
		fix := 0.0
		fiy := 0.0
		fiz := 0.0

		base := i * MAX_NB_PER_ATOM
		cnt := int(box.nb_count[i])
		for k := 0; k < cnt; k += 1 {
			j := int(box.nb_list[base + k])
			dx := pix - pos[j][0]
			dy := piy - pos[j][1]
			dz := piz - pos[j][2]

			dx -= lx * math.round(dx * inv_lx)
			dy -= ly * math.round(dy * inv_ly)
			dz -= lz * math.round(dz * inv_lz)

			r2 := dx * dx + dy * dy + dz * dz
			if record_rdf && r2 < 9.0 {
				r := math.sqrt(r2)
				b := int(r * dr_inv)
				if b >= 0 && b < n_rdf {
					rdf_bins[b] += 1
				}
			}

			if r2 < RCUT2 {
				r := math.sqrt(r2)
				inv_r2 := 1.0 / r2
				inv_r6 := inv_r2 * inv_r2 * inv_r2
				// Unshifted LJ force factor (F_vec = f_over_r * dr)
				f_lj_over_r := 24.0 * inv_r6 * (2.0 * inv_r6 - 1.0) * inv_r2
				// Shifted-force correction: -(dV/dr(rc)) / r
				f_over_r := f_lj_over_r + dv_rc / r

				fx := f_over_r * dx
				fy := f_over_r * dy
				fz := f_over_r * dz

				fix += fx
				fiy += fy
				fiz += fz
				force[j][0] -= fx
				force[j][1] -= fy
				force[j][2] -= fz

				u_pair := 4.0 * inv_r6 * (inv_r6 - 1.0) - v_rc - (r - RCUT) * dv_rc
				u_sum += u_pair
				w_sum += f_over_r * r2
			}
		}

		force[i][0] += fix
		force[i][1] += fiy
		force[i][2] += fiz
	}

	return u_sum, w_sum
}

// SIMD128 kinetic energy reduction: K = 0.5 * sum_i (vx^2 + vy^2 + vz^2).
compute_kinetic_energy_simd :: proc "contextless" (vel: ^[N_ATOMS][4]f64) -> f64 {
	acc := F64x2{0.0, 0.0}
	for i := 0; i < N_ATOMS; i += 1 {
		v01 := F64x2{vel[i][0], vel[i][1]}
		v23 := F64x2{vel[i][2], 0.0}
		acc += v01 * v01 + v23 * v23
	}
	arr := simd.to_array(acc)
	return 0.5 * (arr[0] + arr[1])
}
