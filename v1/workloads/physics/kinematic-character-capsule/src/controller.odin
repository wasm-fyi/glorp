package main

CharacterController :: struct {
	pos:            Vec3,
	vel:            Vec3,
	radius:         f64,
	half_seg:       f64,
	step_height:    f64,
	max_slope_cos:  f64, // e.g. cos(46 deg) ~ 0.6946
	grounded:       bool,
	ground_normal:  Vec3,
	steps_climbed:  int,
	slide_iters:    int,
}

clip_velocity :: proc "contextless" (vel, normal: Vec3, overbounce: f64) -> Vec3 {
	backoff := v_dot(vel, normal)
	if backoff < 0.0 {
		backoff *= overbounce
	} else {
		backoff /= overbounce
	}
	out := v_sub(vel, v_scale(normal, backoff))
	// Guard tiny drift back into plane
	adjust := v_dot(out, normal)
	if adjust < 0.0 {
		out = v_sub(out, v_scale(normal, adjust))
	}
	return out
}

// Depenetrates capsule out of minor numerical overlaps using shallowest push-out plane.
depenetrate_capsule :: proc "contextless" (w: ^CollisionWorld, pos: Vec3, radius, half_seg: f64) -> Vec3 {
	p := pos
	for pass := 0; pass < 4; pass += 1 {
		moved := false
		for bi := 0; bi < w.num_brushes; bi += 1 {
			b := &w.brushes[bi]
			if p.x + radius < b.bmin.x || p.x - radius > b.bmax.x ||
			   p.y + radius + half_seg < b.bmin.y || p.y - radius - half_seg > b.bmax.y ||
			   p.z + radius < b.bmin.z || p.z - radius > b.bmax.z {
				continue
			}
			max_d: f64 = -1e30
			best_n := Vec3{0, 1, 0}
			inside := true
			for pi := 0; pi < b.num_planes; pi += 1 {
				pl := b.planes[pi]
				d_exp := pl.d + radius + half_seg * abs_f64(pl.n.y)
				dist := v_dot(p, pl.n) - d_exp
				if dist >= -1e-6 {
					inside = false
					break
				}
				if dist > max_d {
					max_d = dist
					best_n = pl.n
				}
			}
			if inside && max_d < -1e-6 {
				p = v_add(p, v_scale(best_n, -max_d + CAPSULE_SKIN))
				moved = true
			}
		}
		if !moved do break
	}
	return p
}

probe_ground :: proc "contextless" (w: ^CollisionWorld, cc: ^CharacterController) {
	end := Vec3{cc.pos.x, cc.pos.y - 0.03, cc.pos.z}
	tr := world_sweep_capsule(w, cc.pos, end, cc.radius, cc.half_seg)
	if tr.hit && tr.normal.y >= cc.max_slope_cos {
		cc.grounded = true
		cc.ground_normal = tr.normal
	} else {
		cc.grounded = false
		cc.ground_normal = Vec3{0, 1, 0}
	}
}

// Core iterative collide-and-slide with crease-line projection for acute corners & slope blocking.
collide_and_slide :: proc "contextless" (
	w: ^CollisionWorld,
	pos_in, vel_in: Vec3,
	radius, half_seg, max_slope_cos: f64,
	dt: f64,
	block_steep_climb: bool,
) -> (Vec3, Vec3, int, bool) {
	pos := pos_in
	vel := vel_in
	primal_vel := vel_in
	planes: [5]Vec3
	num_planes := 0
	iters_used := 0
	hit_any := false

	time_left := dt
	for bump := 0; bump < 4; bump += 1 {
		if v_len_sq(vel) < 1e-16 || time_left <= 1e-9 do break
		iters_used += 1

		end := v_add(pos, v_scale(vel, time_left))
		tr := world_sweep_capsule(w, pos, end, radius, half_seg)
		if tr.start_solid {
			pos = depenetrate_capsule(w, pos, radius, half_seg)
			tr = world_sweep_capsule(w, pos, end, radius, half_seg)
			if tr.all_solid {
				vel = Vec3{0, 0, 0}
				break
			}
		}

		if tr.fraction > 0.0 {
			pos = tr.end_pos
		}
		if !tr.hit || tr.fraction >= 1.0 - 1e-9 {
			break
		}

		hit_any = true
		time_left -= time_left * tr.fraction

		n := tr.normal
		// Slope filter: if hitting a steep non-walkable wall/slope while moving up/horizontally,
		// project out the upward climb component so character cannot climb steep cliffs.
		if block_steep_climb && n.y > 0.0 && n.y < max_slope_cos {
			horiz := Vec3{n.x, 0.0, n.z}
			if v_len_sq(horiz) > 1e-12 {
				n = v_norm(horiz)
			}
		}

		// Deduplicate plane normal
		dup := false
		for i := 0; i < num_planes; i += 1 {
			if v_dot(n, planes[i]) > 0.999 {
				vel = v_add(vel, v_scale(n, 1e-4))
				dup = true
				break
			}
		}
		if dup do continue

		if num_planes < 5 {
			planes[num_planes] = n
			num_planes += 1
		}

		// Clip velocity against all active constraint planes, handling 2-plane creases & 3-plane corners
		new_vel := vel
		solved := false
		for i := 0; i < num_planes; i += 1 {
			if v_dot(new_vel, planes[i]) >= 0.0 do continue
			cand := clip_velocity(new_vel, planes[i], 1.001)

			// Verify cand against all prior planes
			ok_all := true
			for j := 0; j < num_planes; j += 1 {
				if j == i do continue
				if v_dot(cand, planes[j]) < -1e-6 {
					// 2-plane crease intersection line: d = cross(planes[i], planes[j])
					crease := v_cross(planes[i], planes[j])
					if v_len_sq(crease) > 1e-12 {
						dir := v_norm(crease)
						cand2 := v_scale(dir, v_dot(vel, dir))

						// Check against any 3rd plane (triple corner -> stop)
						ok_third := true
						for k := 0; k < num_planes; k += 1 {
							if k == i || k == j do continue
							if v_dot(cand2, planes[k]) < -1e-6 {
								ok_third = false
								break
							}
						}
						if !ok_third {
							new_vel = Vec3{0, 0, 0}
							solved = true
							break
						}
						cand = cand2
					} else {
						ok_all = false
						break
					}
				}
			}
			if solved do break
			if ok_all {
				new_vel = cand
				solved = true
				break
			}
		}

		if !solved {
			new_vel = Vec3{0, 0, 0}
		}

		// Prevent backward bouncing out of acute corners
		if v_dot(new_vel, primal_vel) <= 0.0 {
			vel = Vec3{0, 0, 0}
			break
		}
		vel = new_vel
	}

	return pos, vel, iters_used, hit_any
}

