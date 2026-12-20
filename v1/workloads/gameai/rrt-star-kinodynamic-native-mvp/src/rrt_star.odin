package main

PlanResult :: struct {
	nodes_used:     i32,
	rewire_count:   u32,
	parent_improve: u32,
	goal_found:     bool,
	initial_cost:   f32,
	best_cost:      f32,
	smoothed_cost:  f32,
	path_len:       i32,
	path_hash:      u64,
}

halton_seq :: proc "contextless" (index: u32, base: u32) -> f32 {
	f: f32 = 1.0
	r: f32 = 0.0
	i := index
	bf := f32(base)
	for i > 0 {
		f /= bf
		r += f * f32(i % base)
		i /= base
	}
	return r
}

rrt_star_plan :: proc "contextless" (
	w: ^World,
	t: ^PlannerTree,
	rng: ^Rng,
	max_iters: int,
) -> PlanResult {
	tree_reset(t, w.start)

	best_goal_idx: i32 = -1
	best_goal_cost: f32 = 1e9
	initial_goal_cost: f32 = 1e9
	rewire_count: u32 = 0
	parent_improve: u32 = 0

	max_step :: f32(6.5)
	gamma_rrt :: f32(34.0)

	for iter := 1; iter <= max_iters && t.count < MAX_NODES; iter += 1 {
		// Goal-biased + Halton/PRNG hybrid sampling
		sx, sy, sth: f32
		r := rng_f32(rng)
		if r < 0.14 {
			sx = w.goal_x + rng_range(rng, -2.5, 2.5)
			sy = w.goal_y + rng_range(rng, -2.5, 2.5)
			sth = atan2_approx(w.goal_y - w.start.y, w.goal_x - w.start.x)
		} else if r < 0.55 {
			sx = 2.0 + (WORLD_SIZE - 4.0) * halton_seq(u32(iter + 17), 2)
			sy = 2.0 + (WORLD_SIZE - 4.0) * halton_seq(u32(iter + 17), 3)
			sth = -PI + TWO_PI * halton_seq(u32(iter + 17), 5)
		} else {
			sx = rng_range(rng, 2.0, WORLD_SIZE - 2.0)
			sy = rng_range(rng, 2.0, WORLD_SIZE - 2.0)
			sth = rng_range(rng, -PI, PI)
		}

		if !state_collision_free(w, sx, sy) {
			continue
		}

		nearest_idx, _ := kd_nearest(t, sx, sy, sth)
		new_state, step_cost, ok := steer_kinodynamic(w, t.nodes[nearest_idx].state, sx, sy, max_step)
		if !ok {
			continue
		}

		// RRT* shrinking neighborhood radius: r_n = min(15.5, gamma * (log(n)/n)^(1/3))
		n_f := f32(t.count)
		// Fast log approximation via integer bit-length
		log_n := f32(1.0 + 0.693147 * f32(31 - int(clz_u32(u32(max(t.count, 2))))))
		rad := clamp_f32(gamma_rrt * sqrt_f32(log_n / max_f32(n_f, 2.0)), 6.0, 15.5)

		near_cnt := kd_near_radius(t, new_state.x, new_state.y, rad)

		// ChooseParent: evaluate all nearby candidates via kinodynamic BVP connection
		best_parent := nearest_idx
		best_edge := step_cost
		best_total := t.nodes[nearest_idx].cost + step_cost

		for k := 0; k < near_cnt; k += 1 {
			cand := t.near_buf[k]
			if cand == nearest_idx {
				continue
			}
			c_cost, c_ok := connect_kinodynamic(w, t.nodes[cand].state, new_state)
			if c_ok {
				tot := t.nodes[cand].cost + c_cost
				if tot + 1e-4 < best_total {
					best_total = tot
					best_parent = cand
					best_edge = c_cost
					parent_improve += 1
				}
			}
		}

		new_idx := tree_insert(t, new_state, best_parent, best_edge)
		if new_idx < 0 {
			break
		}

		// Check if new node reached the goal region
		gdx := new_state.x - w.goal_x
		gdy := new_state.y - w.goal_y
		if gdx * gdx + gdy * gdy <= w.goal_r * w.goal_r {
			if best_goal_idx < 0 {
				initial_goal_cost = t.nodes[new_idx].cost
			}
			if t.nodes[new_idx].cost < best_goal_cost {
				best_goal_cost = t.nodes[new_idx].cost
				best_goal_idx = new_idx
			}
		}

		// Rewire neighborhood: attempt routing neighbors through `new_idx`
		new_cost := t.nodes[new_idx].cost
		for k := 0; k < near_cnt; k += 1 {
			nb := t.near_buf[k]
			if nb == best_parent || nb == new_idx || nb == 0 {
				continue
			}
			r_cost, r_ok := connect_kinodynamic(w, new_state, t.nodes[nb].state)
			if r_ok && new_cost + r_cost + 1e-4 < t.nodes[nb].cost {
				tree_detach_child(t, nb)
				t.nodes[nb].edge_cost = r_cost
				t.nodes[nb].cost = new_cost + r_cost
				tree_attach_child(t, new_idx, nb)
				propagate_cost_subtree(t, nb)
				rewire_count += 1
			}
		}

		// Refresh best goal cost after rewires
		if best_goal_idx >= 0 {
			best_goal_cost = t.nodes[best_goal_idx].cost
		}
	}

	// Extract path from best_goal_idx (or closest node to goal if not reached)
	target_idx := best_goal_idx
	if target_idx < 0 {
		target_idx, _ = kd_nearest(t, w.goal_x, w.goal_y, 0.0)
	}

	path_buf: [MAX_NODES]i32
	plen: i32 = 0
	cur := target_idx
	for cur >= 0 && plen < MAX_NODES {
		path_buf[plen] = cur
		plen += 1
		cur = t.nodes[cur].parent
	}

	// Reverse path into forward order
	for i := i32(0); i < plen / 2; i += 1 {
		tmp := path_buf[i]
		path_buf[i] = path_buf[plen - 1 - i]
		path_buf[plen - 1 - i] = tmp
	}

	// Greedy kinodynamic shortcutting pass on extracted path
	if plen >= 3 {
		for pass := 0; pass < 2; pass += 1 {
			i := i32(0)
			for i + 2 < plen {
				j := plen - 1
				shortcut := false
				for j > i + 1 {
					_, ok := connect_kinodynamic(w, t.nodes[path_buf[i]].state, t.nodes[path_buf[j]].state)
					if ok {
						// Compact i+1 .. j-1 out
						shift := j - (i + 1)
						for m := i + 1; m + shift < plen; m += 1 {
							path_buf[m] = path_buf[m + shift]
						}
						plen -= shift
						shortcut = true
						break
					}
					j -= 1
				}
				if !shortcut {
					i += 1
				}
			}
		}
	}

	// Compute smoothed path cost & FNV-1a digest
	smoothed_cost: f32 = 0.0
	ph: u64 = 14695981039346656037
	for i := i32(0); i < plen; i += 1 {
		s := t.nodes[path_buf[i]].state
		if i > 0 {
			p := t.nodes[path_buf[i - 1]].state
			dx := s.x - p.x
			dy := s.y - p.y
			smoothed_cost += sqrt_f32(dx * dx + dy * dy)
		}
		qx := u64(i32(s.x * 100.0))
		qy := u64(i32(s.y * 100.0))
		qth := u64(i32(s.theta * 1000.0))
		ph ~= (qx * 73856093) ~ (qy * 19349663) ~ (qth * 83492791)
		ph *= 1099511628211
	}

	return PlanResult{
		nodes_used     = t.count,
		rewire_count   = rewire_count,
		parent_improve = parent_improve,
		goal_found     = best_goal_idx >= 0,
		initial_cost   = initial_goal_cost,
		best_cost      = best_goal_idx >= 0 ? best_goal_cost : t.nodes[target_idx].cost,
		smoothed_cost  = smoothed_cost,
		path_len       = plen,
		path_hash      = ph,
	}
}

clz_u32 :: proc "contextless" (x: u32) -> u32 {
	if x == 0 {
		return 32
	}
	n: u32 = 0
	v := x
	if (v & 0xFFFF0000) == 0 { n += 16; v <<= 16 }
	if (v & 0xFF000000) == 0 { n += 8;  v <<= 8 }
	if (v & 0xF0000000) == 0 { n += 4;  v <<= 4 }
	if (v & 0xC0000000) == 0 { n += 2;  v <<= 2 }
	if (v & 0x80000000) == 0 { n += 1 }
	return n
}
