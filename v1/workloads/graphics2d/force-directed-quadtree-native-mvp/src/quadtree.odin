package main

import "core:simd"

QT_MAX_NODES :: 4096
QT_MAX_DEPTH :: 14
QT_STACK_CAP :: 256

F32x4 :: #simd[4]f32

QTNode :: struct {
	cx:        f32,
	cy:        f32,
	half_size: f32,
	mass:      f32,
	com_x:     f32,
	com_y:     f32,
	body_idx:  i32, // >= 0: leaf with body_idx; -1: empty; -2: internal or multi-body leaf
	children:  [4]i32,
}

Quadtree :: struct {
	nodes:      [QT_MAX_NODES]QTNode,
	node_count: i32,
	stack:      [QT_STACK_CAP]i32,
}

sqrt_f32 :: proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 {
		return 0.0
	}
	// Initial estimate via bit-hack + 3 Newton-Raphson iterations
	bits := transmute(u32)x
	guess_bits := 0x1fbd1df5 + (bits >> 1)
	y := transmute(f32)guess_bits
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	return y
}

compute_bounds_simd :: proc "contextless" (px: []f32, py: []f32, n: int) -> (f32, f32, f32) {
	if n <= 0 {
		return 0.0, 0.0, 1.0
	}
	min_vx := F32x4{1e30, 1e30, 1e30, 1e30}
	max_vx := F32x4{-1e30, -1e30, -1e30, -1e30}
	min_vy := F32x4{1e30, 1e30, 1e30, 1e30}
	max_vy := F32x4{-1e30, -1e30, -1e30, -1e30}

	i := 0
	for ; i + 4 <= n; i += 4 {
		vx := F32x4{px[i], px[i + 1], px[i + 2], px[i + 3]}
		vy := F32x4{py[i], py[i + 1], py[i + 2], py[i + 3]}
		min_vx = simd.min(min_vx, vx)
		max_vx = simd.max(max_vx, vx)
		min_vy = simd.min(min_vy, vy)
		max_vy = simd.max(max_vy, vy)
	}

	ax_min := simd.to_array(min_vx)
	ax_max := simd.to_array(max_vx)
	ay_min := simd.to_array(min_vy)
	ay_max := simd.to_array(max_vy)

	min_x := ax_min[0]
	max_x := ax_max[0]
	min_y := ay_min[0]
	max_y := ay_max[0]
	for k := 1; k < 4; k += 1 {
		if ax_min[k] < min_x { min_x = ax_min[k] }
		if ax_max[k] > max_x { max_x = ax_max[k] }
		if ay_min[k] < min_y { min_y = ay_min[k] }
		if ay_max[k] > max_y { max_y = ay_max[k] }
	}
	for ; i < n; i += 1 {
		if px[i] < min_x { min_x = px[i] }
		if px[i] > max_x { max_x = px[i] }
		if py[i] < min_y { min_y = py[i] }
		if py[i] > max_y { max_y = py[i] }
	}

	cx := 0.5 * (min_x + max_x)
	cy := 0.5 * (min_y + max_y)
	span_x := max_x - min_x
	span_y := max_y - min_y
	half := 0.5 * (span_x if span_x > span_y else span_y) + 1.0
	return cx, cy, half
}

qt_alloc_node :: proc "contextless" (qt: ^Quadtree, cx, cy, half_size: f32) -> i32 {
	if qt.node_count >= QT_MAX_NODES {
		return -1
	}
	idx := qt.node_count
	qt.node_count += 1
	qt.nodes[idx] = QTNode{
		cx        = cx,
		cy        = cy,
		half_size = half_size,
		mass      = 0.0,
		com_x     = 0.0,
		com_y     = 0.0,
		body_idx  = -1,
		children  = {-1, -1, -1, -1},
	}
	return idx
}

qt_quadrant :: proc "contextless" (node: ^QTNode, x, y: f32) -> int {
	q := 0
	if x >= node.cx { q |= 1 }
	if y >= node.cy { q |= 2 }
	return q
}

qt_subdivide :: proc "contextless" (qt: ^Quadtree, node_idx: i32, q: int) -> i32 {
	parent := &qt.nodes[node_idx]
	child_half := parent.half_size * 0.5
	ox := -child_half if (q & 1) == 0 else child_half
	oy := -child_half if (q & 2) == 0 else child_half
	cidx := qt_alloc_node(qt, parent.cx + ox, parent.cy + oy, child_half)
	if cidx >= 0 {
		qt.nodes[node_idx].children[q] = cidx
	}
	return cidx
}

