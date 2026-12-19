package main

MIP_MAX_VARS  :: 20
MIP_MAX_ROWS  :: 16
MIP_MAX_STACK :: 128

Mip_Problem :: struct {
	n_vars: i32,
	n_rows: i32,
	c:      [MIP_MAX_VARS]f64,
	a:      [MIP_MAX_ROWS][MIP_MAX_VARS]f64,
	b:      [MIP_MAX_ROWS]f64,
	ub_init:[MIP_MAX_VARS]i32,
}

Mip_Node :: struct {
	lb:           [MIP_MAX_VARS]i32,
	ub:           [MIP_MAX_VARS]i32,
	parent_bound: f64,
}

Mip_Result :: struct {
	feasible:      bool,
	root_lp_obj:   f64,
	gomory_lp_obj: f64,
	best_obj:      f64,
	best_x:        [MIP_MAX_VARS]i32,
	gomory_cuts:   u32,
	nodes_explored:u32,
}

g_mip_stack: [MIP_MAX_STACK]Mip_Node
g_mip_lp:    Lp_Tableau

// Build LP tableau for a B&B node with explicit bounds lb[j] <= x_j <= ub[j]
mip_build_node_lp :: proc "contextless" (prob: ^Mip_Problem, node: ^Mip_Node, lp: ^Lp_Tableau) -> bool {
	a_flat: [LP_MAX_ROWS * LP_MAX_COLS]f64
	b_vec:  [LP_MAX_ROWS]f64
	c_vec:  [LP_MAX_COLS]f64

	nv := prob.n_vars
	for j: i32 = 0; j < nv; j += 1 {
		if node.lb[j] > node.ub[j] do return false
		c_vec[j] = prob.c[j]
	}

	row: i32 = 0
	for i: i32 = 0; i < prob.n_rows; i += 1 {
		for j: i32 = 0; j < nv; j += 1 {
			a_flat[row * nv + j] = prob.a[i][j]
		}
		b_vec[row] = prob.b[i]
		row += 1
	}

	// Upper bounds: x_j <= ub[j]
	for j: i32 = 0; j < nv; j += 1 {
		if row >= LP_MAX_ROWS - 12 do return false
		for k: i32 = 0; k < nv; k += 1 {
			a_flat[row * nv + k] = (k == j) ? 1.0 : 0.0
		}
		b_vec[row] = f64(node.ub[j])
		row += 1
	}

	// Positive lower bounds: -x_j <= -lb[j]
	for j: i32 = 0; j < nv; j += 1 {
		if node.lb[j] > 0 {
			if row >= LP_MAX_ROWS - 12 do return false
			for k: i32 = 0; k < nv; k += 1 {
				a_flat[row * nv + k] = (k == j) ? -1.0 : 0.0
			}
			b_vec[row] = -f64(node.lb[j])
			row += 1
		}
	}

	lp_init(lp, nv, row, c_vec[:nv], a_flat[:row * nv], b_vec[:row])
	return true
}

// Generate and apply up to `max_cuts` Gomory Fractional Cuts directly on the optimal root tableau,
// re-optimizing after each cut with Dual Simplex.
mip_apply_gomory_cuts :: proc "contextless" (lp: ^Lp_Tableau, max_cuts: u32) -> u32 {
	cuts_added: u32 = 0
	cut_row: [LP_MAX_COLS]f64

	for round: u32 = 0; round < max_cuts; round += 1 {
		if lp.n_rows + 1 >= LP_MAX_ROWS || lp.n_cols + 1 >= LP_MAX_COLS do break
		rhs := lp.n_cols

		// Choose most fractional basic integer variable (x_j, j < n_vars)
		best_row: i32 = -1
		best_dist: f64 = 1.0
		for i: i32 = 0; i < lp.n_rows; i += 1 {
			bv := lp.basis[i]
			if bv >= lp.n_vars do continue
			f0 := frac_f64(lp.tab[i][rhs])
			if f0 > 1e-4 && f0 < 1.0 - 1e-4 {
				d := abs_f64(f0 - 0.5)
				if d < best_dist {
					best_dist = d
					best_row = i
				}
			}
		}
		if best_row < 0 do break

		// Gomory fractional cut from row `best_row`:
		//   x_B + sum_{j in N} a_bar_j x_j = b_bar
		//   => -sum_{j in N} frac(a_bar_j) x_j <= -frac(b_bar)
		f0 := frac_f64(lp.tab[best_row][rhs])
		has_nz := false
		for j: i32 = 0; j < lp.n_cols; j += 1 {
			cut_row[j] = 0.0
		}
		for j: i32 = 0; j < lp.n_cols; j += 1 {
			if j == lp.basis[best_row] do continue
			fj := frac_f64(lp.tab[best_row][j])
			if fj > 1e-7 && fj < 1.0 - 1e-7 {
				cut_row[j] = -fj
				has_nz = true
			}
		}
		if !has_nz do break

		if !lp_add_row(lp, cut_row[:lp.n_cols], -f0) do break
		st := lp_solve_dual(lp, 800)
		if st != .OPTIMAL do break
		cuts_added += 1
	}
	return cuts_added
}

