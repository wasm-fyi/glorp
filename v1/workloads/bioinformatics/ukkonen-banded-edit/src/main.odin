package main

fnv64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	thresholds := [4]i32{2, 4, 8, 12}

	h: u64 = 14695981039346656037
	total_accepted: u64 = 0
	total_rejected: u64 = 0
	total_rows: u64 = 0

	for ti := 0; ti < 4; ti += 1 {
		k := thresholds[ti]
		for p: i32 = 0; p < NUM_READ_PAIRS; p += 1 {
			m, n := generate_read_pair(p, k)
			ed, rows := ukkonen_banded_edit(&g_ref_buf[0], m, &g_qry_buf[0], n, k)
			total_rows += u64(rows)

			// Cross-verify against exact full Levenshtein DP on first 24 pairs per threshold
			if p < 24 {
				exact := full_levenshtein_edit(&g_ref_buf[0], m, &g_qry_buf[0], n)
				if exact <= k {
					if ed != exact do return 0xDEAD_0001 ~ u64(p)
				} else {
					if ed != -1 do return 0xDEAD_0002 ~ u64(p)
				}
			}

			if ed >= 0 {
				total_accepted += 1
			} else {
				total_rejected += 1
			}

			rec := (u64(u32(k)) << 40) | (u64(u32(ed)) << 16) | u64(u32(rows))
			h = fnv64(h, rec)
		}
	}

	h = fnv64(h, total_accepted)
	h = fnv64(h, total_rejected)
	h = fnv64(h, total_rows)
	return h
}
