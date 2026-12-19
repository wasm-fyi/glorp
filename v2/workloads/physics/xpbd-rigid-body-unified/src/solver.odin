package main

XPBDWorld :: struct {
	bodies:       [MAX_BODIES]RigidBody,
	n_bodies:     i32,
	joints:       [MAX_JOINTS]JointConstraint,
	n_joints:     i32,
	contacts:     [MAX_CONTACTS]ContactConstraint,
	n_contacts:   i32,
	gravity:      Vec3,
	total_solver_steps: u32,
}

world_reset :: proc "contextless" (w: ^XPBDWorld) {
	w.n_bodies = 0
	w.n_joints = 0
	w.n_contacts = 0
	w.gravity = Vec3{0, -9.81, 0}
	w.total_solver_steps = 0
}

world_add_sphere :: proc "contextless" (w: ^XPBDWorld, pos: Vec3, radius, mass, fric, rest: f32) -> i32 {
	if w.n_bodies >= MAX_BODIES { return -1 }
	idx := w.n_bodies
	w.n_bodies += 1
	inv_m: f32 = 0
	inv_i := Vec3{0, 0, 0}
	if mass > 0 {
		inv_m = 1.0 / mass
		iv := 0.4 * mass * radius * radius
		inv_i = Vec3{1/iv, 1/iv, 1/iv}
	}
	w.bodies[idx] = RigidBody{
		pos               = pos,
		prev_pos          = pos,
		rot               = quat_identity(),
		prev_rot          = quat_identity(),
		inv_mass          = inv_m,
		inv_inertia_local = inv_i,
		half_extents      = Vec3{radius, radius, radius},
		radius            = radius,
		friction          = fric,
		restitution       = rest,
		shape             = .Sphere,
	}
	return idx
}

world_add_box :: proc "contextless" (w: ^XPBDWorld, pos: Vec3, half: Vec3, mass, fric, rest: f32) -> i32 {
	if w.n_bodies >= MAX_BODIES { return -1 }
	idx := w.n_bodies
	w.n_bodies += 1
	inv_m: f32 = 0
	inv_i := Vec3{0, 0, 0}
	if mass > 0 {
		inv_m = 1.0 / mass
		sx, sy, sz := 2*half[0], 2*half[1], 2*half[2]
		ix := (mass / 12.0) * (sy*sy + sz*sz)
		iy := (mass / 12.0) * (sx*sx + sz*sz)
		iz := (mass / 12.0) * (sx*sx + sy*sy)
		inv_i = Vec3{1/ix, 1/iy, 1/iz}
	}
	w.bodies[idx] = RigidBody{
		pos               = pos,
		prev_pos          = pos,
		rot               = quat_identity(),
		prev_rot          = quat_identity(),
		inv_mass          = inv_m,
		inv_inertia_local = inv_i,
		half_extents      = half,
		radius            = v3_len(half),
		friction          = fric,
		restitution       = rest,
		shape             = .Box,
	}
	return idx
}

world_add_joint :: proc "contextless" (
	w: ^XPBDWorld, kind: JointKind,
	bA, bB: i32, world_anchor_a, world_anchor_b: Vec3,
	axis_world: Vec3, rest_len, compliance, ang_comp: f32,
) {
	if w.n_joints >= MAX_JOINTS { return }
	j := &w.joints[w.n_joints]
	w.n_joints += 1

	bodyA := &w.bodies[bA]
	locA := quat_inv_rotate_vec(bodyA.rot, world_anchor_a - bodyA.pos)
	axA := quat_inv_rotate_vec(bodyA.rot, axis_world)

	locB := world_anchor_b
	axB := axis_world
	if bB >= 0 {
		bodyB := &w.bodies[bB]
		locB = quat_inv_rotate_vec(bodyB.rot, world_anchor_b - bodyB.pos)
		axB = quat_inv_rotate_vec(bodyB.rot, axis_world)
	}

	j^ = JointConstraint{
		kind       = kind,
		body_a     = bA,
		body_b     = bB,
		local_a    = locA,
		local_b    = locB,
		axis_a     = axA,
		axis_b     = axB,
		rest_len   = rest_len,
		compliance = compliance,
		ang_comp   = ang_comp,
	}
}