mip_verify_solution :: proc "contextless" (prob: ^Mip_Problem, x: []i32, obj: f64) -> bool {
	calc_obj := 0.0
	for j: i32 = 0; j < prob.n_vars; j += 1 {
		if x[j] < 0 || x[j] > prob.ub_init[j] do return false
		calc_obj += prob.c[j] * f64(x[j])
	}
	if abs_f64(calc_obj - obj) > 1e-4 do return false
	for i: i32 = 0; i < prob.n_rows; i += 1 {
		lhs := 0.0
		for j: i32 = 0; j < prob.n_vars; j += 1 {
			lhs += prob.a[i][j] * f64(x[j])
		}
		if lhs > prob.b[i] + 1e-5 do return false
	}
	return true
}

mip_solve :: proc "contextless" (prob: ^Mip_Problem, max_nodes: u32) -> Mip_Result {
	res: Mip_Result
	res.feasible = false
	res.best_obj = -1e300

	root: Mip_Node
	root.parent_bound = 1e300
	for j: i32 = 0; j < prob.n_vars; j += 1 {
		root.lb[j] = 0
		root.ub[j] = prob.ub_init[j]
	}

	// Solve root LP relaxation + Gomory fractional cuts
	if !mip_build_node_lp(prob, &root, &g_mip_lp) do return res
	if lp_solve(&g_mip_lp, 1200) != .OPTIMAL do return res
	res.root_lp_obj = lp_obj(&g_mip_lp)

	res.gomory_cuts = mip_apply_gomory_cuts(&g_mip_lp, 6)
	res.gomory_lp_obj = lp_obj(&g_mip_lp)
	root.parent_bound = res.gomory_lp_obj

	// Check if Gomory-tightened root is already integral
	x_sol: [MIP_MAX_VARS]f64
	lp_extract_x(&g_mip_lp, x_sol[:prob.n_vars])
	root_int := true
	for j: i32 = 0; j < prob.n_vars; j += 1 {
		f := frac_f64(x_sol[j])
		if f > 1e-4 && f < 1.0 - 1e-4 {
			root_int = false
			break
		}
	}
	if root_int {
		cand_x: [MIP_MAX_VARS]i32
		cand_obj := 0.0
		for j: i32 = 0; j < prob.n_vars; j += 1 {
			cand_x[j] = i32(floor_f64(x_sol[j] + 0.5))
			cand_obj += prob.c[j] * f64(cand_x[j])
		}
		if mip_verify_solution(prob, cand_x[:prob.n_vars], cand_obj) {
			res.feasible = true
			res.best_obj = cand_obj
			res.best_x = cand_x
			res.nodes_explored = 1
			return res
		}
	}

	// Explicit Best-Bound / Depth-First Branch-and-Bound with Dual-Simplex bounded nodes
	sp: i32 = 0
	g_mip_stack[sp] = root
	sp += 1

	for sp > 0 && res.nodes_explored < max_nodes {
		// Pick stack node with highest parent_bound (best-first selection)
		best_si: i32 = sp - 1
		for si: i32 = 0; si < sp - 1; si += 1 {
			if g_mip_stack[si].parent_bound > g_mip_stack[best_si].parent_bound {
				best_si = si
			}
		}
		node := g_mip_stack[best_si]
		sp -= 1
		if best_si < sp {
			g_mip_stack[best_si] = g_mip_stack[sp]
		}

		if res.feasible && node.parent_bound <= res.best_obj + 1e-5 {
			continue
		}

		res.nodes_explored += 1
		if !mip_build_node_lp(prob, &node, &g_mip_lp) do continue
		if lp_solve(&g_mip_lp, 1000) != .OPTIMAL do continue

		node_obj := lp_obj(&g_mip_lp)
		if res.feasible && node_obj <= res.best_obj + 1e-5 do continue

		lp_extract_x(&g_mip_lp, x_sol[:prob.n_vars])

		// Find most-fractional variable
		branch_j: i32 = -1
		best_dist: f64 = 1.0
		for j: i32 = 0; j < prob.n_vars; j += 1 {
			f := frac_f64(x_sol[j])
			if f > 1e-4 && f < 1.0 - 1e-4 {
				d := abs_f64(f - 0.5)
				if d < best_dist {
					best_dist = d
					branch_j = j
				}
			}
		}

		if branch_j < 0 {
			// Integral solution found!
			cand_x: [MIP_MAX_VARS]i32
			cand_obj := 0.0
			for j: i32 = 0; j < prob.n_vars; j += 1 {
				cand_x[j] = i32(floor_f64(x_sol[j] + 0.5))
				cand_obj += prob.c[j] * f64(cand_x[j])
			}
			if mip_verify_solution(prob, cand_x[:prob.n_vars], cand_obj) &&
			   (!res.feasible || cand_obj > res.best_obj + 1e-6) {
				res.feasible = true
				res.best_obj = cand_obj
				res.best_x = cand_x
			}
			continue
		}

		// Branch x[branch_j] <= floor(val) and x[branch_j] >= ceil(val)
		fl := i32(floor_f64(x_sol[branch_j]))
		cl := i32(ceil_f64(x_sol[branch_j]))

		if sp + 2 <= MIP_MAX_STACK {
			if fl >= node.lb[branch_j] {
				left := node
				left.ub[branch_j] = fl
				left.parent_bound = node_obj
				g_mip_stack[sp] = left
				sp += 1
			}
			if cl <= node.ub[branch_j] {
				right := node
				right.lb[branch_j] = cl
				right.parent_bound = node_obj
				g_mip_stack[sp] = right
				sp += 1
			}
		}
	}

	return res
}

