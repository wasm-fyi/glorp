package main

import "core:simd"

NUM_ROLLOUTS :: 1024
HORIZON :: 24
NUM_OBSTACLES :: 10
NUM_WAYPOINTS :: 4

Obstacle :: struct {
	x:      f32,
	y:      f32,
	radius: f32,
	weight: f32,
}

VehicleState :: struct {
	x:     f32,
	y:     f32,
	theta: f32,
	v:     f32,
}

MppiWorkspace :: struct {
	// Nominal control sequence (horizon T)
	u_acc:   [HORIZON]f32,
	u_steer: [HORIZON]f32,

	// Perturbed noisy controls for 1024 rollouts x T steps (SoA for SIMD4 batching)
	du_acc:   [HORIZON * NUM_ROLLOUTS]f32,
	du_steer: [HORIZON * NUM_ROLLOUTS]f32,

	// Rollout terminal costs & softmax weights
	costs:   [NUM_ROLLOUTS]f32,
	weights: [NUM_ROLLOUTS]f32,

	// Scenario obstacles & waypoints
	obstacles: [NUM_OBSTACLES]Obstacle,
	wp_x:      [NUM_WAYPOINTS]f32,
	wp_y:      [NUM_WAYPOINTS]f32,
}

DT :: f32(0.08)
LAMBDA :: f32(2.2)
SIGMA_ACC :: f32(1.45)
SIGMA_STEER :: f32(0.55)
MAX_ACC :: f32(3.0)
MAX_STEER :: f32(1.25)
MAX_VEL :: f32(5.2)
MIN_VEL :: f32(-0.5)
ROBOT_RADIUS :: f32(0.42)

mppi_init_world :: proc "contextless" (ws: ^MppiWorkspace) {
	for t := 0; t < HORIZON; t += 1 {
		ws.u_acc[t] = 0.6
		ws.u_steer[t] = 0.0
	}

	// Slalom obstacle course in [0, 26] x [-5, 5]
	ws.obstacles[0] = Obstacle{4.2, 0.4, 1.05, 180.0}
	ws.obstacles[1] = Obstacle{7.5, -1.6, 1.15, 180.0}
	ws.obstacles[2] = Obstacle{10.6, 1.3, 1.10, 180.0}
	ws.obstacles[3] = Obstacle{13.8, -0.3, 1.25, 220.0}
	ws.obstacles[4] = Obstacle{17.0, 1.8, 1.00, 180.0}
	ws.obstacles[5] = Obstacle{19.4, -1.4, 1.10, 180.0}
	ws.obstacles[6] = Obstacle{11.5, -2.9, 0.90, 150.0}
	ws.obstacles[7] = Obstacle{15.2, 2.9, 0.90, 150.0}
	ws.obstacles[8] = Obstacle{6.0, 2.3, 0.85, 150.0}
	ws.obstacles[9] = Obstacle{21.8, 0.7, 0.95, 180.0}

	ws.wp_x = [NUM_WAYPOINTS]f32{6.5, 13.0, 19.5, 25.0}
	ws.wp_y = [NUM_WAYPOINTS]f32{-0.4, 1.2, -0.5, 0.0}
}

load_f32x4 :: proc "contextless" (arr: []f32, idx: int) -> F32x4 {
	return F32x4{arr[idx], arr[idx + 1], arr[idx + 2], arr[idx + 3]}
}

store_f32x4 :: proc "contextless" (arr: []f32, idx: int, v: F32x4) {
	a := simd.to_array(v)
	arr[idx + 0] = a[0]
	arr[idx + 1] = a[1]
	arr[idx + 2] = a[2]
	arr[idx + 3] = a[3]
}

