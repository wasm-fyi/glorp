package main

import "core:simd"

g_engine: GridEngine

fnv1a64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

init_scene :: proc "contextless" (g: ^GridEngine, scene_idx: i32) {
	g.dense = (scene_idx & 1) == 0
	g.col_flow = (scene_idx % 3) == 2
	g.definite_w = (scene_idx % 4) != 3
	g.definite_h = (scene_idx % 5) != 4
	g.container_w = 1280.0 - f32(scene_idx % 4) * 180.0
	g.container_h = 840.0 - f32(scene_idx % 3) * 120.0
	g.col_gap = 12.0 + f32(scene_idx & 3) * 4.0
	g.row_gap = 10.0 + f32((scene_idx >> 1) & 3) * 4.0
	g.auto_col_spec = make_minmax_spec(.MinContent, 0.0, .FlexFr, 1.0)
	g.auto_row_spec = make_minmax_spec(.FixedPx, 48.0, .Auto, 0.0)

	g.explicit_cols = 4 + (scene_idx % 5)
	g.explicit_rows = 3 + (scene_idx % 4)

	for c := i32(0); c < g.explicit_cols; c += 1 {
		mode := (c + scene_idx) % 6
		switch mode {
		case 0:
			g.cols[c].spec = make_fixed_spec(90.0 + f32(c) * 15.0)
		case 1:
			g.cols[c].spec = make_fr_spec(1.0 + f32(c & 1))
		case 2:
			g.cols[c].spec = make_minmax_spec(.FixedPx, 110.0, .FlexFr, 1.5)
		case 3:
			g.cols[c].spec = make_fit_content_spec(240.0)
		case 4:
			g.cols[c].spec = make_pct_spec(18.0)
		case 5:
			g.cols[c].spec = make_auto_spec()
		}
	}
	for r := i32(0); r < g.explicit_rows; r += 1 {
		mode := (r + scene_idx) % 4
		switch mode {
		case 0:
			g.rows[r].spec = make_fixed_spec(64.0 + f32(r) * 12.0)
		case 1:
			g.rows[r].spec = make_minmax_spec(.FixedPx, 52.0, .Auto, 0.0)
		case 2:
			g.rows[r].spec = make_fr_spec(1.0)
		case 3:
			g.rows[r].spec = make_auto_spec()
		}
	}

	g.num_items = 28 + (scene_idx % 5) * 6
	rng := u64(0x4353534752494431) ~ (u64(scene_idx) * 0x9e3779b9)

	for i := i32(0); i < g.num_items; i += 1 {
		rng += 0x9e3779b97f4a7c15
		z := rng
		z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ~ (z >> 27)) * 0x94d049bb133111eb
		z ~= (z >> 31)

		it := &g.items[i]
		it.def_col = -1
		it.def_row = -1
		it.col_span = 1
		it.row_span = 1

		// Explicit header / sidebar / footer items on first few indices
		if i == 0 {
			it.def_col = 0
			it.def_row = 0
			it.col_span = g.explicit_cols
		} else if i == 1 && g.explicit_cols >= 3 {
			it.def_col = 0
			it.def_row = 1
			it.row_span = 2
		} else if (z & 7) == 0 {
			it.col_span = 2
			if g.explicit_cols < 2 { it.col_span = 1 }
		} else if (z & 7) == 1 {
			it.row_span = 2
		} else if (z & 7) == 2 && g.explicit_cols >= 3 {
			it.col_span = 2
			it.row_span = 2
		}

		if i > 1 && (z & 15) == 3 {
			it.def_col = i32((z >> 8) % u64(g.explicit_cols - it.col_span + 1))
		} else if i > 1 && (z & 15) == 4 {
			it.def_row = i32((z >> 12) % u64(g.explicit_rows))
		}

		it.min_w = 48.0 + f32((z >> 16) & 63) * 1.5
		it.max_w = it.min_w + 40.0 + f32((z >> 22) & 127) * 2.0
		it.min_h = 32.0 + f32((z >> 29) & 31) * 1.5
		it.max_h = it.min_h + 24.0 + f32((z >> 34) & 63) * 2.0
		it.text_area = f32(6000 + ((z >> 40) & 8191)) if ((i & 3) == 1) else 0.0

		am := AlignMode((z >> 54) & 3)
		jm := AlignMode((z >> 56) & 3)
		it.align_self = am
		it.justify_self = jm
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 14695981039346656037
	scale := F32x4{16.0, 16.0, 16.0, 16.0}

	for scene := i32(0); scene < 16; scene += 1 {
		init_scene(&g_engine, scene)
		if !solve_grid_layout(&g_engine) {
			return 0xDEAD0000 | u64(scene)
		}

		// Quantize all resolved rects with SIMD128 & accumulate checksum
		total_area: f32 = 0.0
		for i := i32(0); i < g_engine.num_items; i += 1 {
			r := g_engine.items[i].rect
			q := cast(I32x4)(r * scale)
			arr := transmute([4]i32)q
			p0 := (u64(u32(arr[0])) << 32) | u64(u32(arr[1]))
			p1 := (u64(u32(arr[2])) << 32) | u64(u32(arr[3]))
			checksum = fnv1a64(checksum, p0)
			checksum = fnv1a64(checksum, p1)
			rarr := transmute([4]f32)r
			total_area += rarr[2] * rarr[3]
		}
		checksum = fnv1a64(checksum, u64(g_engine.num_cols) << 16 | u64(g_engine.num_rows))
		checksum = fnv1a64(checksum, u64(i64(total_area)))
	}

	return checksum
}