run_mip_bnb_suite :: proc "contextless" (h_in: u64) -> (u64, bool) {
	h := h_in
	prob: Mip_Problem

	// MIP 1: 14-item 3-Dimensional 0-1 Multi-Knapsack Problem
	{
		prob.n_vars = 14
		prob.n_rows = 3
		vals := [14]f64{28, 35, 22, 41, 19, 33, 27, 46, 31, 24, 38, 29, 44, 21}
		w0   := [14]f64{11, 16,  9, 19,  8, 14, 12, 21, 13, 10, 17, 13, 20,  9}
		w1   := [14]f64{ 7, 12, 11, 14,  6, 15,  9, 17, 12,  8, 13, 11, 15, 10}
		w2   := [14]f64{14,  9,  8, 16, 11, 10, 13, 15,  9, 12, 14,  8, 17,  7}
		for j: i32 = 0; j < 14; j += 1 {
			prob.c[j] = vals[j]
			prob.a[0][j] = w0[j]
			prob.a[1][j] = w1[j]
			prob.a[2][j] = w2[j]
			prob.ub_init[j] = 1
		}
		prob.b[0] = 85.0
		prob.b[1] = 72.0
		prob.b[2] = 78.0

		res := mip_solve(&prob, 512)
		if !res.feasible || !mip_verify_solution(&prob, res.best_x[:14], res.best_obj) do return 0xDEAD3001, false
		if res.best_obj > res.gomory_lp_obj + 1e-4 || res.gomory_lp_obj > res.root_lp_obj + 1e-4 {
			return 0xDEAD3002, false
		}
		h = fnv1a_f64_quant(h, res.root_lp_obj)
		h = fnv1a_f64_quant(h, res.gomory_lp_obj)
		h = fnv1a_f64_quant(h, res.best_obj)
		h = fnv1a_u64(h, u64(res.gomory_cuts) << 32 | u64(res.nodes_explored))
		for j: i32 = 0; j < 14; j += 1 {
			h = fnv1a_i32(h, res.best_x[j])
		}
	}

	// MIP 2: General Integer Production & Machine-Allocation ILP (10 integer vars in 0..6, 6 constraints)
	{
		prob.n_vars = 10
		prob.n_rows = 6
		c2 := [10]f64{17, 23, 14, 29, 19, 25, 16, 21, 27, 13}
		rng: u64 = 0x11B00B1E5C0FFEE1
		for j: i32 = 0; j < 10; j += 1 {
			prob.c[j] = c2[j]
			prob.ub_init[j] = 5
		}
		for i: i32 = 0; i < 6; i += 1 {
			prob.b[i] = 28.0 + f64(i * 4)
			for j: i32 = 0; j < 10; j += 1 {
				prob.a[i][j] = f64(1 + (splitmix64(&rng) % 7))
			}
		}

		res := mip_solve(&prob, 512)
		if !res.feasible || !mip_verify_solution(&prob, res.best_x[:10], res.best_obj) do return 0xDEAD3003, false
		if res.best_obj > res.root_lp_obj + 1e-4 do return 0xDEAD3004, false
		h = fnv1a_f64_quant(h, res.best_obj)
		h = fnv1a_u64(h, u64(res.gomory_cuts) << 32 | u64(res.nodes_explored))
		for j: i32 = 0; j < 10; j += 1 {
			h = fnv1a_i32(h, res.best_x[j])
		}
	}

	return h, true
}
