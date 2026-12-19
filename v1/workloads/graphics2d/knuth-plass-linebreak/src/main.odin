package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 0x100000001b3
	}
	return acc
}

g_stream: ItemStream
g_result: LayoutResult

verify_golden_kp :: proc "contextless" (checksum: ^u64) -> bool {
	build_golden_tricky_paragraph(&g_stream)
	cols := [1]f64{180.0}
	if !solve_knuth_plass(&g_stream, cols[:], &g_result) {
		return false
	}
	greedy_d := solve_greedy_baseline(&g_stream, 180.0)
	// Knuth-Plass optimal demerit MUST be <= greedy baseline demerit
	if g_result.total_demerit > greedy_d + 1e-6 || g_result.num_lines < 2 {
		return false
	}

	checksum^ = fnv1a64_u64(checksum^, u64(g_result.num_lines))
	checksum^ = fnv1a64_u64(checksum^, u64(i64(g_result.total_demerit * 16.0)))
	checksum^ = fnv1a64_u64(checksum^, g_result.box_x_hash)
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 14695981039346656037
	if !verify_golden_kp(&checksum) {
		return 0xDEAD0001
	}

	col_widths: [8]f64
	base_widths := [4]f64{220.0, 280.0, 340.0, 420.0}

	for round: u32 = 0; round < 16; round += 1 {
		n_words := 75 + (round % 5) * 20
		build_procedural_paragraph(&g_stream, 0x9e3779b97f4a7c15 ~ u64(round) * 0xbf58476d1ce4e5b9, n_words)

		bw := base_widths[round & 3]
		// Even rounds: constant column width; odd rounds: shaped drop-cap / inset margin
		if (round & 1) == 0 {
			for i in 0 ..< 8 do col_widths[i] = bw
			if !solve_knuth_plass(&g_stream, col_widths[:1], &g_result) {
				return 0xDEAD0002
			}
		} else {
			col_widths[0] = bw * 0.65
			col_widths[1] = bw * 0.65
			col_widths[2] = bw * 0.75
			for i in 3 ..< 8 do col_widths[i] = bw
			if !solve_knuth_plass(&g_stream, col_widths[:], &g_result) {
				return 0xDEAD0003
			}
		}

		checksum = fnv1a64_u64(checksum, u64(g_result.num_lines))
		checksum = fnv1a64_u64(checksum, u64(i64(g_result.total_demerit * 8.0)))
		checksum = fnv1a64_u64(checksum, g_result.box_x_hash)

		for li: u32 = 0; li < g_result.num_lines; li += 1 {
			lb := g_result.lines[li]
			packed := (u64(lb.start_item) << 40) |
				(u64(lb.end_item) << 20) |
				(u64(lb.fitness_class) << 16) |
				(u64(i64(lb.ratio * 1024.0)) & 0xFFFF)
			checksum = fnv1a64_u64(checksum, packed)
		}
	}

	return checksum
}
