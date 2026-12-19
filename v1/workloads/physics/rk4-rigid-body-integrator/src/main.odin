package main

mix64 :: proc "contextless" (h_in, x: u64) -> u64 {
	h := h_in ~ x
	h *= 0x100000001b3
	h ~= (h >> 33)
	h *= 0xff51afd7ed558ccd
	return h ~ (h >> 33)
}

quantize_f64 :: proc "contextless" (v, scale: f64) -> u64 {
	s := v * scale
	if s > 9.0e15 do s = 9.0e15
	if s < -9.0e15 do s = -9.0e15
	q := i64(s >= 0.0 ? s + 0.5 : s - 0.5)
	return u64(q)
}

verify_dzhanibekov_and_orbit :: proc "contextless" () -> bool {
	// 1. Free-flight Dzhanibekov intermediate-axis flip test:
	// Asymmetric top with I = (1.2, 2.8, 5.0), spinning primarily about intermediate Y-axis
	p_free := RigidBodyParams{
		mass = 4.0,
		inv_mass = 0.25,
		inertia_body = [3]f64{1.2, 2.8, 5.0},
		inv_inertia_body = [3]f64{1.0 / 1.2, 1.0 / 2.8, 1.0 / 5.0},
		mu_gravity = 0.0,
		torque_bias = [3]f64{0.0, 0.0, 0.0},
	}

	st := RigidState13{
		v = [13]f64{
			0.0, 0.0, 0.0,
			1.0, 0.0, 0.0, 0.0,
			0.0, 0.0, 0.0,
			0.22, 2.8 * 3.0, 0.15, // L close to intermediate axis Y -> Dzhanibekov flip
		},
	}

	_, trot0, l0, _ := compute_invariants(&st, &p_free, .FREE_FLIGHT)
	min_wy: f64 = 1.0e9
	max_wy: f64 = -1.0e9
	dt := 0.005
	for step := 0; step < 2400; step += 1 {
		rk4_step(&st, &p_free, f64(step) * dt, dt, .FREE_FLIGHT)
		om := compute_omega(&st, &p_free)
		// Body-frame omega_y via R^T * omega
		q := [4]f64{st.v[3], st.v[4], st.v[5], st.v[6]}
		R := quat_to_mat3(q)
		wy_body := R[1] * om[0] + R[4] * om[1] + R[7] * om[2]
		if wy_body < min_wy do min_wy = wy_body
		if wy_body > max_wy do max_wy = wy_body
	}
	_, trot1, l1, qn1 := compute_invariants(&st, &p_free, .FREE_FLIGHT)
	if abs_f64(trot1 - trot0) > 1e-7 || abs_f64(l1 - l0) > 1e-9 || abs_f64(qn1 - 1.0) > 1e-12 {
		return false
	}
	// Must undergo full intermediate-axis Dzhanibekov inversion (from +3 to -3)
	if min_wy > -2.5 || max_wy < 2.5 {
		return false
	}

	// 2. Conservative Keplerian orbit check (spherical inertia -> exact central potential)
	p_orb := make_box_params(12.0, 1.2, 1.2, 1.2, 40.0, [3]f64{0.0, 0.0, 0.0})
	// Circular orbit at r = 4.0, v = sqrt(40 / 4) = sqrt(10)
	v_circ := sqrt_f64(40.0 / 4.0)
	st_orb := RigidState13{
		v = [13]f64{
			4.0, 0.0, 0.0,
			1.0, 0.0, 0.0, 0.0,
			0.0, 12.0 * v_circ, 0.0,
			0.4, 0.6, 1.2,
		},
	}
	eo0, _, _, _ := compute_invariants(&st_orb, &p_orb, .ORBITAL_GRAV_GRADIENT)
	for step := 0; step < 1200; step += 1 {
		rk4_step(&st_orb, &p_orb, f64(step) * 0.005, 0.005, .ORBITAL_GRAV_GRADIENT)
	}
	eo1, _, _, qno1 := compute_invariants(&st_orb, &p_orb, .ORBITAL_GRAV_GRADIENT)
	if abs_f64(eo1 - eo0) > 1e-7 || abs_f64(qno1 - 1.0) > 1e-12 {
		return false
	}

	return true
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	if !verify_dzhanibekov_and_orbit() {
		return 0xDEAD000800000001
	}

	checksum: u64 = 0xcbf29ce484222325

	// Ensemble of 6 rigid bodies: 3 free-flight asymmetric tops + 3 orbital spacecraft
	for b := 0; b < 6; b += 1 {
		bf := f64(b)
		is_orbital := b >= 3
		mode: ForceMode = is_orbital ? .ORBITAL_GRAV_GRADIENT : .FREE_FLIGHT
		bias := is_orbital ? [3]f64{0.02 * bf, -0.015 * bf, 0.01 * bf} : [3]f64{0.0, 0.0, 0.0}
		params := make_box_params(
			6.0 + 2.5 * bf,
			0.6 + 0.2 * bf,
			1.1 + 0.15 * bf,
			1.7 + 0.25 * bf,
			36.0 + 4.0 * bf,
			bias,
		)

		st: RigidState13
		if is_orbital {
			r0 := 3.5 + 0.6 * f64(b - 3)
			v0 := sqrt_f64(params.mu_gravity / r0) * (0.92 + 0.05 * f64(b - 3))
			st.v = [13]f64{
				r0, 0.0, 0.25 * f64(b - 3),
				1.0, 0.1 * f64(b - 3), -0.05, 0.08,
				0.0, params.mass * v0, 0.12 * params.mass,
				0.5 + 0.3 * bf, 1.2 - 0.2 * bf, 0.8 + 0.25 * bf,
			}
		} else {
			st.v = [13]f64{
				0.2 * bf, -0.3 * bf, 0.1 * bf,
				1.0, 0.05 * bf, 0.1, -0.04,
				1.2 * bf, -0.8 * bf, 0.5 * bf,
				0.15 + 0.4 * bf, 4.5 + 0.8 * bf, 0.25 + 0.3 * bf,
			}
		}
		qn := quat_norm([4]f64{st.v[3], st.v[4], st.v[5], st.v[6]})
		st.v[3] = qn[0]
		st.v[4] = qn[1]
		st.v[5] = qn[2]
		st.v[6] = qn[3]

		dt := 0.005
		for step := 0; step < 900; step += 1 {
			rk4_step(&st, &params, f64(step) * dt, dt, mode)
			if (step & 15) == 0 {
				for idx := 0; idx < 13; idx += 1 {
					checksum = mix64(checksum, quantize_f64(st.v[idx], 1e6))
				}
				om := compute_omega(&st, &params)
				checksum = mix64(checksum, quantize_f64(om[0], 1e6))
				checksum = mix64(checksum, quantize_f64(om[1], 1e6))
				checksum = mix64(checksum, quantize_f64(om[2], 1e6))
			}
		}

		e_fin, trot_fin, l_fin, qn_fin := compute_invariants(&st, &params, mode)
		checksum = mix64(checksum, quantize_f64(e_fin, 1e6))
		checksum = mix64(checksum, quantize_f64(trot_fin, 1e6))
		checksum = mix64(checksum, quantize_f64(l_fin, 1e6))
		checksum = mix64(checksum, quantize_f64(qn_fin, 1e9))
	}

	return checksum
}
