package main

DT :: 0.01
SIM_TICKS :: 2400

fnv1a64 :: proc "contextless" (h_in, x: u64) -> u64 {
	h := h_in ~ x
	h *= 0x100000001b3
	h ~= h >> 33
	h *= 0xff51afd7ed558ccd
	h ~= h >> 33
	return h
}

quantize :: proc "contextless" (x: f64) -> u64 {
	c := sw_clamp(x, -250.0, 250.0)
	return u64(i64(c * 65536.0))
}

verify_ik_fk_and_flip :: proc "contextless" (cfg: Swerve_Config) -> bool {
	zero_mods: [NUM_MODULES]Module_State
	cmd := Chassis_Twist{vx = 2.1, vy = -1.3, omega = 1.4}
	targets, _ := swerve_inverse_kinematics(cfg, cmd, zero_mods, false)
	rec := swerve_forward_kinematics(cfg, targets)

	if sw_abs(rec.vx - cmd.vx) > 1e-6 do return false
	if sw_abs(rec.vy - cmd.vy) > 1e-6 do return false
	if sw_abs(rec.omega - cmd.omega) > 1e-6 do return false

	// Instantaneous velocity reversal must flip wheel speed sign & rotate <= pi/2
	rev_cmd := Chassis_Twist{vx = -2.1, vy = 1.3, omega = -1.4}
	rev_targets, flips := swerve_inverse_kinematics(cfg, rev_cmd, targets, false)
	if flips != 4 do return false
	for i := 0; i < NUM_MODULES; i += 1 {
		d := sw_abs(sw_wrap_angle(rev_targets[i].angle - targets[i].angle))
		if d > 1e-6 do return false
	}
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	cfg := Swerve_Config{
		half_length     = 0.31,
		half_width      = 0.28,
		max_wheel_speed = 4.8,
		max_steer_rate  = 14.0,
	}

	if !verify_ik_fk_and_flip(cfg) {
		return 0xDEAD000700000001
	}

	modules: [NUM_MODULES]Module_State
	pose_x: f64 = 0.0
	pose_y: f64 = 0.0
	pose_theta: f64 = 0.0
	total_flips: u64 = 0

	h: u64 = 0xcbf29ce484222325

	for tick := 0; tick < SIM_TICKS; tick += 1 {
		t := f64(tick) * DT

		// Field-centric holonomic trajectory with hard reversals to exercise 180-deg flip opt
		field_vx: f64
		field_vy: f64
		omega_cmd: f64

		if tick < 600 {
			field_vx = 3.2 * sw_cos(0.9 * t)
			field_vy = 2.4 * sw_sin(1.8 * t)
			omega_cmd = 1.6 * sw_sin(0.6 * t)
		} else if tick < 1200 {
			// Rapid direction reversal every 150 ticks (1.5 s)
			sign := ((tick / 150) & 1) == 0 ? 1.0 : -1.0
			field_vx = sign * 3.6
			field_vy = -sign * 1.4
			omega_cmd = sign * 0.9
		} else if tick < 1800 {
			// High-speed spin + lateral strafe (triggers desaturation scaling)
			field_vx = 2.8 * sw_sin(1.2 * t)
			field_vy = 3.4 * sw_cos(1.2 * t)
			omega_cmd = 5.5
		} else {
			// Spiral deceleration
			decay := 1.0 - f64(tick - 1800) / 600.0
			field_vx = 3.0 * decay * sw_cos(2.0 * t)
			field_vy = 3.0 * decay * sw_sin(2.0 * t)
			omega_cmd = 2.2 * decay
		}

		// Rotate field-centric command into robot body frame
		c_th := sw_cos(pose_theta)
		s_th := sw_sin(pose_theta)
		body_cmd := Chassis_Twist{
			vx    = field_vx * c_th + field_vy * s_th,
			vy    = -field_vx * s_th + field_vy * c_th,
			omega = omega_cmd,
		}

		targets, flips := swerve_inverse_kinematics(cfg, body_cmd, modules, true)
		total_flips += u64(flips)

		// Actuate swerve module azimuth (rate-limited) and drive wheel (1st-order lag)
		max_step_ang := cfg.max_steer_rate * DT
		for i := 0; i < NUM_MODULES; i += 1 {
			ang_err := sw_wrap_angle(targets[i].angle - modules[i].angle)
			step_ang := sw_clamp(ang_err, -max_step_ang, max_step_ang)
			modules[i].angle = sw_wrap_angle(modules[i].angle + step_ang)
			modules[i].speed += 18.0 * (targets[i].speed - modules[i].speed) * DT
		}

		// Reconstruct actual body twist via FK and integrate field odometry
		actual := swerve_forward_kinematics(cfg, modules)
		pose_x += (actual.vx * c_th - actual.vy * s_th) * DT
		pose_y += (actual.vx * s_th + actual.vy * c_th) * DT
		pose_theta = sw_wrap_angle(pose_theta + actual.omega * DT)

		if (tick & 7) == 0 {
			h = fnv1a64(h, quantize(pose_x))
			h = fnv1a64(h, quantize(pose_y))
			h = fnv1a64(h, quantize(pose_theta))
			for i := 0; i < NUM_MODULES; i += 1 {
				h = fnv1a64(h, quantize(modules[i].angle))
				h = fnv1a64(h, quantize(modules[i].speed))
			}
		}
	}

	if total_flips == 0 {
		return 0xDEAD000700000002
	}
	h = fnv1a64(h, total_flips)
	return h
}
