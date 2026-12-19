package main

AttitudeGains :: struct {
	kp:       Vec3, // Roll, pitch, yaw proportional gain (rad/s per rad)
	yaw_w:    f64,  // Yaw priority weight in [0, 1] (tilt-prioritized control)
	rate_max: Vec3, // Max body rate setpoints (rad/s)
}

RateGains :: struct {
	kp:      Vec3,
	ki:      Vec3,
	kd:      Vec3,
	kff:     Vec3,
	int_lim: Vec3,
	d_alpha: f64, // Low-pass filter coefficient for D-term
}

RateState :: struct {
	integral:    Vec3,
	prev_rate:   Vec3,
	d_filtered:  Vec3,
	initialized: bool,
}

// Tilt-prioritized quaternion attitude control (Brescianini / PX4)
// Computes body-frame angular velocity setpoint omega_sp given current attitude q and desired qd.
attitude_control_update :: proc "contextless" (
	q: Quat,
	qd: Quat,
	omega_ff: Vec3,
	gains: AttitudeGains,
) -> Vec3 {
	// Body Z-axis in world frame for current and desired attitudes
	e_z := quat_rotate_vec3(q, Vec3{0.0, 0.0, 1.0})
	e_zd := quat_rotate_vec3(qd, Vec3{0.0, 0.0, 1.0})

	// Reduced attitude alignment in world frame, then transform to body frame
	q_red_world := quat_from_two_vectors(e_z, e_zd)
	q_red := quat_mul(quat_mul(quat_conj(q), q_red_world), q)

	// Guard against spin-axis flip near 180 deg tilt
	if fabs(q_red.w) < 1e-6 {
		q_red = Quat{0.0, q_red.x, q_red.y, q_red.z}
	}

	// Desired attitude relative to reduced tilt-aligned frame -> pure yaw rotation in body frame
	q_aligned := quat_mul(q, q_red)
	q_yaw := quat_mul(quat_conj(q_aligned), qd)
	if q_yaw.w < 0.0 {
		q_yaw = Quat{-q_yaw.w, -q_yaw.x, -q_yaw.y, -q_yaw.z}
	}

	// Scale yaw component by yaw_w priority weight
	q_yaw_weighted := quat_normalize(Quat{
		1.0 + gains.yaw_w * (q_yaw.w - 1.0),
		gains.yaw_w * q_yaw.x,
		gains.yaw_w * q_yaw.y,
		gains.yaw_w * q_yaw.z,
	})

	q_err := quat_mul(q_red, q_yaw_weighted)
	sgn := q_err.w >= 0.0 ? 1.0 : -1.0

	// Proportional rate setpoint: 2 * sgn * K_p * q_err.xyz + ff
	w_sp := Vec3{
		2.0 * sgn * gains.kp.x * q_err.x + omega_ff.x,
		2.0 * sgn * gains.kp.y * q_err.y + omega_ff.y,
		2.0 * sgn * gains.kp.z * q_err.z + omega_ff.z,
	}

	w_sp.x = clamp(w_sp.x, -gains.rate_max.x, gains.rate_max.x)
	w_sp.y = clamp(w_sp.y, -gains.rate_max.y, gains.rate_max.y)
	w_sp.z = clamp(w_sp.z, -gains.rate_max.z, gains.rate_max.z)
	return w_sp
}

// PX4-style PID + Feedforward body-rate controller with anti-windup saturation awareness
rate_control_update :: proc "contextless" (
	state: ^RateState,
	rate_sp: Vec3,
	rate_meas: Vec3,
	gains: RateGains,
	dt: f64,
	sat_pos: [3]bool,
	sat_neg: [3]bool,
) -> Vec3 {
	err := vec3_sub(rate_sp, rate_meas)

	// Derivative on measurement (avoids setpoint derivative kick) + 1st order LPF
	d_raw := Vec3{0.0, 0.0, 0.0}
	if state.initialized && dt > 1e-9 {
		d_raw = vec3_scale(vec3_sub(state.prev_rate, rate_meas), 1.0 / dt)
	} else {
		state.initialized = true
	}
	state.prev_rate = rate_meas
	state.d_filtered.x += gains.d_alpha * (d_raw.x - state.d_filtered.x)
	state.d_filtered.y += gains.d_alpha * (d_raw.y - state.d_filtered.y)
	state.d_filtered.z += gains.d_alpha * (d_raw.z - state.d_filtered.z)

	// Conditional anti-windup integration
	if !(sat_pos[0] && err.x > 0.0) && !(sat_neg[0] && err.x < 0.0) {
		state.integral.x = clamp(state.integral.x + gains.ki.x * err.x * dt, -gains.int_lim.x, gains.int_lim.x)
	}
	if !(sat_pos[1] && err.y > 0.0) && !(sat_neg[1] && err.y < 0.0) {
		state.integral.y = clamp(state.integral.y + gains.ki.y * err.y * dt, -gains.int_lim.y, gains.int_lim.y)
	}
	if !(sat_pos[2] && err.z > 0.0) && !(sat_neg[2] && err.z < 0.0) {
		state.integral.z = clamp(state.integral.z + gains.ki.z * err.z * dt, -gains.int_lim.z, gains.int_lim.z)
	}

	tau := Vec3{
		gains.kp.x * err.x + state.integral.x + gains.kd.x * state.d_filtered.x + gains.kff.x * rate_sp.x,
		gains.kp.y * err.y + state.integral.y + gains.kd.y * state.d_filtered.y + gains.kff.y * rate_sp.y,
		gains.kp.z * err.z + state.integral.z + gains.kd.z * state.d_filtered.z + gains.kff.z * rate_sp.z,
	}
	tau.x = clamp(tau.x, -1.0, 1.0)
	tau.y = clamp(tau.y, -1.0, 1.0)
	tau.z = clamp(tau.z, -1.0, 1.0)
	return tau
}
