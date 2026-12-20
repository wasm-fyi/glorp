package main

g_rows: [NUM_ROWS]Row
g_scratch: [NUM_ROWS]Row
g_results: [NUM_ROWS]WindowResult
g_parts: [NUM_ROWS]Partition

splitmix64 :: proc "contextless" (s: ^u64) -> u64 {
	s^ += 0x9e3779b97f4a7c15
	z := s^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

fnv_mix_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for b in 0 ..< 8 {
		acc ~= (v >> u64(b * 8)) & 0xff
		acc *= 0x100000001b3
	}
	return acc
}

@(export)
benchmark :: proc "c" () -> u64 {
	rng: u64 = 0x517CC1B727220A95

	// Generate deterministic unsorted analytical relation with varied partition sizes and ties
	for i in 0 ..< NUM_ROWS {
		r1 := splitmix64(&rng)
		r2 := splitmix64(&rng)
		// 48 partitions (some larger, some tiny)
		pkey := i32(r1 % 48)
		if (r1 & 31) == 0 {
			pkey = i32(48 + (r1 % 16))
		}
		// Order key quantized to create frequent peer ties
		okey := i64((r1 >> 12) % 400) * 5 - 1000
		val := i64(i32(r2 & 0xffff)) - 32768
		g_rows[i] = Row {
			partition_key = pkey,
			row_id        = u32(i),
			order_key     = okey,
			value         = val,
		}
	}

	stable_sort_rows(g_rows[:], g_scratch[:])
	n_parts := find_partitions(g_rows[:], g_parts[:])

	for p in 0 ..< n_parts {
		part := g_parts[p]
		eval_partition_window(
			g_rows[part.start:part.end],
			g_results[part.start:part.end],
			3,
			2,
			45,
			25,
		)
		// Verify first 12 partitions against O(N^2) reference oracle
		if p < 12 {
			if !verify_partition_naive(
				g_rows[part.start:part.end],
				g_results[part.start:part.end],
				3,
				2,
				45,
				25,
			) {
				return 0
			}
		}
	}

	h: u64 = 0xcbf29ce484222325
	h = fnv_mix_u64(h, u64(n_parts))
	for i in 0 ..< NUM_ROWS {
		res := g_results[i]
		h = fnv_mix_u64(h, u64(res.row_number) | (u64(res.rank) << 32))
		h = fnv_mix_u64(h, u64(res.dense_rank) | (u64(res.rows_count) << 32))
		h = fnv_mix_u64(h, transmute(u64)res.lag2)
		h = fnv_mix_u64(h, transmute(u64)res.lead2)
		h = fnv_mix_u64(h, transmute(u64)res.running_sum)
		h = fnv_mix_u64(h, transmute(u64)res.rows_sum)
		h = fnv_mix_u64(h, transmute(u64)res.rows_min)
		h = fnv_mix_u64(h, transmute(u64)res.rows_max)
		h = fnv_mix_u64(h, transmute(u64)res.range_sum)
		h = fnv_mix_u64(h, u64(res.range_count))
		h = fnv_mix_u64(h, transmute(u64)res.range_min)
		h = fnv_mix_u64(h, transmute(u64)res.range_max)
	}
	return h
}
