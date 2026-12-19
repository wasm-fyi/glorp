package main

Sat_Spec :: struct {
	n_vars:    i32,
	n_clauses: i32,
	seed:      u64,
}

g_secret: [MAX_VARS]i8

// Builds a hard quiet-planted random 3-SAT instance around threshold ratio alpha ~ 4.1-4.2.
// Rejects only the all-false assignment under `secret` with balanced literal distributions
// so local majority heuristics fail while SP + decimation converges cleanly.
build_threshold_3sat :: proc "contextless" (fg: ^Factor_Graph, spec: Sat_Spec) {
	fg.n_vars = spec.n_vars
	fg.n_clauses = spec.n_clauses
	rng := Rng{s = spec.seed}

	for v: i32 = 0; v < spec.n_vars; v += 1 {
		g_secret[v] = (rng_next(&rng) & 1) == 0 ? 1 : -1
	}

	for c: i32 = 0; c < spec.n_clauses; c += 1 {
		v0 := rng_intn(&rng, spec.n_vars)
		v1 := rng_intn(&rng, spec.n_vars)
		for v1 == v0 {
			v1 = rng_intn(&rng, spec.n_vars)
		}
		v2 := rng_intn(&rng, spec.n_vars)
		for v2 == v0 || v2 == v1 {
			v2 = rng_intn(&rng, spec.n_vars)
		}

		// Quiet-planted 3-SAT clause distribution (q1=3/7, q2=3/7, q3=1/7) avoids trivial bias
		r := rng_intn(&rng, 7)
		s0: i8
		s1: i8
		s2: i8
		if r < 3 {
			// 1 satisfied literal under secret
			pick := rng_intn(&rng, 3)
			s0 = pick == 0 ? g_secret[v0] : -g_secret[v0]
			s1 = pick == 1 ? g_secret[v1] : -g_secret[v1]
			s2 = pick == 2 ? g_secret[v2] : -g_secret[v2]
		} else if r < 6 {
			// 2 satisfied literals under secret
			pick := rng_intn(&rng, 3)
			s0 = pick == 0 ? -g_secret[v0] : g_secret[v0]
			s1 = pick == 1 ? -g_secret[v1] : g_secret[v1]
			s2 = pick == 2 ? -g_secret[v2] : g_secret[v2]
		} else {
			// 3 satisfied literals under secret
			s0 = g_secret[v0]
			s1 = g_secret[v1]
			s2 = g_secret[v2]
		}

		fg.orig_var[c][0] = v0
		fg.orig_var[c][1] = v1
		fg.orig_var[c][2] = v2
		fg.orig_sign[c][0] = s0
		fg.orig_sign[c][1] = s1
		fg.orig_sign[c][2] = s2
	}

	fg_build_occurrences(fg)
}
