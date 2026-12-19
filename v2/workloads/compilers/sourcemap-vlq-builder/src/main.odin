package sourcemap

g_state: SourceMapState

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

fnv1a_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	res := h ~ v
	return res * 1099511628211
}

zero_state :: proc "contextless" (st: ^SourceMapState) {
	raw := ([^]u8)(st)
	// Explicit clear guarantees idempotency across calls.
	for i := 0; i < size_of(SourceMapState); i += 1 {
		raw[i] = 0
	}
}

run_scenario :: proc "contextless" (seed_in: u64, num_records: int, max_lines: i32) -> u64 {
	zero_state(&g_state)
	rng := seed_in

	// Generate deterministic compiler line-table records in scrambled order
	// with gaps, unmapped segments, negative deltas, and named symbols.
	g_state.record_count = num_records
	for i := 0; i < num_records; i += 1 {
		r0 := splitmix64(&rng)
		r1 := splitmix64(&rng)
		r2 := splitmix64(&rng)

		gen_line := i32(r0 % u64(max_lines))
		// Ensure unique (gen_line, gen_col) ordering by mixing in i
		gen_col := i32((r0 >> 16) % 240) * 8 + i32(i & 7)

		has_src := (r1 & 15) != 0
		src_idx: i32 = -1
		orig_line: i32 = -1
		orig_col: i32 = -1
		name_idx: i32 = -1

		if has_src {
			src_idx = i32((r1 >> 4) % 16)
			orig_line = i32((r1 >> 12) % 2048)
			orig_col = i32((r2) % 180)
			if (r2 & 3) != 0 {
				name_idx = i32((r2 >> 10) % 64)
			}
		}

		g_state.records[i] = LineRecord{
			gen_line  = gen_line,
			gen_col   = gen_col,
			src_idx   = src_idx,
			orig_line = orig_line,
			orig_col  = orig_col,
			name_idx  = name_idx,
			has_src   = has_src,
		}
	}

	mlen := build_mappings(&g_state)
	ok := parse_and_index_mappings(&g_state)

	h: u64 = 14695981039346656037
	h = fnv1a_u64(h, u64(mlen))
	h = fnv1a_u64(h, u64(g_state.decoded_count))
	h = fnv1a_u64(h, ok ? 1 : 0)

	// Verify round-trip fidelity for every sorted record
	mismatches: u64 = 0
	if g_state.decoded_count == g_state.record_count {
		for i := 0; i < g_state.record_count; i += 1 {
			a := g_state.records[i]
			b := g_state.decoded[i]
			if a.gen_line != b.gen_line || a.gen_col != b.gen_col ||
			   a.has_src != b.has_src || a.src_idx != b.src_idx ||
			   a.orig_line != b.orig_line || a.orig_col != b.orig_col ||
			   a.name_idx != b.name_idx {
				mismatches += 1
			}
		}
	} else {
		mismatches += 9999
	}
	h = fnv1a_u64(h, mismatches)
	h = fnv1a_u64(h, simd_hash_bytes(g_state.mappings_buf[:], mlen))

	// Execute 1024 binary-search position lookups across generated lines & columns
	hits: u64 = 0
	for q := 0; q < 1024; q += 1 {
		qr := splitmix64(&rng)
		q_line := i32(qr % u64(max_lines))
		q_col := i32((qr >> 16) % 1920)
		rec, found := lookup_position(&g_state, q_line, q_col)
		if found {
			hits += 1
			h = fnv1a_u64(h, u64(rec.gen_col))
			if rec.has_src {
				h = fnv1a_u64(h, u64(rec.src_idx) * 131 + u64(rec.orig_line) * 17 + u64(rec.orig_col))
				if rec.name_idx >= 0 {
					h = fnv1a_u64(h, u64(rec.name_idx))
				}
			}
		}
	}
	h = fnv1a_u64(h, hits)
	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	h1 := run_scenario(0x517cc1b727220a95, 1400, 260)
	h2 := run_scenario(0x94d049bb133111eb, 1800, 420)
	return fnv1a_u64(h1, h2)
}