closest_point_on_box :: proc "contextless" (b: ^RigidBody, p: Vec3) -> (Vec3, Vec3, f32) {
	local := quat_inv_rotate_vec(b.rot, p - b.pos)
	h := b.half_extents
	clamped := Vec3{
		clampf(local[0], -h[0], h[0]),
		clampf(local[1], -h[1], h[1]),
		clampf(local[2], -h[2], h[2]),
	}
	diff := local - clamped
	if diff[0] != 0 || diff[1] != 0 || diff[2] != 0 {
		d := v3_len(diff)
		n_world := quat_rotate_vec(b.rot, v3_norm(diff))
		w_closest := b.pos + quat_rotate_vec(b.rot, clamped)
		return w_closest, n_world, d
	}
	dx := h[0] - absf(local[0])
	dy := h[1] - absf(local[1])
	dz := h[2] - absf(local[2])
	n_local := Vec3{0, 1, 0}
	pen: f32 = dy
	if dx <= dy && dx <= dz {
		pen = dx
		if local[0] >= 0 {
			n_local = Vec3{1, 0, 0}; local[0] = h[0]
		} else {
			n_local = Vec3{-1, 0, 0}; local[0] = -h[0]
		}
	} else if dy <= dz {
		pen = dy
		if local[1] >= 0 {
			n_local = Vec3{0, 1, 0}; local[1] = h[1]
		} else {
			n_local = Vec3{0, -1, 0}; local[1] = -h[1]
		}
	} else {
		pen = dz
		if local[2] >= 0 {
			n_local = Vec3{0, 0, 1}; local[2] = h[2]
		} else {
			n_local = Vec3{0, 0, -1}; local[2] = -h[2]
		}
	}
	return b.pos + quat_rotate_vec(b.rot, local), quat_rotate_vec(b.rot, n_local), -pen
}

push_contact :: proc "contextless" (w: ^XPBDWorld, idxA, idxB: i32, ptA, ptB, normal: Vec3, pen: f32) {
	if w.n_contacts >= MAX_CONTACTS { return }
	bA := &w.bodies[idxA]
	locA := quat_inv_rotate_vec(bA.rot, ptA - bA.pos)
	locB := ptB
	fric := bA.friction
	rest := bA.restitution
	vA := bA.vel + v3_cross(bA.omega, ptA - bA.pos)
	vB := Vec3{0, 0, 0}
	if idxB >= 0 {
		bB := &w.bodies[idxB]
		locB = quat_inv_rotate_vec(bB.rot, ptB - bB.pos)
		fric = 0.5 * (bA.friction + bB.friction)
		rest = maxf(bA.restitution, bB.restitution)
		vB = bB.vel + v3_cross(bB.omega, ptB - bB.pos)
	}
	w.contacts[w.n_contacts] = ContactConstraint{
		body_a      = idxA,
		body_b      = idxB,
		local_a     = locA,
		local_b     = locB,
		normal      = normal,
		pen         = pen,
		friction    = fric,
		restitution = rest,
		pre_vn      = v3_dot(vA - vB, normal),
	}
	w.n_contacts += 1
}

