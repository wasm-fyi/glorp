package main

g_radix_scratch: [MAX_TRIS]MortonEntry
g_radix_counts: [256]u32

// 4-pass 8-bit LSB radix sort on 30-bit Morton codes (stable, preserves prim_idx order on ties).
radix_sort_morton :: proc "contextless" (entries: []MortonEntry) {
	n := len(entries)
	if n <= 1 {
		return
	}

	src := entries
	dst := g_radix_scratch[:n]

	for pass: u32 = 0; pass < 4; pass += 1 {
		shift := pass * 8
		for b in 0 ..< 256 {
			g_radix_counts[b] = 0
		}

		for i in 0 ..< n {
			bucket := (src[i].code >> shift) & 0xFF
			g_radix_counts[bucket] += 1
		}

		// Exclusive prefix sum
		total: u32 = 0
		for b in 0 ..< 256 {
			c := g_radix_counts[b]
			g_radix_counts[b] = total
			total += c
		}

		for i in 0 ..< n {
			e := src[i]
			bucket := (e.code >> shift) & 0xFF
			pos := g_radix_counts[bucket]
			g_radix_counts[bucket] = pos + 1
			dst[pos] = e
		}

		// Swap src and dst slices
		tmp := src
		src = dst
		dst = tmp
	}
	// 4 passes (even) leaves sorted output back in `entries`.
}

verify_morton_sorted :: proc "contextless" (entries: []MortonEntry) -> bool {
	for i := 1; i < len(entries); i += 1 {
		if entries[i].code < entries[i - 1].code {
			return false
		}
		if entries[i].code == entries[i - 1].code && entries[i].prim_idx < entries[i - 1].prim_idx {
			return false
		}
	}
	return true
}
