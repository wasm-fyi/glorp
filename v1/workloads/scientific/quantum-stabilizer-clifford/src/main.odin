package main

@(export)
benchmark :: proc "contextless" () -> u64 {
	rng: Rng
	rng_seed(&rng, 0x5155414E54554D31)

	h_ghz, ok_ghz := verify_ghz_512(&g_tab, &rng)
	if !ok_ghz {
		return 0xDEAD0001
	}

	h_qec := run_surface_code_qec(&g_tab, &rng)
	h_rand := run_random_clifford_512(&g_tab, &rng)

	out := u64(14695981039346656037)
	out = fnv1a_u64(out, h_ghz)
	out = fnv1a_u64(out, h_qec)
	out = fnv1a_u64(out, h_rand)
	return out
}
