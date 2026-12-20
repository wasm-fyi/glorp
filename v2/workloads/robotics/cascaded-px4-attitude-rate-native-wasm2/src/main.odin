package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 0x100000001b3
	}
	return acc
}

quantize_f64 :: proc "contextless" (v: f64, scale: f64) -> u64 {
	return u64(i64(v * scale))
}

verify_kats :: proc "contextless" (checksum: ^u64) -> u64 {
	att_gains := AttitudeGains{
		kp       = Vec3{6.5, 6.5, 2.8},
		yaw_w    = 0.4,
		rate_max = Vec3{3.8, 3.8, 1.8},
	}

	// KAT 1: Zero attitude error produces zero rate setpoint
	q_id := quat_from_euler(0.25, -0.18, 0.9)
	w_zero := attitude_control_update(q_id, q_id, Vec3{0.0, 0.0, 0.0}, att_gains)
	if vec3_norm(w_zero) > 1e-10 { return 1 }

	// KAT 2: Combined large tilt + yaw error must prioritize tilt over yaw
	q0 := Quat{1.0, 0.0, 0.0, 0.0}
	qd := quat_from_euler(0.75, 0.0, 1.4)
	w_sp := attitude_control_update(q0, qd, Vec3{0.0, 0.0, 0.0}, att_gains)
	tilt_rate := fsqrt(w_sp.x * w_sp.x + w_sp.y * w_sp.y)
	if tilt_rate < 2.0 || fabs(w_sp.z) > tilt_rate { return 2 }

	// KAT 3: Quad-X mixer hover + saturation desaturation test
	quad := make_quad_x_mixer(0.05)
	mix_hover := mix_multirotor(&quad, Vec3{0.0, 0.0, 0.0}, 0.5)
	for i in 0 ..< 4 {
		if fabs(mix_hover.motors[i] - 0.5) > 1e-12 { return 3 }
	}
	mix_sat := mix_multirotor(&quad, Vec3{0.9, 0.0, 0.8}, 0.92)
	for i in 0 ..< 4 {
		if mix_sat.motors[i] < 0.05 - 1e-12 || mix_sat.motors[i] > 1.0 + 1e-12 { return 4 }
	}
	if !mix_sat.saturated { return 5 }

	// KAT 4: Hex-X mixer symmetry check
	hex := make_hex_x_mixer(0.06)
	mix_hex := mix_multirotor(&hex, Vec3{0.2, -0.15, 0.1}, 0.55)
	net_hex := mixer_net_torque(&hex, mix_hex.motors)
	if fabs(net_hex.x - 0.2) > 0.05 { return 6 }

	checksum^ = fnv1a64_u64(checksum^, quantize_f64(w_sp.x, 1e6))
	checksum^ = fnv1a64_u64(checksum^, quantize_f64(w_sp.z, 1e6))
	checksum^ = fnv1a64_u64(checksum^, quantize_f64(mix_sat.motors[0], 1e6))
	checksum^ = fnv1a64_u64(checksum^, quantize_f64(net_hex.x, 1e6))
	return 0
}

