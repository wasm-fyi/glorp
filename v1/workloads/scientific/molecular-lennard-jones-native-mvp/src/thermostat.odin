package main

import "core:simd"

// Two-stage Martyna-Tuckerman-Tobias-Klein (MTTK) Nose-Hoover Chain thermostat
// for canonical NVT sampling at target reduced temperature T_target.
NoseHooverChain :: struct {
	t_target: f64,
	ndof:     f64,
	q1, q2:   f64,
	xi1, xi2: f64,
	v1, v2:   f64,
}

init_nhc :: proc "contextless" (t_target: f64, tau: f64) -> NoseHooverChain {
	ndof := f64(3 * N_ATOMS - 3)
	q1 := ndof * t_target * tau * tau
	q2 := t_target * tau * tau
	return NoseHooverChain{
		t_target = t_target,
		ndof = ndof,
		q1 = q1,
		q2 = q2,
		xi1 = 0.0,
		xi2 = 0.0,
		v1 = 0.0,
		v2 = 0.0,
	}
}

nhc_half_step :: proc "contextless" (nhc: ^NoseHooverChain, vel: ^[N_ATOMS][4]f64, dt_half: f64) {
	// 2-step symmetric Strang-split integration of the 2-thermostat Nosé-Hoover chain
	k2 := compute_kinetic_energy_simd(vel) * 2.0
	sub_dt := dt_half * 0.5
	h := sub_dt * 0.5
	h_half := h * 0.5

	for _sub := 0; _sub < 2; _sub += 1 {
		// First half-step exp(L_NHC_bar * (sub_dt / 2))
		g2 := (nhc.q1 * nhc.v1 * nhc.v1 - nhc.t_target) / nhc.q2
		nhc.v2 += g2 * h_half
		nhc.v1 *= pure_exp(-nhc.v2 * h_half)
		g1 := (k2 - nhc.ndof * nhc.t_target) / nhc.q1
		nhc.v1 += g1 * h
		nhc.v1 *= pure_exp(-nhc.v2 * h_half)
		g2 = (nhc.q1 * nhc.v1 * nhc.v1 - nhc.t_target) / nhc.q2
		nhc.v2 += g2 * h_half

		// Middle step exp(L_scale * sub_dt)
		nhc.xi1 += nhc.v1 * sub_dt
		nhc.xi2 += nhc.v2 * sub_dt

		scale := pure_exp(-nhc.v1 * sub_dt)
		vs := F64x2{scale, scale}
		for i := 0; i < N_ATOMS; i += 1 {
			v01 := F64x2{vel[i][0], vel[i][1]} * vs
			v23 := F64x2{vel[i][2], 0.0} * vs
			a01 := simd.to_array(v01)
			vel[i][0] = a01[0]
			vel[i][1] = a01[1]
			vel[i][2] = simd.extract(v23, 0)
		}
		k2 *= scale * scale

		// Second half-step exp(L_NHC_bar * (sub_dt / 2))
		g2 = (nhc.q1 * nhc.v1 * nhc.v1 - nhc.t_target) / nhc.q2
		nhc.v2 += g2 * h_half
		nhc.v1 *= pure_exp(-nhc.v2 * h_half)
		g1 = (k2 - nhc.ndof * nhc.t_target) / nhc.q1
		nhc.v1 += g1 * h
		nhc.v1 *= pure_exp(-nhc.v2 * h_half)
		g2 = (nhc.q1 * nhc.v1 * nhc.v1 - nhc.t_target) / nhc.q2
		nhc.v2 += g2 * h_half
	}
}

nhc_thermostat_energy :: proc "contextless" (nhc: ^NoseHooverChain) -> f64 {
	return 0.5 * nhc.q1 * nhc.v1 * nhc.v1 + 0.5 * nhc.q2 * nhc.v2 * nhc.v2 +
		nhc.ndof * nhc.t_target * nhc.xi1 + nhc.t_target * nhc.xi2
}

verlet_step_nvt :: proc "contextless" (
	box: ^SimBox,
	nhc: ^NoseHooverChain,
	pos: ^[N_ATOMS][4]f64,
	unwrap: ^[N_ATOMS][4]f64,
	vel: ^[N_ATOMS][4]f64,
	force: ^[N_ATOMS][4]f64,
	dt: f64,
	rdf_bins: []u32,
	record_rdf: bool,
) -> (u_pot: f64, virial: f64, k_kin: f64, h_cons: f64) {
	dt_half := 0.5 * dt
	nhc_half_step(nhc, vel, dt_half)

	vh := F64x2{dt_half, dt_half}
	vd := F64x2{dt, dt}
	for i := 0; i < N_ATOMS; i += 1 {
		v01 := F64x2{vel[i][0], vel[i][1]} + vh * F64x2{force[i][0], force[i][1]}
		v2 := vel[i][2] + dt_half * force[i][2]
		av := simd.to_array(v01)
		vel[i][0] = av[0]
		vel[i][1] = av[1]
		vel[i][2] = v2

		dp01 := vd * v01
		dp2 := dt * v2
		p01 := F64x2{pos[i][0], pos[i][1]} + dp01
		p2 := pos[i][2] + dp2
		pos[i][0] = wrap_coord(simd.extract(p01, 0), box.lx, box.inv_lx)
		pos[i][1] = wrap_coord(simd.extract(p01, 1), box.ly, box.inv_ly)
		pos[i][2] = wrap_coord(p2, box.lz, box.inv_lz)

		u01 := F64x2{unwrap[i][0], unwrap[i][1]} + dp01
		au := simd.to_array(u01)
		unwrap[i][0] = au[0]
		unwrap[i][1] = au[1]
		unwrap[i][2] += dp2
	}

	if needs_verlet_rebuild(box, pos) {
		build_cell_and_verlet_lists(box, pos)
	}

	u_pot, virial = compute_lj_shifted_forces(box, pos, force, rdf_bins, record_rdf)

	for i := 0; i < N_ATOMS; i += 1 {
		v01 := F64x2{vel[i][0], vel[i][1]} + vh * F64x2{force[i][0], force[i][1]}
		v2 := vel[i][2] + dt_half * force[i][2]
		av := simd.to_array(v01)
		vel[i][0] = av[0]
		vel[i][1] = av[1]
		vel[i][2] = v2
	}

	nhc_half_step(nhc, vel, dt_half)
	k_kin = compute_kinetic_energy_simd(vel)
	h_cons = k_kin + u_pot + nhc_thermostat_energy(nhc)
	return u_pot, virial, k_kin, h_cons
}