collect_contacts :: proc "contextless" (w: ^XPBDWorld) {
	w.n_contacts = 0
	for i: i32 = 0; i < w.n_bodies; i += 1 {
		body_update_aabb(&w.bodies[i], 0.02)
	}

	// Ground plane y = 0 contacts
	up := Vec3{0, 1, 0}
	for i: i32 = 0; i < w.n_bodies; i += 1 {
		b := &w.bodies[i]
		if b.inv_mass == 0 { continue }
		if b.shape == .Sphere {
			if b.pos[1] - b.radius < 0 {
				ptA := b.pos - Vec3{0, b.radius, 0}
				ptB := Vec3{ptA[0], 0, ptA[2]}
				push_contact(w, i, -1, ptA, ptB, up, b.radius - b.pos[1])
			}
		} else {
			h := b.half_extents
			for sx := -1; sx <= 1; sx += 2 {
				for sy := -1; sy <= 1; sy += 2 {
					for sz := -1; sz <= 1; sz += 2 {
						lv := Vec3{f32(sx) * h[0], f32(sy) * h[1], f32(sz) * h[2]}
						wp := b.pos + quat_rotate_vec(b.rot, lv)
						if wp[1] < 0 {
							push_contact(w, i, -1, wp, Vec3{wp[0], 0, wp[2]}, up, -wp[1])
						}
					}
				}
			}
		}
	}

	// Pairwise broadphase via SIMD128 4-wide AABB overlap + narrowphase
	for i: i32 = 0; i < w.n_bodies; i += 1 {
		a := &w.bodies[i]
		j := i + 1
		for j + 3 < w.n_bodies {
			bminx := F32x4{w.bodies[j].aabb_min[0], w.bodies[j+1].aabb_min[0], w.bodies[j+2].aabb_min[0], w.bodies[j+3].aabb_min[0]}
			bminy := F32x4{w.bodies[j].aabb_min[1], w.bodies[j+1].aabb_min[1], w.bodies[j+2].aabb_min[1], w.bodies[j+3].aabb_min[1]}
			bminz := F32x4{w.bodies[j].aabb_min[2], w.bodies[j+1].aabb_min[2], w.bodies[j+2].aabb_min[2], w.bodies[j+3].aabb_min[2]}
			bmaxx := F32x4{w.bodies[j].aabb_max[0], w.bodies[j+1].aabb_max[0], w.bodies[j+2].aabb_max[0], w.bodies[j+3].aabb_max[0]}
			bmaxy := F32x4{w.bodies[j].aabb_max[1], w.bodies[j+1].aabb_max[1], w.bodies[j+2].aabb_max[1], w.bodies[j+3].aabb_max[1]}
			bmaxz := F32x4{w.bodies[j].aabb_max[2], w.bodies[j+1].aabb_max[2], w.bodies[j+2].aabb_max[2], w.bodies[j+3].aabb_max[2]}
			hits := aabb_overlap_4(a.aabb_min, a.aabb_max, bminx, bminy, bminz, bmaxx, bmaxy, bmaxz)
			for lane: i32 = 0; lane < 4; lane += 1 {
				if hits[lane] {
					narrowphase_pair(w, i, j + lane)
				}
			}
			j += 4
		}
		for ; j < w.n_bodies; j += 1 {
			b := &w.bodies[j]
			if a.aabb_max[0] >= b.aabb_min[0] && a.aabb_min[0] <= b.aabb_max[0] &&
			   a.aabb_max[1] >= b.aabb_min[1] && a.aabb_min[1] <= b.aabb_max[1] &&
			   a.aabb_max[2] >= b.aabb_min[2] && a.aabb_min[2] <= b.aabb_max[2] {
				narrowphase_pair(w, i, j)
			}
		}
	}
}

