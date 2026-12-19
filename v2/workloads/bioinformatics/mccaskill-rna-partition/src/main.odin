package main

g_ws: PartitionWorkspace
g_mw: MeaWorkspace

fnv1a_u64 :: proc "contextless" (h_in: u64, v_in: u64) -> u64 {
	h := h_in
	v := v_in
	for i := 0; i < 8; i += 1 {
		h ~= (v & 0xFF)
		h *= 1099511628211
		v >>= 8
	}
	return h
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

// Synthesize structured RNA motifs (hairpins, cloverleaf-like stems, internal loops)
build_structured_rna :: proc "contextless" (buf: []u8, seed_in: u64, mode: int) {
	n := len(buf)
	rng := seed_in
	// Start with pseudo-random nucleotides
	for i := 0; i < n; i += 1 {
		buf[i] = u8(splitmix64(&rng) & 3)
	}
	// Plant complementary stem arms so folding produces multi-stem & multibranch ensembles
	// A(0)<->U(3), C(1)<->G(2) via (3 - base)
	plant_stem :: proc "contextless" (s: []u8, start_l, start_r, length: int, r: ^u64) {
		for k := 0; k < length; k += 1 {
			if start_l + k < start_r - k {
				b := u8(splitmix64(r) & 3)
				// Bias slightly toward G-C stems
				if (splitmix64(r) & 3) == 0 { b = 1 }
				s[start_l + k] = b
				s[start_r - k] = 3 - b
			}
		}
	}

	if mode == 0 {
		// tRNA-like 3-stem cloverleaf inside outer acceptor stem
		plant_stem(buf, 0, n - 1, 7, &rng)
		plant_stem(buf, 9, 24, 5, &rng)
		plant_stem(buf, 27, 45, 6, &rng)
		plant_stem(buf, 48, n - 9, 5, &rng)
	} else if mode == 1 {
		// Long stem-loop with internal bulge
		plant_stem(buf, 2, n - 3, 10, &rng)
		plant_stem(buf, 15, n - 14, 9, &rng)
	} else {
		// Two competing alternative folds (riboswitch bistable ensemble!)
		plant_stem(buf, 4, 34, 8, &rng)
		plant_stem(buf, 38, n - 5, 8, &rng)
		plant_stem(buf, 16, 48, 7, &rng)
	}
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	g_ws = {}
	g_mw = {}
	h := u64(14695981039346656037)
	seq_buf: [MAX_N]u8

	lengths := [6]int{64, 68, 72, 76, 80, 84}
	for s := 0; s < 6; s += 1 {
		n := lengths[s]
		seed := u64(0x524E41464F4C4400) + u64(s) * 0x9e3779b97f4a7c15
		build_structured_rna(seq_buf[:n], seed, s % 3)

		init_workspace(&g_ws, seq_buf[:n])
		forward_partition(&g_ws)
		backward_probabilities(&g_ws)
		metrics, struct_mix := analyze_ensemble(&g_ws, &g_mw)

		h = fnv1a_u64(h, u64(i64(metrics.ensemble_free_energy * 1000.0)))
		h = fnv1a_u64(h, u64(i64(metrics.ensemble_diversity * 1000.0)))
		h = fnv1a_u64(h, u64(i64(metrics.mean_entropy * 10000.0)))
		h = fnv1a_u64(h, u64(metrics.centroid_bp_count))
		h = fnv1a_u64(h, u64(metrics.mea_bp_count))
		h = fnv1a_u64(h, u64(metrics.quantized_bpp_sum))
		h = fnv1a_u64(h, struct_mix)
	}

	return h
}
