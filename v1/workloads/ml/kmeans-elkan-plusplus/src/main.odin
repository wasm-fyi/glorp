package main

g_ws: ElkanWorkspace

// Brute-force Lloyd's K-Means on small KAT fixture to verify exact equivalence with Elkan.
verify_kat :: proc "contextless" () -> bool {
	n := 48
	dims := 4
	k := 4
	rng := u64(0xE1CA_4000_0001_CAFE)

	for i := 0; i < n; i += 1 {
		cluster := i % k
		for d := 0; d < dims; d += 1 {
			center := ((cluster >> uint(d & 1)) & 1) == 0 ? -2.0 : 2.0
			if (cluster & 2) != 0 && d >= 2 do center += 1.5
			g_ws.points[i * dims + d] = center + (rand_unit_f64(&rng) - 0.5) * 0.6
		}
	}

	init_rng := u64(0x1234_5678_9ABC_DEF0)
	kmeans_plusplus_seed(&g_ws.points[0], n, dims, k, &g_ws.centroids[0], &g_ws.min_d2[0], &init_rng)

	// Save initial centroids for brute-force Lloyd's reference
	ref_cent: [16]f64
	ref_new:  [16]f64
	ref_cnt:  [4]i32
	ref_asg:  [48]i32
	for i := 0; i < k * dims; i += 1 {
		ref_cent[i] = g_ws.centroids[i]
	}

	elkan_run(&g_ws, n, dims, k, 20)

	// Run standard Lloyd's from exact same initial centroids
	for iter := 0; iter < 20; iter += 1 {
		changed := 0
		for i := 0; i < n; i += 1 {
			best_c := 0
			best_d2 := sq_dist(&g_ws.points[i * dims], &ref_cent[0], dims)
			for c := 1; c < k; c += 1 {
				d2 := sq_dist(&g_ws.points[i * dims], &ref_cent[c * dims], dims)
				if d2 < best_d2 {
					best_d2 = d2
					best_c = c
				}
			}
			if iter == 0 || ref_asg[i] != i32(best_c) {
				changed += 1
				ref_asg[i] = i32(best_c)
			}
		}
		for c := 0; c < k; c += 1 {
			ref_cnt[c] = 0
			for d := 0; d < dims; d += 1 do ref_new[c * dims + d] = 0.0
		}
		for i := 0; i < n; i += 1 {
			c := int(ref_asg[i])
			ref_cnt[c] += 1
			for d := 0; d < dims; d += 1 do ref_new[c * dims + d] += g_ws.points[i * dims + d]
		}
		max_del := 0.0
		for c := 0; c < k; c += 1 {
			if ref_cnt[c] > 0 {
				inv := 1.0 / f64(ref_cnt[c])
				for d := 0; d < dims; d += 1 do ref_new[c * dims + d] *= inv
			} else {
				for d := 0; d < dims; d += 1 do ref_new[c * dims + d] = ref_cent[c * dims + d]
			}
			del := euclid_dist(&ref_cent[c * dims], &ref_new[c * dims], dims)
			if del > max_del do max_del = del
			for d := 0; d < dims; d += 1 do ref_cent[c * dims + d] = ref_new[c * dims + d]
		}
		if changed == 0 && max_del <= 1e-10 do break
	}

	ref_sse := 0.0
	for i := 0; i < n; i += 1 {
		c := int(ref_asg[i])
		ref_sse += sq_dist(&g_ws.points[i * dims], &ref_cent[c * dims], dims)
		if g_ws.assign[i] != ref_asg[i] do return false
	}

	return mvp_abs(g_ws.inertia - ref_sse) <= 1e-8
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	if !verify_kat() {
		return 0xDEAD0003
	}

	n := MAX_N
	dims := MAX_D
	k := MAX_K
	rng := u64(0xE1CA_0051_4096_BEEF)

	// Generate 512 points in 24D around 16 well-separated cluster centers
	for i := 0; i < n; i += 1 {
		cls := i % k
		angle := f64(cls) * (TWO_PI / f64(k))
		for d := 0; d < dims; d += 1 {
			center := 2.8 * mvp_cos(angle + f64(d) * 0.55) + 1.4 * mvp_sin(angle * 2.0 - f64(d) * 0.35)
			jitter := (rand_unit_f64(&rng) - 0.5) * 0.9
			g_ws.points[i * dims + d] = center + jitter
		}
	}

	seed_rng := u64(0xCAFE_5EED_0016_0024)
	kmeans_plusplus_seed(&g_ws.points[0], n, dims, k, &g_ws.centroids[0], &g_ws.min_d2[0], &seed_rng)
	elkan_run(&g_ws, n, dims, k, 35)

	// Verify Elkan genuinely pruned distance checks
	naive_evals := u64(g_ws.iters_run) * u64(n) * u64(k)
	if g_ws.dist_evals >= naive_evals / 2 {
		return 0xDEAD0004
	}

	h := u64(14695981039346656037)
	h = fnv1a64_u64(h, u64(g_ws.iters_run))
	h = fnv1a64_u64(h, g_ws.dist_evals)
	h = fnv1a64_u64(h, g_ws.skipped_pts)
	h = fnv1a64_u64(h, g_ws.skipped_cands)
	h = fnv1a64_f64(h, g_ws.inertia)

	for i := 0; i < n; i += 1 {
		h = fnv1a64_u64(h, u64(g_ws.assign[i]))
	}
	for c := 0; c < k; c += 1 {
		h = fnv1a64_u64(h, u64(g_ws.counts[c]))
		for d := 0; d < dims; d += 1 {
			h = fnv1a64_f64(h, g_ws.centroids[c * dims + d])
		}
	}

	return h
}