simulate_flight :: proc "contextless" (
	mixer: ^MultirotorMixer,
	q_init: Quat,
	maneuvers: []Quat,
	checksum: ^u64,
) {
	att_gains := AttitudeGains{
		kp       = Vec3{7.0, 7.0, 3.0},
		yaw_w    = 0.45,
		rate_max = Vec3{4.5, 4.5, 2.2},
	}
	rate_gains := RateGains{
		kp      = Vec3{0.18, 0.18, 0.22},
		ki      = Vec3{0.12, 0.12, 0.10},
		kd      = Vec3{0.004, 0.004, 0.001},
		kff     = Vec3{0.02, 0.02, 0.03},
		int_lim = Vec3{0.35, 0.35, 0.30},
		d_alpha = 0.35,
	}

	// Inertia & motor lag parameters (typical 1.5 kg quad/hex)
	inertia := Vec3{0.022, 0.024, 0.041}
	max_torque := Vec3{1.8, 1.8, 0.65}
	motor_tau := 0.025
	dt := 0.004 // 250 Hz inner loop

	q := quat_normalize(q_init)
	omega := Vec3{0.0, 0.0, 0.0}
	motors_actual: [MAX_ROTORS]f64
	for i in 0 ..< mixer.num_rotors {
		motors_actual[i] = 0.48
	}
	rstate := RateState{}
	sat_pos := [3]bool{false, false, false}
	sat_neg := [3]bool{false, false, false}

	for m_idx in 0 ..< len(maneuvers) {
		qd := maneuvers[m_idx]
		thrust := 0.52 + 0.08 * f64(m_idx % 3)

		for step in 0 ..< 150 {
			w_sp := attitude_control_update(q, qd, Vec3{0.0, 0.0, 0.0}, att_gains)
			tau_cmd := rate_control_update(&rstate, w_sp, omega, rate_gains, dt, sat_pos, sat_neg)
			mix := mix_multirotor(mixer, tau_cmd, thrust)
			sat_pos = mix.sat_pos
			sat_neg = mix.sat_neg

			// 1st-order ESC + rotor lag
			alpha_m := dt / (motor_tau + dt)
			for i in 0 ..< mixer.num_rotors {
				motors_actual[i] += alpha_m * (mix.motors[i] - motors_actual[i])
			}

			// Rigid-body rotational dynamics + wind gust disturbance
			net := mixer_net_torque(mixer, motors_actual)
			gust := Vec3{
				0.04 * fsin(f64(step) * 0.13 + f64(m_idx)),
				-0.03 * fcos(f64(step) * 0.17),
				0.015 * fsin(f64(step) * 0.09),
			}
			torque_phys := Vec3{
				net.x * max_torque.x + gust.x,
				net.y * max_torque.y + gust.y,
				net.z * max_torque.z + gust.z,
			}

			// Euler rigid-body equation: J * dw/dt = tau - w x (J*w) - damp*w
			jw := Vec3{inertia.x * omega.x, inertia.y * omega.y, inertia.z * omega.z}
			gyro := vec3_cross(omega, jw)
			domega := Vec3{
				(torque_phys.x - gyro.x - 0.015 * omega.x) / inertia.x,
				(torque_phys.y - gyro.y - 0.015 * omega.y) / inertia.y,
				(torque_phys.z - gyro.z - 0.010 * omega.z) / inertia.z,
			}
			omega = vec3_add(omega, vec3_scale(domega, dt))

			// Quaternion kinematics integration: dq/dt = 0.5 * q * (0, omega)
			q_omega := Quat{0.0, omega.x, omega.y, omega.z}
			dq := quat_mul(q, q_omega)
			q = quat_normalize(Quat{
				q.w + 0.5 * dq.w * dt,
				q.x + 0.5 * dq.x * dt,
				q.y + 0.5 * dq.y * dt,
				q.z + 0.5 * dq.z * dt,
			})

			if (step % 15) == 0 {
				checksum^ = fnv1a64_u64(checksum^, quantize_f64(q.w, 1e5))
				checksum^ = fnv1a64_u64(checksum^, quantize_f64(q.x, 1e5))
				checksum^ = fnv1a64_u64(checksum^, quantize_f64(q.y, 1e5))
				checksum^ = fnv1a64_u64(checksum^, quantize_f64(q.z, 1e5))
				checksum^ = fnv1a64_u64(checksum^, quantize_f64(motors_actual[0], 1e5))
			}
		}
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 14695981039346656037
	if err := verify_kats(&checksum); err != 0 {
		return 0xDEAD0000 | err
	}

	maneuvers := [6]Quat{
		quat_from_euler(0.35, -0.20, 0.25),
		quat_from_euler(-0.45, 0.30, 1.10),
		quat_from_euler(0.10, -0.55, -0.75),
		quat_from_euler(0.65, 0.40, 2.20),
		quat_from_euler(-0.20, -0.15, 0.00),
		quat_from_euler(0.00, 0.00, 0.00),
	}

	quad := make_quad_x_mixer(0.05)
	simulate_flight(&quad, quat_from_euler(-0.3, 0.25, -0.4), maneuvers[:], &checksum)

	hex := make_hex_x_mixer(0.06)
	simulate_flight(&hex, quat_from_euler(0.4, -0.35, 0.8), maneuvers[:], &checksum)

	return checksum
}
