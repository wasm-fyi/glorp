package main

NUM_POPS :: 5

g_pops: [NUM_POPS]PackedHLL
g_unpacked_a: UnpackedHLL
g_unpacked_b: UnpackedHLL
g_merged: PackedHLL

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h
	w := v
	for i := 0; i < 8; i += 1 {
		x ~= w & 0xFF
		x *= 1099511628211
		w >>= 8
	}
	return x
}

// Simulate edge PoP visitor stream with Zipf-like repeat visits
ingest_pop_stream :: proc "contextless" (dst: ^PackedHLL, unique_target: u32, total_requests: u32, id_offset: u64, seed: u64) {
	packed_clear(dst)
	rng := seed
	for i: u32 = 0; i < total_requests; i += 1 {
		rng = splitmix64(rng + u64(i))
		// Skewed index: 65% hot cohort (first 20% of visitors), 35% full cohort
		bucket: u64
		if (rng & 0xFF) < 166 {
			hot_cap := u64(unique_target / 5 + 1)
			bucket = ((rng >> 8) % hot_cap)
		} else {
			bucket = ((rng >> 16) % u64(unique_target))
		}
		visitor_key := id_offset + bucket
		// Hash simulated IPv4/IPv6 + UA key
		h := splitmix64(visitor_key ~ 0xA5A55A5A01234567)
		hll_add_hash(dst, h)
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037

	// 5 edge PoPs with different scales and overlapping global traffic
	// PoP 0: ~250 unique (linear counting range)
	ingest_pop_stream(&g_pops[0], 250,   1500,  0,      0x1010101010101010)
	// PoP 1: ~4800 unique (bias-corrected small/medium range)
	ingest_pop_stream(&g_pops[1], 4800,  20000, 1000,   0x2020202020202020)
	// PoP 2: ~18000 unique (bias transition range)
	ingest_pop_stream(&g_pops[2], 18000, 60000, 4000,   0x3030303030303030)
	// PoP 3: ~65000 unique (high-cardinality pure HLL range)
	ingest_pop_stream(&g_pops[3], 65000, 180000, 20000, 0x4040404040404040)
	// PoP 4: ~32000 unique, overlapping heavily with PoP 2 & 3
	ingest_pop_stream(&g_pops[4], 32000, 90000, 12000,  0x5050505050505050)

	// Count individual PoPs
	for p := 0; p < NUM_POPS; p += 1 {
		hll_unpack(&g_pops[p], &g_unpacked_a)
		est := hll_count_unpacked(&g_unpacked_a)
		if est == 0 {
			return 0xDEAD0001
		}
		h = fnv1a64_u64(h, est)
	}

	// SIMD merge PoP 0..4 into global union sketch
	hll_unpack(&g_pops[0], &g_unpacked_a)
	for p := 1; p < NUM_POPS; p += 1 {
		hll_unpack(&g_pops[p], &g_unpacked_b)
		hll_merge_simd(&g_unpacked_a, &g_unpacked_b)
	}
	global_est := hll_count_unpacked(&g_unpacked_a)
	if global_est < 60000 || global_est > 110000 {
		return 0xDEAD0002
	}
	h = fnv1a64_u64(h, global_est)

	// Re-pack merged sketch and hash packed 6-bit words
	hll_pack(&g_unpacked_a, &g_merged)
	for i := 0; i < HLL_PACKED_BYTES; i += 8 {
		w := (^u64)(&g_merged.packed[i])^
		h = fnv1a64_u64(h, w)
	}

	return h
}
