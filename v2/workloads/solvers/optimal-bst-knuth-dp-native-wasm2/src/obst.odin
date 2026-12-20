package main

MAX_KEYS :: 128

ObstWorkspace :: struct {
	p:    [MAX_KEYS + 1]f64,
	q:    [MAX_KEYS + 1]f64,
	e:    [MAX_KEYS + 2][MAX_KEYS + 1]f64,
	w:    [MAX_KEYS + 2][MAX_KEYS + 1]f64,
	root: [MAX_KEYS + 2][MAX_KEYS + 1]i32,
}

fnv64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 0x100000001b3
}

abs_f64 :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

// Knuth O(n^2) Optimal BST exploiting root monotonicity:
// root[i][j-1] <= root[i][j] <= root[i+1][j].
solve_obst_knuth :: proc "contextless" (ws: ^ObstWorkspace, n: int) -> f64 {
	for i in 1 ..= n + 1 {
		ws.e[i][i - 1] = ws.q[i - 1]
		ws.w[i][i - 1] = ws.q[i - 1]
	}

	// Base case: single-key subtrees (length 1)
	for i in 1 ..= n {
		w_ii := ws.w[i][i - 1] + ws.p[i] + ws.q[i]
		ws.w[i][i] = w_ii
		ws.e[i][i] = ws.e[i][i - 1] + ws.e[i + 1][i] + w_ii
		ws.root[i][i] = i32(i)
	}

	// Length >= 2 with Knuth monotonicity bounds [root[i][j-1], root[i+1][j]]
	for l in 2 ..= n {
		for i in 1 ..= n - l + 1 {
			j := i + l - 1
			w_ij := ws.w[i][j - 1] + ws.p[j] + ws.q[j]
			ws.w[i][j] = w_ij

			r_lo := int(ws.root[i][j - 1])
			r_hi := int(ws.root[i + 1][j])
			if r_lo < i { r_lo = i }
			if r_hi > j { r_hi = j }

			best_e := 1.0e300
			best_r := r_lo
			for r in r_lo ..= r_hi {
				t := ws.e[i][r - 1] + ws.e[r + 1][j] + w_ij
				if t < best_e {
					best_e = t
					best_r = r
				}
			}
			ws.e[i][j] = best_e
			ws.root[i][j] = i32(best_r)
		}
	}
	return ws.e[1][n]
}

// Reference O(n^3) solver without monotonicity pruning for cross-verification.
solve_obst_cubic :: proc "contextless" (ws: ^ObstWorkspace, n: int) -> f64 {
	for i in 1 ..= n + 1 {
		ws.e[i][i - 1] = ws.q[i - 1]
		ws.w[i][i - 1] = ws.q[i - 1]
	}
	for l in 1 ..= n {
		for i in 1 ..= n - l + 1 {
			j := i + l - 1
			w_ij := ws.w[i][j - 1] + ws.p[j] + ws.q[j]
			ws.w[i][j] = w_ij
			best_e := 1.0e300
			best_r := i
			for r in i ..= j {
				t := ws.e[i][r - 1] + ws.e[r + 1][j] + w_ij
				if t < best_e {
					best_e = t
					best_r = r
				}
			}
			ws.e[i][j] = best_e
			ws.root[i][j] = i32(best_r)
		}
	}
	return ws.e[1][n]
}

// Recursively walks the constructed BST to verify expected search cost & monotonicity.
walk_and_verify :: proc "contextless" (ws: ^ObstWorkspace, i, j, depth: int,
                                      cost_acc: ^f64, max_depth: ^int, tree_hash: ^u64) -> bool {
	if depth > max_depth^ {
		max_depth^ = depth
	}
	if i > j {
		// Dummy leaf d_{i-1} at `depth` contributes (depth + 1) * q[i-1] under CLRS DP recurrence
		cost_acc^ += f64(depth + 1) * ws.q[i - 1]
		tree_hash^ = fnv64(tree_hash^, u64(depth * 131 + i))
		return true
	}
	r := int(ws.root[i][j])
	if r < i || r > j {
		return false
	}
	// Verify Knuth monotonicity invariant on this interval when j > i
	if j > i {
		if ws.root[i][j - 1] > ws.root[i][j] || ws.root[i][j] > ws.root[i + 1][j] {
			return false
		}
	}
	cost_acc^ += f64(depth + 1) * ws.p[r]
	tree_hash^ = fnv64(tree_hash^, u64(r * 1009 + depth))
	if !walk_and_verify(ws, i, r - 1, depth + 1, cost_acc, max_depth, tree_hash) {
		return false
	}
	if !walk_and_verify(ws, r + 1, j, depth + 1, cost_acc, max_depth, tree_hash) {
		return false
	}
	return true
}