qt_insert :: proc "contextless" (
	qt: ^Quadtree,
	root_idx: i32,
	body: i32,
	x, y, mass: f32,
	px: []f32,
	py: []f32,
	pmass: []f32,
) {
	curr := root_idx
	depth := 0

	for depth < QT_MAX_DEPTH {
		node := &qt.nodes[curr]
		if node.body_idx == -1 && node.children[0] < 0 && node.children[1] < 0 && node.children[2] < 0 && node.children[3] < 0 {
			// Empty leaf: place body directly
			node.body_idx = body
			node.mass = mass
			node.com_x = x
			node.com_y = y
			return
		}

		if node.body_idx >= 0 {
			// Occupied single-body leaf: split and push old body down
			old_body := node.body_idx
			node.body_idx = -2
			old_q := qt_quadrant(node, px[old_body], py[old_body])
			c_old := node.children[old_q]
			if c_old < 0 {
				c_old = qt_subdivide(qt, curr, old_q)
			}
			if c_old < 0 {
				// Pool exhausted: merge into current node
				total_m := node.mass + mass
				node.com_x = (node.com_x * node.mass + x * mass) / total_m
				node.com_y = (node.com_y * node.mass + y * mass) / total_m
				node.mass = total_m
				return
			}
			qt.nodes[c_old].body_idx = old_body
			qt.nodes[c_old].mass = pmass[old_body]
			qt.nodes[c_old].com_x = px[old_body]
			qt.nodes[c_old].com_y = py[old_body]
		}

		// Internal node: route new body to child
		q := qt_quadrant(&qt.nodes[curr], x, y)
		child := qt.nodes[curr].children[q]
		if child < 0 {
			child = qt_subdivide(qt, curr, q)
			if child < 0 {
				node := &qt.nodes[curr]
				total_m := node.mass + mass
				if total_m > 0.0 {
					node.com_x = (node.com_x * node.mass + x * mass) / total_m
					node.com_y = (node.com_y * node.mass + y * mass) / total_m
					node.mass = total_m
				}
				return
			}
			qt.nodes[child].body_idx = body
			qt.nodes[child].mass = mass
			qt.nodes[child].com_x = x
			qt.nodes[child].com_y = y
			return
		}
		curr = child
		depth += 1
	}

	// Max depth reached: aggregate coincident bodies in leaf
	node := &qt.nodes[curr]
	node.body_idx = -2
	total_m := node.mass + mass
	if total_m > 0.0 {
		node.com_x = (node.com_x * node.mass + x * mass) / total_m
		node.com_y = (node.com_y * node.mass + y * mass) / total_m
		node.mass = total_m
	}
}

// Bottom-up center-of-mass summarization (nodes are allocated parent-before-child,
// so iterating backwards from node_count-1 to 0 guarantees children are finalized first).
qt_summarize :: proc "contextless" (qt: ^Quadtree) {
	for idx := qt.node_count - 1; idx >= 0; idx -= 1 {
		node := &qt.nodes[idx]
		has_child := false
		for q := 0; q < 4; q += 1 {
			if node.children[q] >= 0 {
				has_child = true
				break
			}
		}
		if !has_child {
			continue
		}
		sum_m: f32 = 0.0
		sum_mx: f32 = 0.0
		sum_my: f32 = 0.0
		for q := 0; q < 4; q += 1 {
			c := node.children[q]
			if c >= 0 {
				cm := qt.nodes[c].mass
				if cm > 0.0 {
					sum_m += cm
					sum_mx += qt.nodes[c].com_x * cm
					sum_my += qt.nodes[c].com_y * cm
				}
			}
		}
		if sum_m > 0.0 {
			node.mass = sum_m
			node.com_x = sum_mx / sum_m
			node.com_y = sum_my / sum_m
		}
	}
}

qt_build :: proc "contextless" (qt: ^Quadtree, px: []f32, py: []f32, pmass: []f32, n: int) {
	qt.node_count = 0
	cx, cy, half := compute_bounds_simd(px, py, n)
	root := qt_alloc_node(qt, cx, cy, half)
	if root < 0 {
		return
	}
	for i := 0; i < n; i += 1 {
		qt_insert(qt, root, i32(i), px[i], py[i], pmass[i], px, py, pmass)
	}
	qt_summarize(qt)
}

// Compute Barnes-Hut repulsive force on body `b` using iterative stack traversal.
qt_repulse_body :: proc "contextless" (
	qt: ^Quadtree,
	b: i32,
	bx, by: f32,
	k2: f32,
	theta2: f32,
	soft2: f32,
) -> (f32, f32) {
	if qt.node_count <= 0 {
		return 0.0, 0.0
	}
	fx: f32 = 0.0
	fy: f32 = 0.0

	sp := 0
	qt.stack[0] = 0
	sp = 1

	for sp > 0 {
		sp -= 1
		idx := qt.stack[sp]
		node := &qt.nodes[idx]
		if node.mass <= 0.0 {
			continue
		}
		if node.body_idx == b {
			continue
		}

		dx := bx - node.com_x
		dy := by - node.com_y
		dist2 := dx * dx + dy * dy + soft2

		is_leaf := node.children[0] < 0 && node.children[1] < 0 && node.children[2] < 0 && node.children[3] < 0
		width := node.half_size * 2.0

		if is_leaf || (width * width < theta2 * dist2) {
			// Apply Fruchterman-Reingold repulsive force: F = (k^2 / dist) * (delta / dist) * mass
			f_mag := (k2 * node.mass) / dist2
			fx += dx * f_mag
			fy += dy * f_mag
		} else {
			for q := 0; q < 4; q += 1 {
				c := node.children[q]
				if c >= 0 && sp < QT_STACK_CAP {
					qt.stack[sp] = c
					sp += 1
				}
			}
		}
	}

	return fx, fy
}
