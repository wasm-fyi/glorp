package main

NUM_READ_PAIRS :: 128

g_ref_buf: [MAX_SEQ]u8
g_qry_buf: [MAX_SEQ]u8

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	z := state^ + 0x9E3779B97F4A7C15
	state^ = z
	z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ~ (z >> 27)) * 0x94D049BB133111EB
	return z ~ (z >> 31)
}

generate_read_pair :: proc "contextless" (pair_idx: i32, target_k: i32) -> (i32, i32) {
	BASES := [4]u8{'A', 'C', 'G', 'T'}
	rng := u64(0xE017BA0D_12340000) ~ (u64(pair_idx) * 0x9E3779B97F4A7C15) ~ (u64(target_k) * 0xBF58476D1CE4E5B9)

	m: i32 = 120 + (pair_idx & 31)
	for i: i32 = 0; i < m; i += 1 {
		r := splitmix64(&rng)
		g_ref_buf[i] = BASES[r & 3]
		g_qry_buf[i] = g_ref_buf[i]
	}

	kind := pair_idx % 5
	if kind == 4 {
		// Unrelated decoy read (should early-abort quickly!)
		for i: i32 = 0; i < m; i += 1 {
			r := splitmix64(&rng)
			g_qry_buf[i] = BASES[r & 3]
		}
		return m, m
	}

	// Choose controlled edit budget: 0..k for hits (kind 0,1,2), k+1..k+4 for near-misses (kind 3)
	n_edits: i32 = 0
	if kind == 3 {
		n_edits = target_k + 1 + (pair_idx & 3)
	} else if target_k > 0 {
		n_edits = (pair_idx * 3 + 1) % (target_k + 1)
	}

	n := m
	// Apply substitutions, insertions, and deletions deterministically
	for e: i32 = 0; e < n_edits; e += 1 {
		r := splitmix64(&rng)
		op := (e + pair_idx) % 4
		if op == 0 && n + 1 < MAX_SEQ {
			// Insertion at pos
			pos := i32(r % u64(n + 1))
			for j := n; j > pos; j -= 1 {
				g_qry_buf[j] = g_qry_buf[j - 1]
			}
			g_qry_buf[pos] = BASES[(r >> 8) & 3]
			n += 1
		} else if op == 1 && n > 64 {
			// Deletion at pos
			pos := i32(r % u64(n))
			for j := pos; j < n - 1; j += 1 {
				g_qry_buf[j] = g_qry_buf[j + 1]
			}
			n -= 1
		} else {
			// Substitution
			pos := i32(r % u64(n))
			orig := g_qry_buf[pos]
			alt := BASES[((r >> 8) & 3)]
			if alt == orig {
				alt = orig == 'A' ? 'G' : 'A'
			}
			g_qry_buf[pos] = alt
		}
	}

	return m, n
}
