package main

WORLD_SIZE :: f32(100.0)
ROBOT_RADIUS :: f32(1.4)
MAX_BOX_OBS :: 20
MAX_CIRC_OBS :: 12

BoxObstacle :: struct {
	min_x, min_y: f32,
	max_x, max_y: f32,
}

CircleObstacle :: struct {
	cx, cy, r: f32,
}

State :: struct {
	x, y:  f32,
	theta: f32,
	v:     f32,
}

World :: struct {
	boxes:     [MAX_BOX_OBS]BoxObstacle,
	num_boxes: int,
	circs:     [MAX_CIRC_OBS]CircleObstacle,
	num_circs: int,
	start:     State,
	goal_x:    f32,
	goal_y:    f32,
	goal_r:    f32,
}

world_init :: proc "contextless" (w: ^World, scenario: int) {
	w.num_boxes = 0
	w.num_circs = 0
	w.goal_r = 4.2

	if scenario == 0 {
		// Map 0: Slalom chicane with staggered baffle walls and circular pillars
		w.start = State{8.0, 10.0, 0.25, 4.0}
		w.goal_x = 91.0
		w.goal_y = 89.0

		b := [?]BoxObstacle{
			{20.0, 0.0, 26.0, 62.0},
			{42.0, 36.0, 48.0, 100.0},
			{64.0, 0.0, 70.0, 66.0},
			{74.0, 76.0, 86.0, 82.0},
			{52.0, 14.0, 60.0, 24.0},
			{8.0, 74.0, 34.0, 80.0},
		}
		for i := 0; i < len(b); i += 1 {
			w.boxes[i] = b[i]
		}
		w.num_boxes = len(b)

		c := [?]CircleObstacle{
			{34.0, 24.0, 4.5},
			{34.0, 78.0, 4.2},
			{56.0, 52.0, 5.0},
			{80.0, 42.0, 5.2},
			{82.0, 20.0, 4.0},
		}
		for i := 0; i < len(c); i += 1 {
			w.circs[i] = c[i]
		}
		w.num_circs = len(c)
	} else if scenario == 1 {
		// Map 1: Double U-shaped bug trap + narrow gate corridor
		w.start = State{12.0, 50.0, 0.0, 4.0}
		w.goal_x = 88.0
		w.goal_y = 50.0

		b := [?]BoxObstacle{
			{28.0, 24.0, 34.0, 76.0},
			{28.0, 70.0, 54.0, 76.0},
			{28.0, 24.0, 54.0, 30.0},
			{48.0, 38.0, 54.0, 62.0},
			{64.0, 0.0, 70.0, 38.0},
			{64.0, 62.0, 70.0, 100.0},
			{74.0, 42.0, 80.0, 58.0},
		}
		for i := 0; i < len(b); i += 1 {
			w.boxes[i] = b[i]
		}
		w.num_boxes = len(b)

		c := [?]CircleObstacle{
			{18.0, 26.0, 4.0},
			{18.0, 74.0, 4.0},
			{59.0, 15.0, 4.5},
			{59.0, 85.0, 4.5},
			{84.0, 26.0, 4.8},
			{84.0, 74.0, 4.8},
		}
		for i := 0; i < len(c); i += 1 {
			w.circs[i] = c[i]
		}
		w.num_circs = len(c)
	} else {
		// Map 2: Cluttered warehouse aisles
		w.start = State{9.0, 10.0, 0.78, 4.0}
		w.goal_x = 90.0
		w.goal_y = 90.0

		b := [?]BoxObstacle{
			{18.0, 18.0, 30.0, 28.0},
			{18.0, 44.0, 30.0, 56.0},
			{18.0, 72.0, 30.0, 84.0},
			{44.0, 10.0, 56.0, 22.0},
			{44.0, 36.0, 56.0, 48.0},
			{44.0, 62.0, 56.0, 74.0},
			{70.0, 20.0, 82.0, 32.0},
			{70.0, 48.0, 82.0, 60.0},
			{70.0, 74.0, 82.0, 82.0},
		}
		for i := 0; i < len(b); i += 1 {
			w.boxes[i] = b[i]
		}
		w.num_boxes = len(b)

		c := [?]CircleObstacle{
			{37.0, 32.0, 3.2},
			{37.0, 60.0, 3.2},
			{63.0, 30.0, 3.4},
			{63.0, 58.0, 3.4},
			{63.0, 86.0, 3.2},
		}
		for i := 0; i < len(c); i += 1 {
			w.circs[i] = c[i]
		}
		w.num_circs = len(c)
	}
}

