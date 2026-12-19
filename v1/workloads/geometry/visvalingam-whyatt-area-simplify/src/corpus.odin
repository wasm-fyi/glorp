package main

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

rand_unit_signed :: proc "contextless" (state: ^u64) -> f64 {
	r := splitmix64(state) >> 11
	return (f64(r) * (1.0 / 4503599627370496.0)) - 1.0 // [-1, 1)
}

// Generate cartographic fractal Brownian coastline via iterative midpoint displacement.
generate_coastline :: proc "contextless" (xs, ys: []f64, target_n: i32, seed: u64) -> i32 {
	rng := seed
	// Start with 16 coarse control segments and subdivide until >= target_n
	cur_n: i32 = 16
	if cur_n > target_n do cur_n = target_n

	for i: i32 = 0; i < cur_n; i += 1 {
		t := f64(i) / f64(cur_n - 1)
		xs[i] = t * 1000.0
		ys[i] = rand_unit_signed(&rng) * 80.0
	}

	amp: f64 = 45.0
	for cur_n * 2 - 1 <= target_n && cur_n * 2 - 1 <= MAX_VERTS {
		new_n := cur_n * 2 - 1
		// Expand backward in-place
		for i := cur_n - 1; i >= 0; i -= 1 {
			xs[2 * i] = xs[i]
			ys[2 * i] = ys[i]
		}
		for i: i32 = 0; i < cur_n - 1; i += 1 {
			idx := 2 * i + 1
			mx := 0.5 * (xs[2 * i] + xs[2 * i + 2])
			my := 0.5 * (ys[2 * i] + ys[2 * i + 2])
			dx := xs[2 * i + 2] - xs[2 * i]
			dy := ys[2 * i + 2] - ys[2 * i]
			// Perpendicular displacement with deterministic jitter
			jitter := rand_unit_signed(&rng) * amp
			xs[idx] = mx - dy * 0.08 * rand_unit_signed(&rng)
			ys[idx] = my + jitter + dx * 0.02 * rand_unit_signed(&rng)
		}
		cur_n = new_n
		amp *= 0.58
	}
	return cur_n
}

// Generate closed island polygon via deterministic harmonic radial modulation (no trig needed).
generate_closed_island :: proc "contextless" (xs, ys: []f64, n: i32, seed: u64) -> i32 {
	rng := seed
	cnt := n
	if cnt > MAX_VERTS do cnt = MAX_VERTS

	// Piecewise Chebyshev-like polygon around a 4-corner base subdivided with radial noise
	for i: i32 = 0; i < cnt; i += 1 {
		// Map i in [0, cnt) to perimeter of diamond/octagon smoothed with fBm perturbations
		phase := (4.0 * f64(i)) / f64(cnt)
		side := i32(phase)
		frac := phase - f64(side)
		bx, by: f64
		switch side & 3 {
		case 0:
			bx = 1.0 - frac
			by = frac
		case 1:
			bx = -frac
			by = 1.0 - frac
		case 2:
			bx = -1.0 + frac
			by = -frac
		case:
			bx = frac
			by = -1.0 + frac
		}
		r_mod := 220.0 + rand_unit_signed(&rng) * 35.0
		xs[i] = bx * r_mod
		ys[i] = by * r_mod
	}
	return cnt
}
