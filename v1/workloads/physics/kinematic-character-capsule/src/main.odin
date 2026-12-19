package main

g_world: CollisionWorld
g_ctrl:  CharacterController

mix64 :: proc "contextless" (h, v: u64) -> u64 {
	x := h ~ v
	x *= 0x100000001b3
	x ~= x >> 33
	x *= 0xff51afd7ed558ccd
	x ~= x >> 33
	return x
}

q_val :: proc "contextless" (v, scale: f64) -> u64 {
	s := v * scale
	q := i64(s >= 0.0 ? (s + 0.5) : (s - 0.5))
	return u64(q)
}

init_controller :: proc "contextless" (cc: ^CharacterController, pos: Vec3) {
	cc^ = CharacterController{
		pos           = pos,
		vel           = Vec3{0, 0, 0},
		radius        = 0.35,
		half_seg      = 0.55, // total capsule height = 2*(0.55+0.35) = 1.80 m
		step_height   = 0.28,
		max_slope_cos = 0.69465837, // cos(46 deg)
		grounded      = false,
		ground_normal = Vec3{0, 1, 0},
	}
}

build_obstacle_course :: proc "contextless" (w: ^CollisionWorld) {
	world_reset(w)
	// Base floor [-4, 28] x [-10, 10]
	world_add_box(w, Vec3{-4.0, -0.5, -10.0}, Vec3{28.0, 0.0, 10.0})

	// 1. 10-step staircase along +X from x=2.0..6.0 (rise=0.18, run=0.40)
	for s := 0; s < 10; s += 1 {
		x0 := 2.0 + f64(s) * 0.40
		y_top := f64(s + 1) * 0.18
		world_add_box(w, Vec3{x0, 0.0, -2.5}, Vec3{x0 + 0.40, y_top, 2.5})
	}
	// Upper landing
	world_add_box(w, Vec3{6.0, 0.0, -2.5}, Vec3{10.0, 1.80, 2.5})

	// 2. Walkable 26-deg ramp descending/ascending on Z=4 lane
	world_add_ramp_x(w, 2.0, 6.0, 0.0, 1.95, 3.0, 6.5)
	world_add_box(w, Vec3{6.0, 0.0, 3.0}, Vec3{10.0, 1.95, 6.5})

	// 3. Steep 62-deg non-walkable cliff wall blocking Z=-4 lane
	world_add_ramp_x(w, 12.0, 13.0, 0.0, 1.88, -8.0, -2.0)

	// 4. Acute 35-deg V-wedge wall corner near x=14..20, z=0..6
	world_add_angled_wall(w, 13.5, 0.5, 19.5, 3.2, 0.25, 0.0, 2.6)
	world_add_angled_wall(w, 13.5, 5.2, 19.5, 3.2, 0.25, 0.0, 2.6)

	// 5. Pillars along corridor
	world_add_box(w, Vec3{11.0, 0.0, -0.6}, Vec3{11.8, 2.5, 0.2})
	world_add_box(w, Vec3{15.5, 0.0, -1.5}, Vec3{16.3, 2.5, -0.7})
}

verify_character_physics :: proc "contextless" () -> u64 {
	dt :: 1.0 / 120.0
	build_obstacle_course(&g_world)

	// Test 1: Climb 10-step staircase smoothly to y_top = 1.80 (+ center offset 0.90 = 2.70)
	init_controller(&g_ctrl, Vec3{0.5, 0.905, 0.0})
	for s := 0; s < 300; s += 1 {
		controller_step(&g_world, &g_ctrl, Vec3{3.5, 0.0, 0.0}, dt)
	}
	if g_ctrl.pos.x < 6.5 || abs_f64(g_ctrl.pos.y - 2.70) > 0.04 {
		return 0xDEAD000800000010
	}
	if g_ctrl.steps_climbed < 6 {
		return 0xDEAD000800000011
	}

	// Test 2: Steep 62-deg cliff slope filter blocks ascent and slides sideways instead
	init_controller(&g_ctrl, Vec3{10.5, 0.905, -5.0})
	for s := 0; s < 240; s += 1 {
		controller_step(&g_world, &g_ctrl, Vec3{4.0, 0.0, 1.5}, dt)
	}
	if g_ctrl.pos.y > 1.30 {
		return 0xDEAD000800000020
	}

	// Test 3: Acute 35-deg wall-wedge crease sliding (must not snag or blow up)
	init_controller(&g_ctrl, Vec3{15.0, 0.905, 3.0})
	for s := 0; s < 240; s += 1 {
		controller_step(&g_world, &g_ctrl, Vec3{4.0, 0.0, 0.4}, dt)
	}
	if g_ctrl.pos.x < 17.5 || g_ctrl.pos.y < 0.85 || g_ctrl.pos.y > 1.05 {
		return 0xDEAD000800000030
	}

	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	err := verify_character_physics()
	if err != 0 do return err

	checksum: u64 = 0xcbf29ce484222325
	dt :: 1.0 / 120.0
	build_obstacle_course(&g_world)

	// Run 3 multi-waypoint navigation runs across ramps, stairs, pillars, and acute corners
	start_lanes := [3]f64{0.0, 4.6, -4.5}
	for run := 0; run < 3; run += 1 {
		init_controller(&g_ctrl, Vec3{0.5, 0.905, start_lanes[run]})
		for step := 0; step < 360; step += 1 {
			t := f64(step) * dt
			wx := 3.6 + 0.5 * cos_f64(2.1 * t + f64(run))
			wz := 1.4 * sin_f64(1.7 * t + 0.6 * f64(run))
			controller_step(&g_world, &g_ctrl, Vec3{wx, 0.0, wz}, dt)

			if (step % 12) == 0 {
				checksum = mix64(checksum, q_val(g_ctrl.pos.x, 1e6))
				checksum = mix64(checksum, q_val(g_ctrl.pos.y, 1e6))
				checksum = mix64(checksum, q_val(g_ctrl.pos.z, 1e6))
				checksum = mix64(checksum, q_val(g_ctrl.vel.x, 1e5))
				checksum = mix64(checksum, q_val(g_ctrl.vel.y, 1e5))
				checksum = mix64(checksum, q_val(g_ctrl.vel.z, 1e5))
				checksum = mix64(checksum, u64(g_ctrl.steps_climbed))
				checksum = mix64(checksum, u64(g_ctrl.slide_iters))
			}
		}
	}

	return checksum
}
