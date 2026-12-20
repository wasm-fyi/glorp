package main

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 0x100000001b3
	}
	return acc
}

verify_golden_top_left_and_z :: proc "contextless" (checksum: ^u64) -> bool {
	fb_clear(&g_fb, 0xFF000000)

	// 1. Split a 64x64 pixel-aligned quad [32..96]x[32..96] along diagonal into 2 triangles.
	// With exact top-left fill rules, shared edge must produce ZERO gaps and ZERO overlaps (4096 pixels).
	a := ScreenVert{fx = 32 * 16, fy = 32 * 16, inv_w = 0.2, col_ow = Vec3{0.2, 0.0, 0.0}}
	b := ScreenVert{fx = 96 * 16, fy = 32 * 16, inv_w = 0.2, col_ow = Vec3{0.2, 0.0, 0.0}}
	c := ScreenVert{fx = 96 * 16, fy = 96 * 16, inv_w = 0.2, col_ow = Vec3{0.2, 0.0, 0.0}}
	d := ScreenVert{fx = 32 * 16, fy = 96 * 16, inv_w = 0.2, col_ow = Vec3{0.2, 0.0, 0.0}}

	// In 3D-CCW / Y-down positive-area convention: (a -> d -> c) and (a -> c -> b)
	p1 := raster_screen_tri(&g_fb, a, d, c, true)
	p2 := raster_screen_tri(&g_fb, a, c, b, true)
	if p1 + p2 != 4096 do return false

	// Verify 1/z occlusion: a closer green triangle (inv_w = 0.5) must overwrite the red quad
	f0 := ScreenVert{fx = 48 * 16, fy = 48 * 16, inv_w = 0.5, col_ow = Vec3{0.0, 0.5, 0.0}}
	f1 := ScreenVert{fx = 80 * 16, fy = 80 * 16, inv_w = 0.5, col_ow = Vec3{0.0, 0.5, 0.0}}
	f2 := ScreenVert{fx = 80 * 16, fy = 48 * 16, inv_w = 0.5, col_ow = Vec3{0.0, 0.5, 0.0}}
	p3 := raster_screen_tri(&g_fb, f0, f1, f2, true)
	if p3 == 0 do return false

	// And a farther blue triangle (inv_w = 0.1) behind the quad must draw 0 pixels
	b0 := ScreenVert{fx = 40 * 16, fy = 40 * 16, inv_w = 0.1, col_ow = Vec3{0.0, 0.0, 0.1}}
	b1 := ScreenVert{fx = 88 * 16, fy = 88 * 16, inv_w = 0.1, col_ow = Vec3{0.0, 0.0, 0.1}}
	b2 := ScreenVert{fx = 88 * 16, fy = 40 * 16, inv_w = 0.1, col_ow = Vec3{0.0, 0.0, 0.1}}
	p4 := raster_screen_tri(&g_fb, b0, b1, b2, true)
	if p4 != 0 do return false

	checksum^ = fnv1a64_u64(checksum^, (p1 << 32) | p2)
	checksum^ = fnv1a64_u64(checksum^, p3)
	return true
}

draw_torus :: proc "contextless" (fb: ^TiledFramebuffer, vp, model: Mat4, major_r, minor_r: f32) {
	rings :: 14
	sides :: 10
	for i in 0 ..< rings {
		u0 := f32(i) / f32(rings) * TAU
		u1 := f32(i + 1) / f32(rings) * TAU
		cu0 := fcos32(u0); su0 := fsin32(u0)
		cu1 := fcos32(u1); su1 := fsin32(u1)

		for j in 0 ..< sides {
			v0 := f32(j) / f32(sides) * TAU
			v1 := f32(j + 1) / f32(sides) * TAU
			cv0 := fcos32(v0); sv0 := fsin32(v0)
			cv1 := fcos32(v1); sv1 := fsin32(v1)

			p00 := Vec3{(major_r + minor_r * cv0) * cu0, minor_r * sv0, (major_r + minor_r * cv0) * su0}
			p10 := Vec3{(major_r + minor_r * cv0) * cu1, minor_r * sv0, (major_r + minor_r * cv0) * su1}
			p11 := Vec3{(major_r + minor_r * cv1) * cu1, minor_r * sv1, (major_r + minor_r * cv1) * su1}
			p01 := Vec3{(major_r + minor_r * cv1) * cu0, minor_r * sv1, (major_r + minor_r * cv1) * su0}

			n00 := Vec3{cv0 * cu0, sv0, cv0 * su0}
			n10 := Vec3{cv0 * cu1, sv0, cv0 * su1}
			n11 := Vec3{cv1 * cu1, sv1, cv1 * su1}
			n01 := Vec3{cv1 * cu0, sv1, cv1 * su0}

			c00 := Vec3{0.5 + 0.45 * cu0, 0.4 + 0.4 * sv0, 0.75 - 0.35 * su0}
			c10 := Vec3{0.5 + 0.45 * cu1, 0.4 + 0.4 * sv0, 0.75 - 0.35 * su1}
			c11 := Vec3{0.5 + 0.45 * cu1, 0.4 + 0.4 * sv1, 0.75 - 0.35 * su1}
			c01 := Vec3{0.5 + 0.45 * cu0, 0.4 + 0.4 * sv1, 0.75 - 0.35 * su0}

			mvp := mat4_mul(vp, model)
			va := Vertex{p00, n00, c00}
			vb := Vertex{p10, n10, c10}
			vc := Vertex{p11, n11, c11}
			vd := Vertex{p01, n01, c01}
			draw_mesh_tri(fb, mvp, model, va, vb, vc)
			draw_mesh_tri(fb, mvp, model, va, vc, vd)
		}
	}
}

