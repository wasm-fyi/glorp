package main

g_path_res: PathResult

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

hash_f64 :: proc "contextless" (h: u64, x: f64) -> u64 {
	q := i64(x * 65536.0 + (x >= 0.0 ? 0.5 : -0.5))
	return fnv1a64_u64(h, u64(q))
}

verify_svg_kat :: proc "contextless" () -> bool {
	// 1. Semicircle arc of radius 50: length ~= 50*PI = 157.0796, enclosed area ~= 3926.99
	if !parse_svg_path("M0 0 A50 50 0 0 1 100 0 Z", &g_path_res) do return false
	len1, area1 := measure_path(&g_path_res)
	if m_abs(len1 - (100.0 + 50.0 * PI)) > 0.25 do return false
	if m_abs(m_abs(area1) - 0.5 * PI * 2500.0) > 4.0 do return false

	// 2. Tightly packed flags (00125, 01100) + tightly packed decimals (.5.5-1.25e1)
	if !parse_svg_path("M10 80 A45 45 0 00125 125 L125 80 Z", &g_path_res) do return false
	if g_path_res.arc_count != 1 || g_path_res.count < 4 do return false

	if !parse_svg_path("M.5.5l1.5e1-2.5e0h10v-5z", &g_path_res) do return false
	if g_path_res.count != 5 do return false
	if m_abs(g_path_res.segs[1].x - 15.5) > 1e-6 do return false
	if m_abs(g_path_res.segs[1].y - (-2.0)) > 1e-6 do return false

	// 3. Smooth cubic S and smooth quadratic T reflection
	if !parse_svg_path("M0 0 C10 20 30 20 40 0 S70-20 80 0 M0 0 Q15 30 30 0 T60 0", &g_path_res) do return false
	if g_path_res.subpath_count != 2 do return false
	// Reflected C1 of S should be (2*40 - 30, 2*0 - 20) = (50, -20)
	if m_abs(g_path_res.segs[2].c1x - 50.0) > 1e-6 || m_abs(g_path_res.segs[2].c1y - (-20.0)) > 1e-6 do return false

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_svg_kat() do return 0xDEAD0001

	corpus := [10]string{
		"M10,20 L50,20 75,60 H120 V110 h-30 v25 l-40-15 z",
		"M100 200 C100 100 250 100 250 200 S400 300 400 200 s-50-120-150-80 Z",
		"M20 50 Q40 5 80 50 T140 50 t60 0 60 0 Q290 95 260 120 z",
		"M150 0 A150 150 0 10150 300 A150 150 0 10150 0 Z M150 40 A110 110 0 11149.9 40 Z",
		"M32 64 a32 16 30 0164 0 a32 16 30 10-64 0 m10-5 c8-12 24-12 32 0 s24 12 32 0 z",
		"m.5.5 24.5-12.25 18.75 30.5-11.25 19.75c4.5-6.25 12.5-6.25 17 0s12.5 6.25 17 0z",
		"M1.25e2 5.0e1 C1.75e2 1.2e1 2.25e2 8.8e1 2.75e2 5.0e1 Q3.1e2 2.0e1 3.5e2 5.0e1 T4.2e2 5.0e1",
		"M12 12 H88 V88 H12 Z M28 28 v44 h44 V28 H28 z M50 35 A15 15 0 1149.9 35 Z",
		"M0 0 A20 10 -45 0 1 40 20 A20 10 45 1 0 80 0 A0 20 0 0 1 100 10 L120 0",
		"M50 10 C75 10 90 25 90 50 C90 75 75 90 50 90 C25 90 10 75 10 50 C10 25 25 10 50 10 Z M50 28 A22 22 0 1072 50 A22 22 0 0050 28 Z",
	}

	h: u64 = 14695981039346656037
	for pass := 0; pass < 8; pass += 1 {
		for idx := 0; idx < 10; idx += 1 {
			ok := parse_svg_path(corpus[idx], &g_path_res)
			if !ok do return 0xDEAD0002

			h = fnv1a64_u64(h, u64(g_path_res.count))
			h = fnv1a64_u64(h, u64(g_path_res.subpath_count))
			h = fnv1a64_u64(h, u64(g_path_res.arc_count))

			for i := 0; i < g_path_res.count; i += 1 {
				seg := g_path_res.segs[i]
				h = fnv1a64_u64(h, u64(seg.kind))
				h = hash_f64(h, seg.x0)
				h = hash_f64(h, seg.y0)
				h = hash_f64(h, seg.x)
				h = hash_f64(h, seg.y)
				if seg.kind == .CubicTo {
					h = hash_f64(h, seg.c1x)
					h = hash_f64(h, seg.c1y)
					h = hash_f64(h, seg.c2x)
					h = hash_f64(h, seg.c2y)
				}
			}

			len, area := measure_path(&g_path_res)
			h = hash_f64(h, len)
			h = hash_f64(h, area)
			h = hash_f64(h, g_path_res.min_x)
			h = hash_f64(h, g_path_res.min_y)
			h = hash_f64(h, g_path_res.max_x)
			h = hash_f64(h, g_path_res.max_y)
		}
	}

	return h
}
