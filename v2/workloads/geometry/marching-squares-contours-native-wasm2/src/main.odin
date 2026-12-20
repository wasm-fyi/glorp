package main

g_ms: Marching_State

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 0x100000001b3
	}
	return acc
}

quantize_coord :: proc "contextless" (v: f64) -> u64 {
	return u64(v * 65536.0 + 0.5)
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037

	// 1. Metaball scalar fields (96x96 and 128x128) across 4 iso-levels each
	iso_meta := [4]f64{0.18, 0.34, 0.52, 0.72}
	dims := [2]int{96, 128}
	for di := 0; di < 2; di += 1 {
		n := dims[di]
		generate_metaball_field(g_ms.field[:n * n], n, n, u64(di + 1))
		for li := 0; li < 4; li += 1 {
			st := extract_contours(&g_ms, n, n, iso_meta[li])
			h = fnv1a64_u64(h, u64(st.vert_count))
			h = fnv1a64_u64(h, u64(st.seg_count))
			h = fnv1a64_u64(h, u64(st.closed_loops))
			h = fnv1a64_u64(h, u64(st.open_polylines))
			h = fnv1a64_u64(h, u64(st.saddle_cells))
			h = fnv1a64_u64(h, st.total_arc_len_q)
			h = fnv1a64_u64(h, st.total_area_q)

			for vi: u32 = 0; vi < g_ms.vert_count; vi += 7 {
				v := g_ms.verts[vi]
				h = fnv1a64_u64(h, quantize_coord(v.x))
				h = fnv1a64_u64(h, quantize_coord(v.y))
			}
		}
	}

	// 2. Checkerboard saddle lattice (112x112) stressing asymptotic saddle disambiguation
	generate_saddle_lattice(g_ms.field[:112 * 112], 112, 112)
	iso_saddle := [4]f64{-0.25, -0.05, 0.05, 0.25}
	for li := 0; li < 4; li += 1 {
		st := extract_contours(&g_ms, 112, 112, iso_saddle[li])
		h = fnv1a64_u64(h, u64(st.vert_count))
		h = fnv1a64_u64(h, u64(st.seg_count))
		h = fnv1a64_u64(h, u64(st.closed_loops))
		h = fnv1a64_u64(h, u64(st.saddle_cells))
		h = fnv1a64_u64(h, st.total_arc_len_q)
		h = fnv1a64_u64(h, st.total_area_q)
	}

	return h
}
