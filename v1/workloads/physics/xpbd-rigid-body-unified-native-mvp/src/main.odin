package main

g_world: XPBDWorld

fnv_u32 :: proc "contextless" (h: u64, v: u32) -> u64 {
	return (h ~ u64(v)) * 1099511628211
}

self_check :: proc "contextless" () -> u64 {
	world_reset(&g_world)
	// 1. Stacked boxes on ground
	b0 := world_add_box(&g_world, Vec3{0, 0.51, 0}, Vec3{0.5, 0.5, 0.5}, 2.0, 0.6, 0.0)
	b1 := world_add_box(&g_world, Vec3{0, 1.52, 0}, Vec3{0.5, 0.5, 0.5}, 2.0, 0.6, 0.0)

	// 2. Articulated pendulum link
	anc := world_add_box(&g_world, Vec3{4.0, 4.0, 0}, Vec3{0.2, 0.2, 0.2}, 0.0, 0.5, 0.0)
	arm := world_add_box(&g_world, Vec3{4.8, 4.0, 0}, Vec3{0.6, 0.15, 0.15}, 1.5, 0.5, 0.0)
	world_add_joint(&g_world, .Hinge, anc, arm, Vec3{4.2, 4.0, 0}, Vec3{4.2, 4.0, 0}, Vec3{0, 0, 1}, 0, 1e-6, 1e-6)

	for f := 0; f < 30; f += 1 {
		step_xpbd_world(&g_world, 1.0/60.0, 8)
	}
	if g_world.bodies[b0].pos[1] < 0.42 || g_world.bodies[b0].pos[1] > 0.60 { return 0xDEAD0001 }
	if g_world.bodies[b1].pos[1] < 1.38 || g_world.bodies[b1].pos[1] > 1.65 { return 0xDEAD0002 }

	pA := g_world.bodies[anc].pos + quat_rotate_vec(g_world.bodies[anc].rot, g_world.joints[0].local_a)
	pB := g_world.bodies[arm].pos + quat_rotate_vec(g_world.bodies[arm].rot, g_world.joints[0].local_b)
	if v3_len(pA - pB) > 0.06 { return 0xDEAD0003 }
	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	sc := self_check()
	if sc != 0 {
		return sc
	}

	world_reset(&g_world)

	// Build a unified compound scene:
	// 1. Hinged seesaw plank balanced on a static fulcrum block
	fulcrum := world_add_box(&g_world, Vec3{0, 0.4, 0}, Vec3{0.25, 0.4, 0.4}, 0.0, 0.6, 0.1)
	plank := world_add_box(&g_world, Vec3{0, 0.92, 0}, Vec3{2.4, 0.1, 0.45}, 4.0, 0.6, 0.1)
	world_add_joint(&g_world, .Hinge, fulcrum, plank, Vec3{0, 0.85, 0}, Vec3{0, 0.85, 0}, Vec3{0, 0, 1}, 0, 2e-6, 2e-6)

	// 2. Stack of rigid crates on the right half of the seesaw and beside it
	for r := 0; r < 3; r += 1 {
		for c := 0; c < 3 - r; c += 1 {
			x := 2.6 + f32(c)*0.65 + f32(r)*0.32
			y := 0.32 + f32(r)*0.62
			world_add_box(&g_world, Vec3{x, y, 0}, Vec3{0.28, 0.28, 0.28}, 1.2, 0.55, 0.15)
		}
	}

	// 3. Articulated 3-link crane chain + soft compliant cable suspending a heavy wrecking ball
	crane := world_add_box(&g_world, Vec3{-2.2, 5.2, 0}, Vec3{0.25, 0.25, 0.25}, 0.0, 0.4, 0.0)
	l0 := world_add_box(&g_world, Vec3{-1.4, 5.2, 0}, Vec3{0.45, 0.12, 0.12}, 1.2, 0.4, 0.1)
	l1 := world_add_box(&g_world, Vec3{-0.5, 5.2, 0}, Vec3{0.45, 0.12, 0.12}, 1.2, 0.4, 0.1)
	ball := world_add_sphere(&g_world, Vec3{0.9, 4.9, 0}, 0.48, 8.0, 0.35, 0.45)

	world_add_joint(&g_world, .BallSocket, crane, l0, Vec3{-1.95, 5.2, 0}, Vec3{-1.95, 5.2, 0}, Vec3{0, 0, 1}, 0, 1e-6, 0)
	world_add_joint(&g_world, .BallSocket, l0, l1, Vec3{-0.95, 5.2, 0}, Vec3{-0.95, 5.2, 0}, Vec3{0, 0, 1}, 0, 1e-6, 0)
	world_add_joint(&g_world, .SoftTether, l1, ball, Vec3{-0.05, 5.2, 0}, Vec3{0.55, 5.0, 0}, Vec3{0, 0, 1}, 0.85, 8e-4, 0)

	// Drop a heavy counterweight sphere onto the left side of the seesaw
	world_add_sphere(&g_world, Vec3{-1.8, 3.2, 0}, 0.42, 6.5, 0.5, 0.3)

	for f := 0; f < 130; f += 1 {
		step_xpbd_world(&g_world, 1.0/60.0, 8)
	}

	h: u64 = 14695981039346656037
	for i: i32 = 0; i < g_world.n_bodies; i += 1 {
		b := &g_world.bodies[i]
		h = fnv_u32(h, transmute(u32)b.pos[0])
		h = fnv_u32(h, transmute(u32)b.pos[1])
		h = fnv_u32(h, transmute(u32)b.pos[2])
		h = fnv_u32(h, transmute(u32)b.vel[0])
		h = fnv_u32(h, transmute(u32)b.vel[1])
		h = fnv_u32(h, transmute(u32)b.vel[2])
		h = fnv_u32(h, transmute(u32)b.rot[0])
		h = fnv_u32(h, transmute(u32)b.rot[1])
		h = fnv_u32(h, transmute(u32)b.rot[2])
		h = fnv_u32(h, transmute(u32)b.rot[3])
	}
	h = fnv_u32(h, g_world.total_solver_steps)
	return h
}