// Run 1024 parallel MPPI rollouts in batches of 4 using SIMD128 and update nominal controls.
mppi_step :: proc "contextless" (
	ws: ^MppiWorkspace,
	state: VehicleState,
	goal_x: f32,
	goal_y: f32,
	rng: ^Rng4,
) -> (f32, f32, f32) {
	// 1. Sample 1024 x HORIZON noise trajectories in 4-wide SIMD batches
	v_sig_a := F32x4{SIGMA_ACC, SIGMA_ACC, SIGMA_ACC, SIGMA_ACC}
	v_sig_w := F32x4{SIGMA_STEER, SIGMA_STEER, SIGMA_STEER, SIGMA_STEER}

	for t := 0; t < HORIZON; t += 1 {
		base := t * NUM_ROLLOUTS
		for k := 0; k < NUM_ROLLOUTS; k += 4 {
			n_a := rng4_normal(rng) * v_sig_a
			n_w := rng4_normal(rng) * v_sig_w
			store_f32x4(ws.du_acc[:], base + k, n_a)
			store_f32x4(ws.du_steer[:], base + k, n_w)
		}
	}

	v_dt := F32x4{DT, DT, DT, DT}
	v_gx := F32x4{goal_x, goal_x, goal_x, goal_x}
	v_gy := F32x4{goal_y, goal_y, goal_y, goal_y}
	v_zero := F32x4{0.0, 0.0, 0.0, 0.0}
	v_min_acc := F32x4{-MAX_ACC, -MAX_ACC, -MAX_ACC, -MAX_ACC}
	v_max_acc := F32x4{MAX_ACC, MAX_ACC, MAX_ACC, MAX_ACC}
	v_min_w := F32x4{-MAX_STEER, -MAX_STEER, -MAX_STEER, -MAX_STEER}
	v_max_w := F32x4{MAX_STEER, MAX_STEER, MAX_STEER, MAX_STEER}
	v_min_v := F32x4{MIN_VEL, MIN_VEL, MIN_VEL, MIN_VEL}
	v_max_v := F32x4{MAX_VEL, MAX_VEL, MAX_VEL, MAX_VEL}
	v_vref := F32x4{3.2, 3.2, 3.2, 3.2}
	inv_sig_a2 := LAMBDA / (SIGMA_ACC * SIGMA_ACC)
	inv_sig_w2 := LAMBDA / (SIGMA_STEER * SIGMA_STEER)

	// 2. Forward-simulate 1024 rollouts in SIMD4 batches
	for k := 0; k < NUM_ROLLOUTS; k += 4 {
		px := F32x4{state.x, state.x, state.x, state.x}
		py := F32x4{state.y, state.y, state.y, state.y}
		th := F32x4{state.theta, state.theta, state.theta, state.theta}
		vel := F32x4{state.v, state.v, state.v, state.v}
		cost := v_zero

		for t := 0; t < HORIZON; t += 1 {
			idx := t * NUM_ROLLOUTS + k
			ua := F32x4{ws.u_acc[t], ws.u_acc[t], ws.u_acc[t], ws.u_acc[t]}
			uw := F32x4{ws.u_steer[t], ws.u_steer[t], ws.u_steer[t], ws.u_steer[t]}
			da := load_f32x4(ws.du_acc[:], idx)
			dw := load_f32x4(ws.du_steer[:], idx)

			cmd_a := simd.clamp(ua + da, v_min_acc, v_max_acc)
			cmd_w := simd.clamp(uw + dw, v_min_w, v_max_w)

			// Unicycle / kinematic bicycle integration
			c_th := cos4(th)
			s_th := sin4(th)
			px += vel * c_th * v_dt
			py += vel * s_th * v_dt
			th += cmd_w * v_dt
			vel = simd.clamp(vel + cmd_a * v_dt, v_min_v, v_max_v)

			// Running tracking cost + speed tracking + control cross-term
			dx := px - v_gx
			dy := py - v_gy
			dist2 := dx * dx + dy * dy
			dv := vel - v_vref
			ctrl_cost := ua * da * F32x4{inv_sig_a2, inv_sig_a2, inv_sig_a2, inv_sig_a2} +
				uw * dw * F32x4{inv_sig_w2, inv_sig_w2, inv_sig_w2, inv_sig_w2}

			cost += dist2 * F32x4{0.35, 0.35, 0.35, 0.35} +
				dv * dv * F32x4{1.2, 1.2, 1.2, 1.2} +
				cmd_w * cmd_w * F32x4{0.45, 0.45, 0.45, 0.45} +
				ctrl_cost * F32x4{0.18, 0.18, 0.18, 0.18}

			// Corridor boundary soft-wall penalty |y| > 4.2
			abs_y := simd.abs(py)
			wall_pen := simd.max(abs_y - F32x4{4.2, 4.2, 4.2, 4.2}, v_zero)
			cost += wall_pen * wall_pen * F32x4{120.0, 120.0, 120.0, 120.0}

			// Non-smooth obstacle collision & clearance penalty across all obstacles
			for o := 0; o < NUM_OBSTACLES; o += 1 {
				ob := ws.obstacles[o]
				ox := px - F32x4{ob.x, ob.x, ob.x, ob.x}
				oy := py - F32x4{ob.y, ob.y, ob.y, ob.y}
				d := sqrt4(ox * ox + oy * oy)
				safe_r := ob.radius + ROBOT_RADIUS + 0.35
				pen := simd.max(F32x4{safe_r, safe_r, safe_r, safe_r} - d, v_zero)
				// Sharp hinge + quadratic repulsion for non-smooth obstacle boundary
				hard := simd.select(simd.lanes_lt(d, F32x4{ob.radius + ROBOT_RADIUS, ob.radius + ROBOT_RADIUS, ob.radius + ROBOT_RADIUS, ob.radius + ROBOT_RADIUS}), F32x4{650.0, 650.0, 650.0, 650.0}, v_zero)
				cost += pen * pen * F32x4{ob.weight, ob.weight, ob.weight, ob.weight} + hard
			}
		}

		// Terminal cost
		tdx := px - v_gx
		tdy := py - v_gy
		cost += (tdx * tdx + tdy * tdy) * F32x4{3.5, 3.5, 3.5, 3.5}
		store_f32x4(ws.costs[:], k, cost)
	}

	// 3. Find minimum cost across 1024 rollouts via SIMD4 reduction
	v_min_c := load_f32x4(ws.costs[:], 0)
	for k := 4; k < NUM_ROLLOUTS; k += 4 {
		v_min_c = simd.min(v_min_c, load_f32x4(ws.costs[:], k))
	}
	min_arr := simd.to_array(v_min_c)
	min_cost := min_arr[0]
	if min_arr[1] < min_cost { min_cost = min_arr[1] }
	if min_arr[2] < min_cost { min_cost = min_arr[2] }
	if min_arr[3] < min_cost { min_cost = min_arr[3] }

	// 4. Compute softmax weights w_k = exp(-(cost_k - min_cost) / LAMBDA)
	v_min_splat := F32x4{min_cost, min_cost, min_cost, min_cost}
	v_inv_lam := F32x4{-1.0 / LAMBDA, -1.0 / LAMBDA, -1.0 / LAMBDA, -1.0 / LAMBDA}
	v_sum_w := v_zero
	for k := 0; k < NUM_ROLLOUTS; k += 4 {
		c := load_f32x4(ws.costs[:], k)
		w := exp4((c - v_min_splat) * v_inv_lam)
		store_f32x4(ws.weights[:], k, w)
		v_sum_w += w
	}
	sum_arr := simd.to_array(v_sum_w)
	sum_w := sum_arr[0] + sum_arr[1] + sum_arr[2] + sum_arr[3]
	if sum_w < 1e-12 {
		sum_w = 1.0
	}
	inv_sum_w := 1.0 / sum_w
	v_inv_sum := F32x4{inv_sum_w, inv_sum_w, inv_sum_w, inv_sum_w}

	for k := 0; k < NUM_ROLLOUTS; k += 4 {
		w := load_f32x4(ws.weights[:], k) * v_inv_sum
		store_f32x4(ws.weights[:], k, w)
	}

	// 5. Path-integral weighted control update u_t += sum_k w_k * du_{k, t}
	for t := 0; t < HORIZON; t += 1 {
		base := t * NUM_ROLLOUTS
		acc_a := v_zero
		acc_w := v_zero
		for k := 0; k < NUM_ROLLOUTS; k += 4 {
			w := load_f32x4(ws.weights[:], k)
			da := load_f32x4(ws.du_acc[:], base + k)
			dw := load_f32x4(ws.du_steer[:], base + k)
			acc_a += w * da
			acc_w += w * dw
		}
		aa := simd.to_array(acc_a)
		aw := simd.to_array(acc_w)
		ua_new := ws.u_acc[t] + (aa[0] + aa[1] + aa[2] + aa[3])
		uw_new := ws.u_steer[t] + (aw[0] + aw[1] + aw[2] + aw[3])
		if ua_new > MAX_ACC { ua_new = MAX_ACC }
		if ua_new < -MAX_ACC { ua_new = -MAX_ACC }
		if uw_new > MAX_STEER { uw_new = MAX_STEER }
		if uw_new < -MAX_STEER { uw_new = -MAX_STEER }
		ws.u_acc[t] = ua_new
		ws.u_steer[t] = uw_new
	}

	cmd_acc := ws.u_acc[0]
	cmd_steer := ws.u_steer[0]

	// 6. Receding-horizon shift
	for t := 0; t < HORIZON - 1; t += 1 {
		ws.u_acc[t] = ws.u_acc[t + 1]
		ws.u_steer[t] = ws.u_steer[t + 1]
	}
	ws.u_acc[HORIZON - 1] = 0.0
	ws.u_steer[HORIZON - 1] = 0.0

	return cmd_acc, cmd_steer, min_cost
}
