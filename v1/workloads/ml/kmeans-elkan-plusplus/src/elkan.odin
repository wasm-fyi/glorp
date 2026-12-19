package main

MAX_N :: 512
MAX_D :: 24
MAX_K :: 16

ElkanWorkspace :: struct {
	points:       [MAX_N * MAX_D]f64,
	centroids:    [MAX_K * MAX_D]f64,
	new_cent:     [MAX_K * MAX_D]f64,
	counts:       [MAX_K]i32,
	assign:       [MAX_N]i32,
	u_bound:      [MAX_N]f64,
	l_bound:      [MAX_N * MAX_K]f64,
	stale:        [MAX_N]u8,
	c_dist:       [MAX_K * MAX_K]f64,
	s_half:       [MAX_K]f64,
	delta:        [MAX_K]f64,
	min_d2:       [MAX_N]f64,
	dist_evals:   u64,
	skipped_pts:  u64,
	skipped_cands: u64,
	iters_run:    i32,
	inertia:      f64,
}

elkan_compute_center_dists :: proc "contextless" (ws: ^ElkanWorkspace, k: int, dims: int) {
	for c1 := 0; c1 < k; c1 += 1 {
		ws.c_dist[c1 * k + c1] = 0.0
		for c2 := c1 + 1; c2 < k; c2 += 1 {
			d := euclid_dist(&ws.centroids[c1 * dims], &ws.centroids[c2 * dims], dims)
			ws.dist_evals += 1
			ws.c_dist[c1 * k + c2] = d
			ws.c_dist[c2 * k + c1] = d
		}
	}
	for c := 0; c < k; c += 1 {
		min_d := 1.0e300
		for c2 := 0; c2 < k; c2 += 1 {
			if c2 != c {
				d := ws.c_dist[c * k + c2]
				if d < min_d {
					min_d = d
				}
			}
		}
		ws.s_half[c] = 0.5 * min_d
	}
}

// Runs Elkan's exact K-Means algorithm given initialized `ws.centroids`.
elkan_run :: proc "contextless" (ws: ^ElkanWorkspace, n: int, dims: int, k: int, max_iters: int) {
	ws.dist_evals = 0
	ws.skipped_pts = 0
	ws.skipped_cands = 0
	ws.iters_run = 0

	// Initial assignment & bound setup (using c_dist triangle inequality to prune)
	elkan_compute_center_dists(ws, k, dims)
	for i := 0; i < n; i += 1 {
		p := &ws.points[i * dims]
		best_c := 0
		best_d := euclid_dist(p, &ws.centroids[0], dims)
		ws.dist_evals += 1
		ws.l_bound[i * k + 0] = best_d

		for c := 1; c < k; c += 1 {
			ws.l_bound[i * k + c] = 0.0
			if best_d > 0.5 * ws.c_dist[best_c * k + c] {
				d := euclid_dist(p, &ws.centroids[c * dims], dims)
				ws.dist_evals += 1
				ws.l_bound[i * k + c] = d
				if d < best_d {
					best_d = d
					best_c = c
				}
			} else {
				ws.skipped_cands += 1
			}
		}
		ws.assign[i] = i32(best_c)
		ws.u_bound[i] = best_d
		ws.stale[i] = 0
	}

	for iter := 0; iter < max_iters; iter += 1 {
		ws.iters_run += 1
		elkan_compute_center_dists(ws, k, dims)

		changed := 0
		for i := 0; i < n; i += 1 {
			a := int(ws.assign[i])
			// Lemma 1: if u(x) <= s(c(x)), point cannot move to any other cluster
			if ws.u_bound[i] <= ws.s_half[a] {
				ws.skipped_pts += 1
				continue
			}

			p := &ws.points[i * dims]
			for c := 0; c < k; c += 1 {
				if c == a do continue
				lb := ws.l_bound[i * k + c]
				if ws.u_bound[i] <= lb {
					ws.skipped_cands += 1
					continue
				}
				if ws.u_bound[i] <= 0.5 * ws.c_dist[a * k + c] {
					ws.skipped_cands += 1
					continue
				}

				// Lazily tighten upper bound d(x, a) if stale
				d_xa := ws.u_bound[i]
				if ws.stale[i] != 0 {
					d_xa = euclid_dist(p, &ws.centroids[a * dims], dims)
					ws.dist_evals += 1
					ws.u_bound[i] = d_xa
					ws.l_bound[i * k + a] = d_xa
					ws.stale[i] = 0
					if d_xa <= lb || d_xa <= 0.5 * ws.c_dist[a * k + c] {
						ws.skipped_cands += 1
						continue
					}
				}

				d_xc := euclid_dist(p, &ws.centroids[c * dims], dims)
				ws.dist_evals += 1
				ws.l_bound[i * k + c] = d_xc
				if d_xc < d_xa {
					a = c
					ws.assign[i] = i32(c)
					ws.u_bound[i] = d_xc
					changed += 1
				}
			}
		}

		// Accumulate new centroids
		for c := 0; c < k; c += 1 {
			ws.counts[c] = 0
			for d := 0; d < dims; d += 1 {
				ws.new_cent[c * dims + d] = 0.0
			}
		}
		for i := 0; i < n; i += 1 {
			c := int(ws.assign[i])
			ws.counts[c] += 1
			for d := 0; d < dims; d += 1 {
				ws.new_cent[c * dims + d] += ws.points[i * dims + d]
			}
		}

		max_delta := 0.0
		for c := 0; c < k; c += 1 {
			cnt := ws.counts[c]
			if cnt > 0 {
				inv_cnt := 1.0 / f64(cnt)
				for d := 0; d < dims; d += 1 {
					ws.new_cent[c * dims + d] *= inv_cnt
				}
			} else {
				for d := 0; d < dims; d += 1 {
					ws.new_cent[c * dims + d] = ws.centroids[c * dims + d]
				}
			}
			del := euclid_dist(&ws.centroids[c * dims], &ws.new_cent[c * dims], dims)
			ws.dist_evals += 1
			ws.delta[c] = del
			if del > max_delta do max_delta = del
			for d := 0; d < dims; d += 1 {
				ws.centroids[c * dims + d] = ws.new_cent[c * dims + d]
			}
		}

		if changed == 0 && max_delta <= 1e-10 {
			break
		}

		// Update lower & upper bounds by triangle inequality
		for i := 0; i < n; i += 1 {
			for c := 0; c < k; c += 1 {
				ws.l_bound[i * k + c] = mvp_max(0.0, ws.l_bound[i * k + c] - ws.delta[c])
			}
			a := int(ws.assign[i])
			ws.u_bound[i] += ws.delta[a]
			ws.stale[i] = 1
		}
	}

	// Final inertia (SSE)
	sse := 0.0
	for i := 0; i < n; i += 1 {
		c := int(ws.assign[i])
		sse += sq_dist(&ws.points[i * dims], &ws.centroids[c * dims], dims)
	}
	ws.inertia = sse
}
