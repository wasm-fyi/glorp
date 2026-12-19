package main

import "core:simd"

MAX_NODES :: 1600
MAX_NEARS :: 64
ANG_METRIC_WEIGHT :: f32(6.0)

TreeNode :: struct {
	state:        State,
	parent:       i32,
	first_child:  i32,
	next_sibling: i32,
	cost:         f32,
	edge_cost:    f32,
	kd_left:      i32,
	kd_right:     i32,
	kd_axis:      u8,
}

KdStackItem :: struct {
	idx:      i32,
	min_dist: f32,
}

PlannerTree :: struct {
	nodes:          [MAX_NODES]TreeNode,
	count:          i32,
	root:           i32,
	near_buf:       [MAX_NEARS]i32,
	near_count:     i32,
	kd_stack:       [256]KdStackItem,
	prop_stack:     [MAX_NODES]i32,
	// Structure-of-arrays cache for SIMD128 batch distance screening
	soa_x:          [MAX_NODES + 4]f32,
	soa_y:          [MAX_NODES + 4]f32,
	soa_th:         [MAX_NODES + 4]f32,
}

tree_reset :: proc "contextless" (t: ^PlannerTree, start: State) {
	t.count = 1
	t.root = 0
	t.near_count = 0
	t.nodes[0] = TreeNode{
		state        = start,
		parent       = -1,
		first_child  = -1,
		next_sibling = -1,
		cost         = 0.0,
		edge_cost    = 0.0,
		kd_left      = -1,
		kd_right     = -1,
		kd_axis      = 0,
	}
	t.soa_x[0] = start.x
	t.soa_y[0] = start.y
	t.soa_th[0] = start.theta
}

kd_coord :: proc "contextless" (s: ^State, axis: u8) -> f32 {
	if axis == 0 {
		return s.x
	}
	if axis == 1 {
		return s.y
	}
	return s.theta * 2.5
}

tree_dist_sq :: proc "contextless" (a: ^State, x, y, th: f32) -> f32 {
	dx := a.x - x
	dy := a.y - y
	dth := wrap_angle(a.theta - th)
	return dx * dx + dy * dy + ANG_METRIC_WEIGHT * dth * dth
}

tree_attach_child :: proc "contextless" (t: ^PlannerTree, parent_idx, child_idx: i32) {
	t.nodes[child_idx].parent = parent_idx
	if parent_idx >= 0 {
		t.nodes[child_idx].next_sibling = t.nodes[parent_idx].first_child
		t.nodes[parent_idx].first_child = child_idx
	} else {
		t.nodes[child_idx].next_sibling = -1
	}
}

tree_detach_child :: proc "contextless" (t: ^PlannerTree, child_idx: i32) {
	p := t.nodes[child_idx].parent
	if p < 0 {
		return
	}
	prev: i32 = -1
	cur := t.nodes[p].first_child
	for cur >= 0 {
		if cur == child_idx {
			if prev < 0 {
				t.nodes[p].first_child = t.nodes[cur].next_sibling
			} else {
				t.nodes[prev].next_sibling = t.nodes[cur].next_sibling
			}
			t.nodes[cur].next_sibling = -1
			t.nodes[cur].parent = -1
			return
		}
		prev = cur
		cur = t.nodes[cur].next_sibling
	}
}

tree_insert :: proc "contextless" (t: ^PlannerTree, s: State, parent_idx: i32, edge_cost: f32) -> i32 {
	if t.count >= MAX_NODES {
		return -1
	}
	idx := t.count
	t.count += 1

	parent_cost := t.nodes[parent_idx].cost
	t.nodes[idx] = TreeNode{
		state        = s,
		parent       = -1,
		first_child  = -1,
		next_sibling = -1,
		cost         = parent_cost + edge_cost,
		edge_cost    = edge_cost,
		kd_left      = -1,
		kd_right     = -1,
		kd_axis      = 0,
	}
	t.soa_x[idx] = s.x
	t.soa_y[idx] = s.y
	t.soa_th[idx] = s.theta
	tree_attach_child(t, parent_idx, idx)

	// Insert into spatial KD-tree
	cur := t.root
	for {
		axis := t.nodes[cur].kd_axis
		v_new := kd_coord(&t.nodes[idx].state, axis)
		v_cur := kd_coord(&t.nodes[cur].state, axis)
		if v_new < v_cur {
			if t.nodes[cur].kd_left < 0 {
				t.nodes[cur].kd_left = idx
				t.nodes[idx].kd_axis = (axis + 1) % 3
				break
			}
			cur = t.nodes[cur].kd_left
		} else {
			if t.nodes[cur].kd_right < 0 {
				t.nodes[cur].kd_right = idx
				t.nodes[idx].kd_axis = (axis + 1) % 3
				break
			}
			cur = t.nodes[cur].kd_right
		}
	}

	return idx
}

