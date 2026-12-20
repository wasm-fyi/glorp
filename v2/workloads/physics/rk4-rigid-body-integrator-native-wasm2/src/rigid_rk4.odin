package main

// 13-scalar rigid body state vector:
//   [0..2]:  position x (r)
//   [3..6]:  orientation unit quaternion q = (w, x, y, z)
//   [7..9]:  linear momentum P = m * v
//   [10..12]: angular momentum L = I_world * omega
RigidState13 :: struct {
	v: [13]f64,
}

ForceMode :: enum i32 {
	FREE_FLIGHT = 0,
	ORBITAL_GRAV_GRADIENT = 1,
}

RigidBodyParams :: struct {
	mass:             f64,
	inv_mass:         f64,
	inertia_body:     [3]f64,
	inv_inertia_body: [3]f64,
	mu_gravity:       f64,
	torque_bias:      [3]f64,
}

make_box_params :: proc "contextless" (mass, lx, ly, lz, mu_grav: f64, torque_bias: [3]f64) -> RigidBodyParams {
	ix := (mass / 12.0) * (ly * ly + lz * lz)
	iy := (mass / 12.0) * (lx * lx + lz * lz)
	iz := (mass / 12.0) * (lx * lx + ly * ly)
	return RigidBodyParams{
		mass = mass,
		inv_mass = 1.0 / mass,
		inertia_body = [3]f64{ix, iy, iz},
		inv_inertia_body = [3]f64{1.0 / ix, 1.0 / iy, 1.0 / iz},
		mu_gravity = mu_grav,
		torque_bias = torque_bias,
	}
}

compute_omega :: proc "contextless" (s: ^RigidState13, p: ^RigidBodyParams) -> [3]f64 {
	q := quat_norm([4]f64{s.v[3], s.v[4], s.v[5], s.v[6]})
	R := quat_to_mat3(q)
	L := [3]f64{s.v[10], s.v[11], s.v[12]}
	return world_diag_mul(R, p.inv_inertia_body, L)
}

eval_state_deriv :: proc "contextless" (s: ^RigidState13, p: ^RigidBodyParams, t: f64, mode: ForceMode) -> [13]f64 {
	pos := [3]f64{s.v[0], s.v[1], s.v[2]}
	q := quat_norm([4]f64{s.v[3], s.v[4], s.v[5], s.v[6]})
	P := [3]f64{s.v[7], s.v[8], s.v[9]}
	L := [3]f64{s.v[10], s.v[11], s.v[12]}

	vel := [3]f64{P[0] * p.inv_mass, P[1] * p.inv_mass, P[2] * p.inv_mass}
	R := quat_to_mat3(q)
	omega := world_diag_mul(R, p.inv_inertia_body, L)

	// q_dot = 0.5 * (0, omega) * q
	wq := [4]f64{0.0, omega[0], omega[1], omega[2]}
	dq := quat_mul(wq, q)

	force := [3]f64{0.0, 0.0, 0.0}
	torque := [3]f64{0.0, 0.0, 0.0}

	if mode == .ORBITAL_GRAV_GRADIENT {
		r2 := vec3_dot(pos, pos)
		r := sqrt_f64(r2)
		if r > 1e-6 {
			r3 := r2 * r
			r5 := r3 * r2
			f_fac := -p.mu_gravity * p.mass / r3
			force = [3]f64{f_fac * pos[0], f_fac * pos[1], f_fac * pos[2]}

			// Gravity-gradient torque: (3 * mu / r^5) * (r x (I_world * r))
			I_r := world_diag_mul(R, p.inertia_body, pos)
			gg := vec3_cross(pos, I_r)
			gg_fac := 3.0 * p.mu_gravity / r5
			torque[0] = gg_fac * gg[0] + p.torque_bias[0] * sin_f64(0.7 * t)
			torque[1] = gg_fac * gg[1] + p.torque_bias[1] * cos_f64(0.5 * t)
			torque[2] = gg_fac * gg[2] + p.torque_bias[2] * sin_f64(0.3 * t)
		}
	}

	return [13]f64{
		vel[0], vel[1], vel[2],
		0.5 * dq[0], 0.5 * dq[1], 0.5 * dq[2], 0.5 * dq[3],
		force[0], force[1], force[2],
		torque[0], torque[1], torque[2],
	}
}

rk4_step :: proc "contextless" (s: ^RigidState13, p: ^RigidBodyParams, t, dt: f64, mode: ForceMode) {
	k1 := eval_state_deriv(s, p, t, mode)

	tmp: RigidState13
	h2 := 0.5 * dt
	for i := 0; i < 13; i += 1 {
		tmp.v[i] = s.v[i] + h2 * k1[i]
	}
	k2 := eval_state_deriv(&tmp, p, t + h2, mode)

	for i := 0; i < 13; i += 1 {
		tmp.v[i] = s.v[i] + h2 * k2[i]
	}
	k3 := eval_state_deriv(&tmp, p, t + h2, mode)

	for i := 0; i < 13; i += 1 {
		tmp.v[i] = s.v[i] + dt * k3[i]
	}
	k4 := eval_state_deriv(&tmp, p, t + dt, mode)

	h6 := dt / 6.0
	for i := 0; i < 13; i += 1 {
		s.v[i] += h6 * (k1[i] + 2.0 * k2[i] + 2.0 * k3[i] + k4[i])
	}

	// Unit quaternion renormalization after each RK4 step
	qn := quat_norm([4]f64{s.v[3], s.v[4], s.v[5], s.v[6]})
	s.v[3] = qn[0]
	s.v[4] = qn[1]
	s.v[5] = qn[2]
	s.v[6] = qn[3]
}

compute_invariants :: proc "contextless" (s: ^RigidState13, p: ^RigidBodyParams, mode: ForceMode) -> (total_e, t_rot, l_norm, q_norm: f64) {
	omega := compute_omega(s, p)
	L := [3]f64{s.v[10], s.v[11], s.v[12]}
	P := [3]f64{s.v[7], s.v[8], s.v[9]}
	pos := [3]f64{s.v[0], s.v[1], s.v[2]}

	t_rot = 0.5 * vec3_dot(omega, L)
	t_trans := 0.5 * p.inv_mass * vec3_dot(P, P)
	v_pot := 0.0
	if mode == .ORBITAL_GRAV_GRADIENT {
		r := vec3_norm(pos)
		if r > 1e-6 {
			v_pot = -p.mu_gravity * p.mass / r
		}
	}
	total_e = t_trans + t_rot + v_pot
	l_norm = vec3_norm(L)
	q_norm = sqrt_f64(s.v[3] * s.v[3] + s.v[4] * s.v[4] + s.v[5] * s.v[5] + s.v[6] * s.v[6])
	return
}