draw_box :: proc "contextless" (fb: ^TiledFramebuffer, vp, model: Mat4, hx, hy, hz: f32, col: Vec3) {
	mvp := mat4_mul(vp, model)
	verts := [8]Vec3{
		{-hx, -hy, hz}, {hx, -hy, hz}, {hx, hy, hz}, {-hx, hy, hz},
		{-hx, -hy, -hz}, {hx, -hy, -hz}, {hx, hy, -hz}, {-hx, hy, -hz},
	}
	faces := [6][4]int{
		{0, 1, 2, 3}, {5, 4, 7, 6}, {4, 0, 3, 7},
		{1, 5, 6, 2}, {3, 2, 6, 7}, {4, 5, 1, 0},
	}
	norms := [6]Vec3{
		{0, 0, 1}, {0, 0, -1}, {-1, 0, 0},
		{1, 0, 0}, {0, 1, 0}, {0, -1, 0},
	}
	for f in 0 ..< 6 {
		n := norms[f]
		va := Vertex{verts[faces[f][0]], n, col}
		vb := Vertex{verts[faces[f][1]], n, Vec3{col.x * 0.9, col.y * 0.95, col.z}}
		vc := Vertex{verts[faces[f][2]], n, Vec3{col.x * 0.85, col.y * 0.85, col.z * 0.9}}
		vd := Vertex{verts[faces[f][3]], n, col}
		draw_mesh_tri(fb, mvp, model, va, vb, vc)
		draw_mesh_tri(fb, mvp, model, va, vc, vd)
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 14695981039346656037
	if !verify_golden_top_left_and_z(&checksum) {
		return 0xDEAD0001
	}

	proj := mat4_perspective(1.04719755, f32(FB_W) / f32(FB_H), 0.4, 40.0)

	for frame in 0 ..< 4 {
		fb_clear(&g_fb, 0xFF1E1410)
		ang := f32(frame) * 0.62
		eye := Vec3{fcos32(ang) * 5.2, 2.4, fsin32(ang) * 5.2}
		view := mat4_look_at(eye, Vec3{0.0, 0.2, 0.0}, Vec3{0.0, 1.0, 0.0})
		vp := mat4_mul(proj, view)

		// Ground slab
		ground_m := mat4_rot_yx(0.0, 0.0, 0.0, -1.65, 0.0)
		draw_box(&g_fb, vp, ground_m, 3.6, 0.15, 3.6, Vec3{0.35, 0.42, 0.48})

		// Intersecting rotating torus & central monolith
		torus_m := mat4_rot_yx(ang * 1.3, 0.55 + ang * 0.4, 0.0, 0.4, 0.0)
		draw_torus(&g_fb, vp, torus_m, 1.45, 0.48)

		cube_m := mat4_rot_yx(-ang * 0.9, 0.3, 0.2, 0.35, 0.0)
		draw_box(&g_fb, vp, cube_m, 0.82, 0.82, 0.82, Vec3{0.92, 0.52, 0.24})

		if g_fb.pixels_drawn < 8000 do return 0xDEAD0002

		checksum = fnv1a64_u64(checksum, g_fb.pixels_drawn)
		for t in 0 ..< TOTAL_TILES {
			for p := 0; p < TILE_PIXELS; p += 4 {
				w := (u64(g_fb.tiles[t].rgba[p]) << 32) ~ u64(g_fb.tiles[t].rgba[p + 2])
				checksum = fnv1a64_u64(checksum, w)
			}
		}
	}

	return checksum
}