// Exact branch-and-bound nearest-neighbor query in the 3D (x, y, theta) KD-tree.
kd_nearest :: proc "contextless" (t: ^PlannerTree, qx, qy, qth: f32) -> (i32, f32) {
	best_idx: i32 = 0
	best_d2 := tree_dist_sq(&t.nodes[0].state, qx, qy, qth)

	sp := 0
	t.kd_stack[sp] = KdStackItem{t.root, 0.0}
	sp += 1

	for sp > 0 {
		sp -= 1
		item := t.kd_stack[sp]
		if item.min_dist >= best_d2 {
			continue
		}
		idx := item.idx
		n := &t.nodes[idx]
		d2 := tree_dist_sq(&n.state, qx, qy, qth)
		if d2 < best_d2 {
			best_d2 = d2
			best_idx = idx
		}

		axis := n.kd_axis
		q_val := qx if axis == 0 else (qy if axis == 1 else qth * 2.5)
		n_val := kd_coord(&n.state, axis)
		diff := q_val - n_val
		if axis == 2 {
			// Wrapped angular axis bound
			dth := wrap_angle(qth - n.state.theta)
			diff = dth * 2.4494897 // sqrt(ANG_METRIC_WEIGHT)
		}
		plane_d2 := diff * diff

		near_child := n.kd_left if diff < 0.0 else n.kd_right
		far_child := n.kd_right if diff < 0.0 else n.kd_left

		if far_child >= 0 && plane_d2 < best_d2 && sp < 254 {
			t.kd_stack[sp] = KdStackItem{far_child, plane_d2}
			sp += 1
		}
		if near_child >= 0 && sp < 254 {
			t.kd_stack[sp] = KdStackItem{near_child, 0.0}
			sp += 1
		}
	}

	return best_idx, best_d2
}

// Collects all nodes within Euclidean radius `r` around `(qx, qy)` using
// KD-tree spatial pruning + SIMD128 f32x4 batch verification when tree is dense.
kd_near_radius :: proc "contextless" (t: ^PlannerTree, qx, qy, radius: f32) -> int {
	r2 := radius * radius
	t.near_count = 0

	// For moderate node counts (< 128) or final polish, SIMD128 linear scan is super fast;
	// for larger trees use KD-tree 2D spatial pruning.
	if t.count <= 96 {
		vr2 := F32x4{r2, r2, r2, r2}
		vx := F32x4{qx, qx, qx, qx}
		vy := F32x4{qy, qy, qy, qy}
		n := int(t.count)
		i := 0
		for ; i + 4 <= n; i += 4 {
			nx := F32x4{t.soa_x[i], t.soa_x[i + 1], t.soa_x[i + 2], t.soa_x[i + 3]}
			ny := F32x4{t.soa_y[i], t.soa_y[i + 1], t.soa_y[i + 2], t.soa_y[i + 3]}
			dx := vx - nx
			dy := vy - ny
			d2 := dx * dx + dy * dy
			mask := simd.lanes_le(d2, vr2)
			m0 := simd.extract(mask, 0)
			m1 := simd.extract(mask, 1)
			m2 := simd.extract(mask, 2)
			m3 := simd.extract(mask, 3)
			if m0 != 0 && t.near_count < MAX_NEARS { t.near_buf[t.near_count] = i32(i); t.near_count += 1 }
			if m1 != 0 && t.near_count < MAX_NEARS { t.near_buf[t.near_count] = i32(i + 1); t.near_count += 1 }
			if m2 != 0 && t.near_count < MAX_NEARS { t.near_buf[t.near_count] = i32(i + 2); t.near_count += 1 }
			if m3 != 0 && t.near_count < MAX_NEARS { t.near_buf[t.near_count] = i32(i + 3); t.near_count += 1 }
		}
		for ; i < n && t.near_count < MAX_NEARS; i += 1 {
			dx := qx - t.soa_x[i]
			dy := qy - t.soa_y[i]
			if dx * dx + dy * dy <= r2 {
				t.near_buf[t.near_count] = i32(i)
				t.near_count += 1
			}
		}
		return int(t.near_count)
	}

	sp := 0
	t.kd_stack[sp] = KdStackItem{t.root, 0.0}
	sp += 1

	for sp > 0 && t.near_count < MAX_NEARS {
		sp -= 1
		item := t.kd_stack[sp]
		if item.min_dist > r2 {
			continue
		}
		idx := item.idx
		n := &t.nodes[idx]
		dx := qx - n.state.x
		dy := qy - n.state.y
		if dx * dx + dy * dy <= r2 {
			t.near_buf[t.near_count] = idx
			t.near_count += 1
		}

		axis := n.kd_axis
		if axis == 2 {
			// Theta split does not prune 2D Euclidean radius
			if n.kd_left >= 0 && sp < 254 {
				t.kd_stack[sp] = KdStackItem{n.kd_left, 0.0}
				sp += 1
			}
			if n.kd_right >= 0 && sp < 254 {
				t.kd_stack[sp] = KdStackItem{n.kd_right, 0.0}
				sp += 1
			}
		} else {
			diff := dx if axis == 0 else dy
			plane_d2 := diff * diff
			near_child := n.kd_left if diff < 0.0 else n.kd_right
			far_child := n.kd_right if diff < 0.0 else n.kd_left
			if far_child >= 0 && plane_d2 <= r2 && sp < 254 {
				t.kd_stack[sp] = KdStackItem{far_child, plane_d2}
				sp += 1
			}
			if near_child >= 0 && sp < 254 {
				t.kd_stack[sp] = KdStackItem{near_child, 0.0}
				sp += 1
			}
		}
	}

	return int(t.near_count)
}

propagate_cost_subtree :: proc "contextless" (t: ^PlannerTree, root_idx: i32) {
	sp := 0
	t.prop_stack[sp] = root_idx
	sp += 1
	for sp > 0 {
		sp -= 1
		cur := t.prop_stack[sp]
		parent_cost := t.nodes[cur].cost
		child := t.nodes[cur].first_child
		for child >= 0 {
			t.nodes[child].cost = parent_cost + t.nodes[child].edge_cost
			if sp < MAX_NODES {
				t.prop_stack[sp] = child
				sp += 1
			}
			child = t.nodes[child].next_sibling
		}
	}
}
