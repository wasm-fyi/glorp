package main

MAX_ROTORS :: 6

RotorGeometry :: struct {
	roll:   f64,
	pitch:  f64,
	yaw:    f64,
	thrust: f64,
}

MultirotorMixer :: struct {
	num_rotors: int,
	idle_min:   f64,
	rotors:     [MAX_ROTORS]RotorGeometry,
}

MixerResult :: struct {
	motors:    [MAX_ROTORS]f64,
	sat_pos:   [3]bool,
	sat_neg:   [3]bool,
	saturated: bool,
}

// Standard PX4 Quad-X geometry:
// 0: Front-Right CCW, 1: Rear-Left CCW, 2: Front-Left CW, 3: Rear-Right CW
make_quad_x_mixer :: proc "contextless" (idle_min: f64) -> MultirotorMixer {
	m := MultirotorMixer{num_rotors = 4, idle_min = idle_min}
	s := 0.7071067811865476
	m.rotors[0] = RotorGeometry{roll = -s, pitch =  s, yaw =  1.0, thrust = 1.0}
	m.rotors[1] = RotorGeometry{roll =  s, pitch = -s, yaw =  1.0, thrust = 1.0}
	m.rotors[2] = RotorGeometry{roll =  s, pitch =  s, yaw = -1.0, thrust = 1.0}
	m.rotors[3] = RotorGeometry{roll = -s, pitch = -s, yaw = -1.0, thrust = 1.0}
	return m
}

// Standard PX4 Hex-X geometry (6 rotors at 60-degree spacing)
make_hex_x_mixer :: proc "contextless" (idle_min: f64) -> MultirotorMixer {
	m := MultirotorMixer{num_rotors = 6, idle_min = idle_min}
	angles := [6]f64{
		PI / 6.0,
		-PI / 2.0,
		5.0 * PI / 6.0,
		-5.0 * PI / 6.0,
		PI / 2.0,
		-PI / 6.0,
	}
	dirs := [6]f64{1.0, 1.0, 1.0, -1.0, -1.0, -1.0}
	for i in 0 ..< 6 {
		// Roll axis is X (forward), Pitch axis is Y (right); motor torque proportional to arm offsets
		m.rotors[i] = RotorGeometry{
			roll   = -fsin(angles[i]),
			pitch  =  fcos(angles[i]),
			yaw    =  dirs[i],
			thrust =  1.0,
		}
	}
	return m
}

// Tilt-prioritized airmode motor mixing with thrust shift + roll/pitch/yaw desaturation
mix_multirotor :: proc "contextless" (
	mixer: ^MultirotorMixer,
	tau: Vec3,
	thrust_in: f64,
) -> MixerResult {
	res := MixerResult{}
	n := mixer.num_rotors
	thrust := clamp(thrust_in, mixer.idle_min, 1.0)

	// 1. Compute roll+pitch + thrust first (higher priority than yaw)
	rp_out: [MAX_ROTORS]f64
	min_rp := 1.0e9
	max_rp := -1.0e9
	for i in 0 ..< n {
		r := mixer.rotors[i]
		v := r.roll * tau.x + r.pitch * tau.y + r.thrust * thrust
		rp_out[i] = v
		min_rp = fmin(min_rp, v)
		max_rp = fmax(max_rp, v)
	}

	// 2. Shift collective thrust if needed (airmode desaturation)
	thrust_shift := 0.0
	if min_rp < mixer.idle_min {
		thrust_shift = mixer.idle_min - min_rp
	} else if max_rp > 1.0 {
		thrust_shift = 1.0 - max_rp
	}
	// Limit thrust shift if roll+pitch span exceeds [idle_min, 1.0]
	if max_rp + thrust_shift > 1.0 || min_rp + thrust_shift < mixer.idle_min {
		thrust_shift = 0.0
		// Scale roll/pitch symmetrically to fit inside [idle_min, 1.0]
		span := max_rp - min_rp
		avail := 1.0 - mixer.idle_min
		if span > avail && span > 1e-9 {
			scale := avail / span
			for i in 0 ..< n {
				r := mixer.rotors[i]
				rp_out[i] = scale * (r.roll * tau.x + r.pitch * tau.y) + r.thrust * thrust
			}
			// Recompute shift so scaled range sits cleanly inside [idle_min, 1.0]
			new_min := 1.0e9
			new_max := -1.0e9
			for i in 0 ..< n {
				new_min = fmin(new_min, rp_out[i])
				new_max = fmax(new_max, rp_out[i])
			}
			if new_min < mixer.idle_min {
				thrust_shift = mixer.idle_min - new_min
			} else if new_max > 1.0 {
				thrust_shift = 1.0 - new_max
			}
			res.saturated = true
			if tau.x > 0.0 { res.sat_pos[0] = true } else if tau.x < 0.0 { res.sat_neg[0] = true }
			if tau.y > 0.0 { res.sat_pos[1] = true } else if tau.y < 0.0 { res.sat_neg[1] = true }
		}
	}

	// Apply thrust shift and add yaw control, clamping yaw if it saturates any rotor
	yaw_scale := 1.0
	for i in 0 ..< n {
		base := rp_out[i] + thrust_shift
		y_term := mixer.rotors[i].yaw * tau.z
		if base + y_term > 1.0 && y_term > 1e-9 {
			yaw_scale = fmin(yaw_scale, (1.0 - base) / y_term)
		} else if base + y_term < mixer.idle_min && y_term < -1e-9 {
			yaw_scale = fmin(yaw_scale, (mixer.idle_min - base) / y_term)
		}
	}
	yaw_scale = clamp(yaw_scale, 0.0, 1.0)
	if yaw_scale < 0.999 {
		res.saturated = true
		if tau.z > 0.0 { res.sat_pos[2] = true } else if tau.z < 0.0 { res.sat_neg[2] = true }
	}

	for i in 0 ..< n {
		u := rp_out[i] + thrust_shift + yaw_scale * mixer.rotors[i].yaw * tau.z
		res.motors[i] = clamp(u, mixer.idle_min, 1.0)
	}
	return res
}

// Reconstruct net normalized torque from saturated motor commands
mixer_net_torque :: proc "contextless" (mixer: ^MultirotorMixer, motors: [MAX_ROTORS]f64) -> Vec3 {
	net := Vec3{0.0, 0.0, 0.0}
	for i in 0 ..< mixer.num_rotors {
		r := mixer.rotors[i]
		u := motors[i]
		net.x += r.roll * u
		net.y += r.pitch * u
		net.z += r.yaw * u
	}
	// Normalize by number of rotor pairs
	s := 2.0 / f64(mixer.num_rotors)
	return vec3_scale(net, s)
}
