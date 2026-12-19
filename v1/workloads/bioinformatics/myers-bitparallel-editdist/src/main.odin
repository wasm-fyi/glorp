package main

REF_LEN :: 2048
READ_LEN :: 64
NUM_READS :: 192

g_ref: [REF_LEN]u8
g_read: [READ_LEN]u8
g_target: [80]u8

fnv1a64_u32 :: proc "contextless" (h_in: u64, v: u32) -> u64 {
	h := h_in
	for s: u32 = 0; s < 32; s += 8 {
		h ~= u64((v >> s) & 0xFF)
		h *= 1099511628211
	}
	return h
}

splitmix64 :: proc "contextless" (st: ^u64) -> u64 {
	st^ += 0x9E3779B97F4A7C15
	z := st^
	z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ~ (z >> 27)) * 0x94D049BB133111EB
	return z ~ (z >> 31)
}

dna_base :: proc "contextless" (idx: u64) -> u8 {
	switch idx & 3 {
	case 0: return 'A'
	case 1: return 'C'
	case 2: return 'G'
	case:   return 'T'
	}
}

verify_myers_invariants :: proc "contextless" () -> bool {
	rng: u64 = 0x123456789ABCDEF0
	a: [64]u8
	b: [80]u8

	for trial := 0; trial < 24; trial += 1 {
		m := 1 + int(splitmix64(&rng) % 64)
		n := 1 + int(splitmix64(&rng) % 80)
		for i := 0; i < m; i += 1 {
			a[i] = dna_base(splitmix64(&rng))
		}
		for j := 0; j < n; j += 1 {
			b[j] = dna_base(splitmix64(&rng))
		}
		got := myers_global_edit_distance(a[:m], b[:n])
		exp := wagner_fischer_ref(a[:m], b[:n])
		if got != exp do return false
	}

	// Self-distance must be 0
	if myers_global_edit_distance(a[:64], a[:64]) != 0 do return false
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_myers_invariants() do return 0xDEAD0001

	rng: u64 = 0xCAFE_BABE_2026_0001
	for i := 0; i < REF_LEN; i += 1 {
		g_ref[i] = dna_base(splitmix64(&rng))
	}

	checksum: u64 = 14695981039346656037

	for r := 0; r < NUM_READS; r += 1 {
		pos := int(splitmix64(&rng) % (REF_LEN - 96))

		// Synthesize a 64bp read prefix with substitutions and indels from g_ref[pos..]
		ri := pos
		wi := 0
		for wi < READ_LEN {
			op := splitmix64(&rng) % 100
			if op < 5 {
				// Substitution
				alt := (base_idx(g_ref[ri]) + 1 + u32(splitmix64(&rng) % 3)) & 3
				g_read[wi] = dna_base(u64(alt))
				wi += 1
				ri += 1
			} else if op < 7 {
				// Insertion
				g_read[wi] = dna_base(splitmix64(&rng))
				wi += 1
			} else if op < 9 {
				// Deletion
				ri += 1
			} else {
				g_read[wi] = g_ref[ri]
				wi += 1
				ri += 1
			}
		}

		// Copy a 72bp candidate window for global Myers distance
		for k := 0; k < 72; k += 1 {
			g_target[k] = g_ref[pos + k]
		}
		g_dist := myers_global_edit_distance(g_read[:READ_LEN], g_target[:72])

		// Semi-global alignment across a 256bp local reference window
		win_start := pos - 32
		if win_start < 0 do win_start = 0
		win_end := win_start + 256
		if win_end > REF_LEN do win_end = REF_LEN
		sg_dist, sg_end := myers_semiglobal_match(g_read[:READ_LEN], g_ref[win_start:win_end])

		checksum = fnv1a64_u32(checksum, g_dist)
		checksum = fnv1a64_u32(checksum, sg_dist)
		checksum = fnv1a64_u32(checksum, sg_end)
	}

	return checksum
}