// Moves character along wish_vel with stair step-up, slope filter, and step-down grounding.
controller_step :: proc "contextless" (w: ^CollisionWorld, cc: ^CharacterController, wish_vel: Vec3, dt: f64) {
	cc.pos = depenetrate_capsule(w, cc.pos, cc.radius, cc.half_seg)
	probe_ground(w, cc)

	if cc.grounded {
		cc.vel = Vec3{wish_vel.x, max_f64(0.0, wish_vel.y), wish_vel.z}
		// Project horizontal wish velocity onto walkable ground plane
		if cc.ground_normal.y >= cc.max_slope_cos && cc.ground_normal.y < 0.9999 {
			horiz_spd := sqrt_f64(cc.vel.x*cc.vel.x + cc.vel.z*cc.vel.z)
			sloped := clip_velocity(cc.vel, cc.ground_normal, 1.0)
			if v_len_sq(sloped) > 1e-12 {
				cc.vel = v_scale(v_norm(sloped), horiz_spd)
			}
		}
	} else {
		cc.vel.x = wish_vel.x
		cc.vel.z = wish_vel.z
		cc.vel.y -= 18.0 * dt
	}

	start_pos := cc.pos
	start_vel := cc.vel

	// 1. Plain collide-and-slide
	plain_pos, plain_vel, iters, hit_any := collide_and_slide(
		w, start_pos, start_vel, cc.radius, cc.half_seg, cc.max_slope_cos, dt, cc.grounded,
	)
	cc.slide_iters += iters

	best_pos := plain_pos
	best_vel := plain_vel

	// 2. If grounded (or near floor) and collided, try stair step-up -> forward slide -> step-down
	if cc.grounded && hit_any && cc.step_height > 0.0 {
		up_end := Vec3{start_pos.x, start_pos.y + cc.step_height, start_pos.z}
		tr_up := world_sweep_capsule(w, start_pos, up_end, cc.radius, cc.half_seg)
		if !tr_up.start_solid && tr_up.fraction > 0.05 {
			step_vel := Vec3{start_vel.x, 0.0, start_vel.z}
			step_pos, step_out_vel, iters2, _ := collide_and_slide(
				w, tr_up.end_pos, step_vel, cc.radius, cc.half_seg, cc.max_slope_cos, dt, true,
			)
			cc.slide_iters += iters2

			// Sweep back down onto stair tread
			down_dist := (step_pos.y - start_pos.y) + 0.02
			down_end := Vec3{step_pos.x, step_pos.y - down_dist, step_pos.z}
			tr_down := world_sweep_capsule(w, step_pos, down_end, cc.radius, cc.half_seg)
			if !tr_down.start_solid && tr_down.hit && tr_down.normal.y >= cc.max_slope_cos {
				cand_pos := tr_down.end_pos
				plain_dx := plain_pos.x - start_pos.x
				plain_dz := plain_pos.z - start_pos.z
				cand_dx := cand_pos.x - start_pos.x
				cand_dz := cand_pos.z - start_pos.z
				if (cand_dx*cand_dx + cand_dz*cand_dz) > (plain_dx*plain_dx + plain_dz*plain_dz) + 1e-6 {
					best_pos = cand_pos
					best_vel = step_out_vel
					cc.steps_climbed += 1
				}
			}
		}
	}

	// 3. Smooth stair step-down snap if previously grounded and still within step_height above walkable floor
	if cc.grounded && best_vel.y <= 0.05 {
		snap_end := Vec3{best_pos.x, best_pos.y - cc.step_height, best_pos.z}
		tr_snap := world_sweep_capsule(w, best_pos, snap_end, cc.radius, cc.half_seg)
		if tr_snap.hit && !tr_snap.start_solid && tr_snap.normal.y >= cc.max_slope_cos {
			best_pos = tr_snap.end_pos
		}
	}

	cc.pos = best_pos
	cc.vel = best_vel
	probe_ground(w, cc)
}
