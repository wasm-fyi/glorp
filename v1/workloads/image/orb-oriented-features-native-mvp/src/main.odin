package main

g_pyr_a:     Pyramid
g_pyr_b:     Pyramid
g_scratch:   FastScratch
g_brief_tbl: BriefTable
g_set_a:     FeatureSet
g_set_b:     FeatureSet
g_matches:   [MAX_KEYPOINTS]Match

@(export)
benchmark :: proc "c" () -> u64 {
	init_brief_table(&g_brief_tbl)

	h: u64 = 14695981039346656037

	// Extract reference view A (upright)
	synthesize_transformed_view(&g_pyr_a, 0.0, 1.0, 0.0, 0.0)
	build_pyramid(&g_pyr_a)
	detect_fast_harris_orb(&g_pyr_a, &g_scratch, &g_set_a)
	compute_rbrief_descriptors(&g_pyr_a, &g_brief_tbl, &g_set_a)

	if g_set_a.count < 32 {
		return 0xDEAD0001
	}

	// Test matching against two rotated/scaled/shifted query views
	ViewCfg :: struct { angle, scale, tx, ty: f32 }
	views := [2]ViewCfg{
		{0.38, 0.94, 3.0, -2.0},
		{-0.45, 1.04, -2.5, 3.0},
	}

	for v in 0..<2 {
		cfg := views[v]
		synthesize_transformed_view(&g_pyr_b, cfg.angle, cfg.scale, cfg.tx, cfg.ty)
		build_pyramid(&g_pyr_b)
		detect_fast_harris_orb(&g_pyr_b, &g_scratch, &g_set_b)
		compute_rbrief_descriptors(&g_pyr_b, &g_brief_tbl, &g_set_b)

		n_match := match_orb_crosscheck(&g_set_a, &g_set_b, 68, g_matches[:])
		if g_set_b.count < 24 || n_match < 8 {
			return 0xDEAD0010 + u64(v)
		}

		h = fnv1a64_u64(h, u64(g_set_a.count))
		h = fnv1a64_u64(h, u64(g_set_b.count))
		h = fnv1a64_u64(h, u64(n_match))

		for i in 0..<g_set_b.count {
			kp := g_set_b.kp[i]
			h = fnv1a64_u64(h, u64(kp.x) | (u64(kp.y) << 16) | (u64(kp.octave) << 32))
			for w in 0..<8 {
				h = fnv1a64_u64(h, u64(g_set_b.desc[i][w]))
			}
		}
		for m in 0..<n_match {
			mt := g_matches[m]
			h = fnv1a64_u64(h, u64(mt.idx_a) | (u64(mt.idx_b) << 16) | (u64(mt.dist) << 32))
		}
	}

	return h
}
