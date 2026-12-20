package main

import "core:simd"

g_ws: MppiWorkspace

fnv1a64_u32 :: proc "contextless" (h: u64, v: u32) -> u64 {
	acc := h
	acc ~= u64(v & 0xff)
	acc *= 1099511628211
	acc ~= u64((v >> 8) & 0xff)
	acc *= 1099511628211
	acc ~= u64((v >> 16) & 0xff)
	acc *= 1099511628211
	acc ~= u64((v >> 24) & 0xff)
	acc *= 1099511628211
	return acc
}

@(export)
benchmark :: proc "c" () -> u64 {
	mppi_init_world(&g_ws)
	rng := rng4_init(0x5A17C0DE)

	state := VehicleState{
		x = 0.0,
		y = 0.0,
		theta = 0.05,
		v = 1.2,
	}

	wp_idx := 0
	hash: u64 = 14695981039346656037
	STEPS :: 48

	for step := 0; step < STEPS; step += 1 {
		gx := g_ws.wp_x[wp_idx]
		gy := g_ws.wp_y[wp_idx]
		dx := gx - state.x
		dy := gy - state.y
		if dx * dx + dy * dy < 3.2 && wp_idx < NUM_WAYPOINTS - 1 {
			wp_idx += 1
			gx = g_ws.wp_x[wp_idx]
			gy = g_ws.wp_y[wp_idx]
		}

		cmd_a, cmd_w, min_cost := mppi_step(&g_ws, state, gx, gy, &rng)

		// Advance real vehicle plant
		state.x += state.v * cos_scalar(state.theta) * DT
		state.y += state.v * sin_scalar(state.theta) * DT
		state.theta = wrap_angle_scalar(state.theta + cmd_w * DT)
		state.v += cmd_a * DT
		if state.v > MAX_VEL { state.v = MAX_VEL }
		if state.v < MIN_VEL { state.v = MIN_VEL }

		// Quantize state & control with SIMD saturating float-to-int
		telemetry := F32x4{
			state.x * 10000.0,
			state.y * 10000.0,
			cmd_a * 10000.0,
			min_cost * 100.0,
		}
		q := simd.to_array(I32x4(telemetry))
		hash = fnv1a64_u32(hash, u32(q[0]))
		hash = fnv1a64_u32(hash, u32(q[1]))
		hash = fnv1a64_u32(hash, u32(q[2]))
		hash = fnv1a64_u32(hash, u32(q[3]))
		hash = fnv1a64_u32(hash, u32(i32(state.v * 10000.0)))
	}

	return hash
}