narrowphase_pair :: proc "contextless" (w: ^XPBDWorld, i, j: i32) {
	a := &w.bodies[i]
	b := &w.bodies[j]
	if a.inv_mass == 0 && b.inv_mass == 0 { return }

	if a.shape == .Sphere && b.shape == .Sphere {
		delta := a.pos - b.pos
		d := v3_len(delta)
		sum_r := a.radius + b.radius
		if d < sum_r {
			n := v3_norm(delta)
			ptA := a.pos - n * a.radius
			ptB := b.pos + n * b.radius
			push_contact(w, i, j, ptA, ptB, n, sum_r - d)
		}
	} else if a.shape == .Sphere && b.shape == .Box {
		closest, n_from_b, sd := closest_point_on_box(b, a.pos)
		if sd < a.radius {
			ptA := a.pos - n_from_b * a.radius
			push_contact(w, i, j, ptA, closest, n_from_b, a.radius - sd)
		}
	} else if a.shape == .Box && b.shape == .Sphere {
		closest, n_from_a, sd := closest_point_on_box(a, b.pos)
		if sd < b.radius {
			ptB := b.pos - n_from_a * b.radius
			push_contact(w, i, j, closest, ptB, -n_from_a, b.radius - sd)
		}
	} else {
		// Box-Box SAT: find minimum-penetration separating axis (6 face + 9 edge-cross axes)
		mA := quat_to_mat3(a.rot)
		mB := quat_to_mat3(b.rot)
		axesA := [3]Vec3{
			Vec3{mA[0], mA[3], mA[6]},
			Vec3{mA[1], mA[4], mA[7]},
			Vec3{mA[2], mA[5], mA[8]},
		}
		axesB := [3]Vec3{
			Vec3{mB[0], mB[3], mB[6]},
			Vec3{mB[1], mB[4], mB[7]},
			Vec3{mB[2], mB[5], mB[8]},
		}
		d_center := a.pos - b.pos
		hA := a.half_extents
		hB := b.half_extents

		best_pen: f32 = 1e9
		best_axis := Vec3{0, 1, 0}

		// Test 3 face axes of A
		for k := 0; k < 3; k += 1 {
			ax := axesA[k]
			rA := hA[k]
			rB := hB[0]*absf(v3_dot(ax, axesB[0])) + hB[1]*absf(v3_dot(ax, axesB[1])) + hB[2]*absf(v3_dot(ax, axesB[2]))
			dist := absf(v3_dot(d_center, ax))
			pen := (rA + rB) - dist
			if pen <= 0 { return }
			if pen < best_pen {
				best_pen = pen
				best_axis = ax if v3_dot(d_center, ax) >= 0 else -ax
			}
		}

		// Test 3 face axes of B
		for k := 0; k < 3; k += 1 {
			ax := axesB[k]
			rB := hB[k]
			rA := hA[0]*absf(v3_dot(ax, axesA[0])) + hA[1]*absf(v3_dot(ax, axesA[1])) + hA[2]*absf(v3_dot(ax, axesA[2]))
			dist := absf(v3_dot(d_center, ax))
			pen := (rA + rB) - dist
			if pen <= 0 { return }
			if pen < best_pen {
				best_pen = pen
				best_axis = ax if v3_dot(d_center, ax) >= 0 else -ax
			}
		}

		// Test 9 edge-cross axes (bias slightly toward face axes to keep stack contacts stable)
		for ia := 0; ia < 3; ia += 1 {
			for ib := 0; ib < 3; ib += 1 {
				c := v3_cross(axesA[ia], axesB[ib])
				cl := v3_len(c)
				if cl < 1e-4 { continue }
				ax := c * (f32(1.0) / cl)
				rA := hA[0]*absf(v3_dot(ax, axesA[0])) + hA[1]*absf(v3_dot(ax, axesA[1])) + hA[2]*absf(v3_dot(ax, axesA[2]))
				rB := hB[0]*absf(v3_dot(ax, axesB[0])) + hB[1]*absf(v3_dot(ax, axesB[1])) + hB[2]*absf(v3_dot(ax, axesB[2]))
				dist := absf(v3_dot(d_center, ax))
				pen := (rA + rB) - dist
				if pen <= 0 { return }
				if pen*1.05 < best_pen {
					best_pen = pen
					best_axis = ax if v3_dot(d_center, ax) >= 0 else -ax
				}
			}
		}

		// Emit manifold contacts using best_axis (points from B toward A)
		// Check A's corners inside B (within 1e-3 slack) and B's corners inside A
		emitted := false
		for sx := -1; sx <= 1; sx += 2 {
			for sy := -1; sy <= 1; sy += 2 {
				for sz := -1; sz <= 1; sz += 2 {
					lv := Vec3{f32(sx) * hA[0], f32(sy) * hA[1], f32(sz) * hA[2]}
					wv := a.pos + quat_rotate_vec(a.rot, lv)
					locB := quat_inv_rotate_vec(b.rot, wv - b.pos)
					if absf(locB[0]) <= hB[0] + 1e-3 && absf(locB[1]) <= hB[1] + 1e-3 && absf(locB[2]) <= hB[2] + 1e-3 {
						ptB := wv + best_axis * best_pen
						push_contact(w, i, j, wv, ptB, best_axis, best_pen)
						emitted = true
					}
				}
			}
		}
		for sx := -1; sx <= 1; sx += 2 {
			for sy := -1; sy <= 1; sy += 2 {
				for sz := -1; sz <= 1; sz += 2 {
					lv := Vec3{f32(sx) * hB[0], f32(sy) * hB[1], f32(sz) * hB[2]}
					wv := b.pos + quat_rotate_vec(b.rot, lv)
					locA := quat_inv_rotate_vec(a.rot, wv - a.pos)
					if absf(locA[0]) <= hA[0] + 1e-3 && absf(locA[1]) <= hA[1] + 1e-3 && absf(locA[2]) <= hA[2] + 1e-3 {
						ptA := wv - best_axis * best_pen
						push_contact(w, i, j, ptA, wv, best_axis, best_pen)
						emitted = true
					}
				}
			}
		}
		if !emitted {
			// Fallback center-axis contact for edge-edge crosses
			ptA := a.pos - best_axis * (best_pen * 0.5)
			ptB := a.pos + best_axis * (best_pen * 0.5)
			push_contact(w, i, j, ptA, ptB, best_axis, best_pen)
		}
	}
}