state_collision_free :: proc "contextless" (w: ^World, x, y: f32) -> bool {
	if x < ROBOT_RADIUS || x > WORLD_SIZE - ROBOT_RADIUS || y < ROBOT_RADIUS || y > WORLD_SIZE - ROBOT_RADIUS {
		return false
	}
	for i := 0; i < w.num_boxes; i += 1 {
		b := &w.boxes[i]
		cx := clamp_f32(x, b.min_x, b.max_x)
		cy := clamp_f32(y, b.min_y, b.max_y)
		dx := x - cx
		dy := y - cy
		if dx * dx + dy * dy <= ROBOT_RADIUS * ROBOT_RADIUS {
			return false
		}
	}
	for i := 0; i < w.num_circs; i += 1 {
		c := &w.circs[i]
		dx := x - c.cx
		dy := y - c.cy
		rr := c.r + ROBOT_RADIUS
		if dx * dx + dy * dy <= rr * rr {
			return false
		}
	}
	return true
}

// Kinodynamic bicycle rollout steering from `from` toward `(tx, ty)` using
// bounded steering curvature and velocity integration.
steer_kinodynamic :: proc "contextless" (
	w: ^World,
	from: State,
	tx, ty: f32,
	max_step_len: f32,
) -> (State, f32, bool) {
	dx := tx - from.x
	dy := ty - from.y
	dist := sqrt_f32(dx * dx + dy * dy)
	if dist < 0.35 {
		return from, 0.0, false
	}

	target_heading := atan2_approx(dy, dx)
	dtheta := wrap_angle(target_heading - from.theta)

	// Maximum curvature kappa_max = 0.30 rad/m (min turning radius ~3.33 m)
	step_len := min_f32(dist, max_step_len)
	n_steps :: 8
	ds := step_len / f32(n_steps)
	max_turn_per_step := 0.30 * ds

	x := from.x
	y := from.y
	th := from.theta
	v := clamp_f32(from.v + (4.5 - from.v) * 0.25, 2.5, 6.0)
	arc_cost: f32 = 0.0

	for s := 0; s < n_steps; s += 1 {
		err := wrap_angle(atan2_approx(ty - y, tx - x) - th)
		turn := clamp_f32(err * 0.65, -max_turn_per_step, max_turn_per_step)
		th = wrap_angle(th + turn)
		nx := x + ds * cos_approx(th)
		ny := y + ds * sin_approx(th)
		if !state_collision_free(w, nx, ny) {
			return State{}, 0.0, false
		}
		// Penalize sharp curvature slightly to prefer smooth minimum-energy trajectories
		arc_cost += ds * (1.0 + 0.18 * abs_f32(turn) / max_f32(ds, 0.01))
		x = nx
		y = ny
	}

	_ = dtheta
	return State{x, y, th, v}, arc_cost, true
}

// Checks whether a smooth Hermite/arc connection between states `a` and `b`
// is kinodynamically feasible (turning rate within curvature limit) and collision-free.
connect_kinodynamic :: proc "contextless" (w: ^World, a, b: State) -> (f32, bool) {
	dx := b.x - a.x
	dy := b.y - a.y
	dist := sqrt_f32(dx * dx + dy * dy)
	if dist < 0.2 || dist > 16.0 {
		return 0.0, false
	}

	chord_ang := atan2_approx(dy, dx)
	da := abs_f32(wrap_angle(chord_ang - a.theta))
	db := abs_f32(wrap_angle(b.theta - chord_ang))
	// Reject connections requiring tight turnaround exceeding bounded curvature
	if da + db > 1.25 || (da + db) > 0.34 * dist + 0.18 {
		return 0.0, false
	}

	// Evaluate cubic Hermite spline tangent interpolation and check collisions at 8 substeps
	t0x := cos_approx(a.theta) * dist
	t0y := sin_approx(a.theta) * dist
	t1x := cos_approx(b.theta) * dist
	t1y := sin_approx(b.theta) * dist

	prev_x := a.x
	prev_y := a.y
	total_len: f32 = 0.0

	steps :: 8
	for i := 1; i <= steps; i += 1 {
		t := f32(i) / f32(steps)
		t2 := t * t
		t3 := t2 * t
		h00 := 2.0 * t3 - 3.0 * t2 + 1.0
		h10 := t3 - 2.0 * t2 + t
		h01 := -2.0 * t3 + 3.0 * t2
		h11 := t3 - t2

		px := h00 * a.x + h10 * t0x + h01 * b.x + h11 * t1x
		py := h00 * a.y + h10 * t0y + h01 * b.y + h11 * t1y
		if !state_collision_free(w, px, py) {
			return 0.0, false
		}
		sx := px - prev_x
		sy := py - prev_y
		total_len += sqrt_f32(sx * sx + sy * sy)
		prev_x = px
		prev_y = py
	}

	// Add modest heading-alignment regularization
	cost := total_len + 0.18 * (da + db)
	return cost, true
}
