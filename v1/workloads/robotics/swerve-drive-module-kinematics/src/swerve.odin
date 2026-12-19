package main

NUM_MODULES :: 4

Module_State :: struct {
	speed: f64,
	angle: f64,
}

Chassis_Twist :: struct {
	vx:    f64,
	vy:    f64,
	omega: f64,
}

Swerve_Config :: struct {
	half_length:     f64, // half wheelbase (x)
	half_width:      f64, // half trackwidth (y)
	max_wheel_speed: f64, // m/s
	max_steer_rate:  f64, // rad/s
}

module_offsets :: proc "contextless" (cfg: Swerve_Config) -> [NUM_MODULES][2]f64 {
	// FL, FR, RL, RR in robot frame (+x forward, +y left)
	return [NUM_MODULES][2]f64{
		{ cfg.half_length,  cfg.half_width},
		{ cfg.half_length, -cfg.half_width},
		{-cfg.half_length,  cfg.half_width},
		{-cfg.half_length, -cfg.half_width},
	}
}

optimize_module_180 :: proc "contextless" (desired: Module_State, cur_angle: f64) -> (opt: Module_State, flipped: bool) {
	delta := sw_wrap_angle(desired.angle - cur_angle)
	if sw_abs(delta) > HALF_PI {
		opt.speed = -desired.speed
		opt.angle = sw_wrap_angle(desired.angle + PI)
		flipped = true
	} else {
		opt.speed = desired.speed
		opt.angle = sw_wrap_angle(desired.angle)
		flipped = false
	}
	return
}

swerve_inverse_kinematics :: proc "contextless" (
	cfg: Swerve_Config,
	cmd: Chassis_Twist,
	cur_modules: [NUM_MODULES]Module_State,
	cosine_scale: bool,
) -> (targets: [NUM_MODULES]Module_State, flip_count: u32) {
	offsets := module_offsets(cfg)
	raw_vx: [NUM_MODULES]f64
	raw_vy: [NUM_MODULES]f64
	speeds: [NUM_MODULES]f64
	max_spd: f64 = 0.0

	for i := 0; i < NUM_MODULES; i += 1 {
		rx := offsets[i][0]
		ry := offsets[i][1]
		// v_i = v_chassis + omega x r_i => (vx - omega*ry, vy + omega*rx)
		vx_i := cmd.vx - cmd.omega * ry
		vy_i := cmd.vy + cmd.omega * rx
		raw_vx[i] = vx_i
		raw_vy[i] = vy_i
		spd := sw_sqrt(vx_i * vx_i + vy_i * vy_i)
		speeds[i] = spd
		if spd > max_spd {
			max_spd = spd
		}
	}

	// Uniform desaturation preserves exact center of rotation
	scale: f64 = 1.0
	if max_spd > cfg.max_wheel_speed && max_spd > 1e-12 {
		scale = cfg.max_wheel_speed / max_spd
	}

	flip_count = 0
	for i := 0; i < NUM_MODULES; i += 1 {
		spd := speeds[i] * scale
		ang: f64
		if spd < 1e-5 {
			// Hold current azimuth when stationary to prevent jitter
			ang = cur_modules[i].angle
			spd = 0.0
		} else {
			ang = sw_atan2(raw_vy[i], raw_vx[i])
		}

		opt, did_flip := optimize_module_180(Module_State{spd, ang}, cur_modules[i].angle)
		if did_flip {
			flip_count += 1
		}

		if cosine_scale && spd > 0.0 {
			err := sw_wrap_angle(opt.angle - cur_modules[i].angle)
			opt.speed *= sw_cos(err)
		}
		targets[i] = opt
	}
	return
}

swerve_forward_kinematics :: proc "contextless" (
	cfg: Swerve_Config,
	modules: [NUM_MODULES]Module_State,
) -> Chassis_Twist {
	offsets := module_offsets(cfg)
	sum_vx: f64 = 0.0
	sum_vy: f64 = 0.0
	num_omega: f64 = 0.0
	den_omega: f64 = 0.0

	for i := 0; i < NUM_MODULES; i += 1 {
		vx_i := modules[i].speed * sw_cos(modules[i].angle)
		vy_i := modules[i].speed * sw_sin(modules[i].angle)
		rx := offsets[i][0]
		ry := offsets[i][1]
		sum_vx += vx_i
		sum_vy += vy_i
		num_omega += rx * vy_i - ry * vx_i
		den_omega += rx * rx + ry * ry
	}

	return Chassis_Twist{
		vx    = sum_vx * 0.25,
		vy    = sum_vy * 0.25,
		omega = den_omega > 1e-12 ? (num_omega / den_omega) : 0.0,
	}
}