step_xpbd_world :: proc "contextless" (w: ^XPBDWorld, frame_dt: f32, substeps: i32) {
	dt := frame_dt / f32(substeps)
	inv_dt := 1.0 / dt
	inv_dt2 := inv_dt * inv_dt

	for s: i32 = 0; s < substeps; s += 1 {
		collect_contacts(w)

		// 1. Predict poses
		for i: i32 = 0; i < w.n_bodies; i += 1 {
			b := &w.bodies[i]
			if b.inv_mass == 0 { continue }
			b.prev_pos = b.pos
			b.prev_rot = b.rot
			b.vel += w.gravity * dt
			b.pos += b.vel * dt
			half := f32(0.5) * dt
			dq := Quat{b.omega[0] * half, b.omega[1] * half, b.omega[2] * half, 0}
			b.rot = quat_norm(b.rot + quat_mul(dq, b.rot))
		}

		// Reset Lagrange multipliers for this substep
		for j: i32 = 0; j < w.n_joints; j += 1 {
			w.joints[j].lambda_pos = 0
			w.joints[j].lambda_ang = 0
		}
		for c: i32 = 0; c < w.n_contacts; c += 1 {
			w.contacts[c].lambda_n = 0
			w.contacts[c].lambda_t = 0
		}

		// 2. Unified positional XPBD solve (contacts + joints + soft tethers)
		for c: i32 = 0; c < w.n_contacts; c += 1 {
			solve_contact_xpbd(&w.bodies, &w.contacts[c], inv_dt2)
		}
		for j: i32 = 0; j < w.n_joints; j += 1 {
			solve_joint_xpbd(&w.bodies, &w.joints[j], inv_dt2)
		}
		w.total_solver_steps += 1

		// 3. Derive velocities from position & orientation changes
		for i: i32 = 0; i < w.n_bodies; i += 1 {
			b := &w.bodies[i]
			if b.inv_mass == 0 { continue }
			b.vel = (b.pos - b.prev_pos) * inv_dt
			dq := quat_mul(b.rot, quat_conj(b.prev_rot))
			scale := (f32(2.0) * inv_dt) if dq[3] >= 0 else (-f32(2.0) * inv_dt)
			b.omega = Vec3{dq[0] * scale, dq[1] * scale, dq[2] * scale}
		}

		// 4. Velocity-level restitution & dynamic damping
		for c: i32 = 0; c < w.n_contacts; c += 1 {
			ct := &w.contacts[c]
			if ct.lambda_n <= 0 || ct.pre_vn >= -0.8 { continue }
			bA := &w.bodies[ct.body_a]
			rA := quat_rotate_vec(bA.rot, ct.local_a)
			vA := bA.vel + v3_cross(bA.omega, rA)
			vB := Vec3{0, 0, 0}
			rB := Vec3{0, 0, 0}
			bB: ^RigidBody = nil
			if ct.body_b >= 0 {
				bB = &w.bodies[ct.body_b]
				rB = quat_rotate_vec(bB.rot, ct.local_b)
				vB = bB.vel + v3_cross(bB.omega, rB)
			}
			vn := v3_dot(vA - vB, ct.normal)
			target_vn := -ct.restitution * ct.pre_vn
			dv := target_vn - vn
			if dv > 0 {
				wA := body_generalized_inv_mass(bA, rA, ct.normal)
				wB := body_generalized_inv_mass(bB, rB, ct.normal) if bB != nil else f32(0)
				if wA + wB > 1e-9 {
					imp := ct.normal * (dv / (wA + wB))
					if bA.inv_mass > 0 {
						bA.vel += imp * bA.inv_mass
						tauA := quat_inv_rotate_vec(bA.rot, v3_cross(rA, imp))
						bA.omega += quat_rotate_vec(bA.rot, Vec3{tauA[0]*bA.inv_inertia_local[0], tauA[1]*bA.inv_inertia_local[1], tauA[2]*bA.inv_inertia_local[2]})
					}
					if bB != nil && bB.inv_mass > 0 {
						bB.vel -= imp * bB.inv_mass
						tauB := quat_inv_rotate_vec(bB.rot, v3_cross(rB, imp))
						bB.omega -= quat_rotate_vec(bB.rot, Vec3{tauB[0]*bB.inv_inertia_local[0], tauB[1]*bB.inv_inertia_local[1], tauB[2]*bB.inv_inertia_local[2]})
					}
				}
			}
		}
	}
}
