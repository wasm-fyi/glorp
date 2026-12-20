package main

SUBPIX_SCALE :: 16

Vertex :: struct {
	pos:   Vec3,
	norm:  Vec3,
	color: Vec3,
}

ScreenVert :: struct {
	fx, fy:  i64, // 28.4 fixed-point screen coordinates
	inv_w:   f32,
	col_ow:  Vec3,
	norm_ow: Vec3,
}

EdgeCoeffs :: struct {
	a, b: i64, // E(x, y) = a*(x - x0) + b*(y - y0) = dx*(y - y0) - dy*(x - x0)
	bias: i64, // 0 for top-left edges, -1 otherwise
	dx:   i64,
	dy:   i64,
}

edge_eval :: proc "contextless" (ax, ay, bx, by, px, py: i64) -> i64 {
	return (by - ay) * (px - ax) - (bx - ax) * (py - ay)
}

make_edge :: proc "contextless" (ax, ay, bx, by: i64) -> EdgeCoeffs {
	dx := bx - ax
	dy := by - ay
	// Top-left rule for 3D-CCW / Y-down positive-area ((by-ay)*(px-ax) - (bx-ax)*(py-ay) > 0):
	// Top edge: horizontal going left (dy == 0 && dx < 0)
	// Left edge: going down (dy > 0)
	is_tl := (dy > 0) || (dy == 0 && dx < 0)
	return EdgeCoeffs{
		a    = dy,
		b    = -dx,
		bias = is_tl ? 0 : -1,
		dx   = dx,
		dy   = dy,
	}
}

round_to_subpix :: proc "contextless" (v: f32) -> i64 {
	scaled := v * f32(SUBPIX_SCALE)
	return i64(scaled >= 0.0 ? scaled + 0.5 : scaled - 0.5)
}

pack_rgba8 :: proc "contextless" (r, g, b: f32) -> u32 {
	cr := r < 0.0 ? f32(0.0) : (r > 1.0 ? f32(1.0) : r)
	cg := g < 0.0 ? f32(0.0) : (g > 1.0 ? f32(1.0) : g)
	cb := b < 0.0 ? f32(0.0) : (b > 1.0 ? f32(1.0) : b)
	ri := u32(cr * 255.0 + 0.5)
	gi := u32(cg * 255.0 + 0.5)
	bi := u32(cb * 255.0 + 0.5)
	return ri | (gi << 8) | (bi << 16) | (u32(0xFF) << 24)
}

raster_screen_tri :: proc "contextless" (
	fb: ^TiledFramebuffer,
	v0, v1, v2: ScreenVert,
	flat_unlit: bool,
) -> u64 {
	area2 := edge_eval(v0.fx, v0.fy, v1.fx, v1.fy, v2.fx, v2.fy)
	if area2 <= 0 do return 0 // backface or zero-area degenerate

	inv_area := f32(1.0) / f32(area2)

	e0 := make_edge(v1.fx, v1.fy, v2.fx, v2.fy)
	e1 := make_edge(v2.fx, v2.fy, v0.fx, v0.fy)
	e2 := make_edge(v0.fx, v0.fy, v1.fx, v1.fy)

	min_fx := min(v0.fx, min(v1.fx, v2.fx))
	max_fx := max(v0.fx, max(v1.fx, v2.fx))
	min_fy := min(v0.fy, min(v1.fy, v2.fy))
	max_fy := max(v0.fy, max(v1.fy, v2.fy))

	px0 := max(i32(0), i32(min_fx >> 4))
	px1 := min(i32(FB_W - 1), i32(max_fx >> 4))
	py0 := max(i32(0), i32(min_fy >> 4))
	py1 := min(i32(FB_H - 1), i32(max_fy >> 4))
	if px0 > px1 || py0 > py1 do return 0

	tx0 := px0 / TILE_SIZE
	tx1 := px1 / TILE_SIZE
	ty0 := py0 / TILE_SIZE
	ty1 := py1 / TILE_SIZE

	light_dir := v3_norm(Vec3{0.55, 0.78, 0.42})
	drawn: u64 = 0

	// Step deltas per pixel (16 subpixels)
	sx0 := e0.a * SUBPIX_SCALE
	sx1 := e1.a * SUBPIX_SCALE
	sx2 := e2.a * SUBPIX_SCALE

	for ty := ty0; ty <= ty1; ty += 1 {
		tile_py0 := ty * TILE_SIZE
		tile_py1 := tile_py0 + TILE_SIZE - 1
		y_start := max(py0, tile_py0)
		y_end := min(py1, tile_py1)

		for tx := tx0; tx <= tx1; tx += 1 {
			tile_px0 := tx * TILE_SIZE
			tile_px1 := tile_px0 + TILE_SIZE - 1
			x_start := max(px0, tile_px0)
			x_end := min(px1, tile_px1)

			// Coarse tile rejection: test all 4 bounding corners of the tile
			cx0 := i64(x_start) * SUBPIX_SCALE + 8
			cx1 := i64(x_end) * SUBPIX_SCALE + 8
			cy0 := i64(y_start) * SUBPIX_SCALE + 8
			cy1 := i64(y_end) * SUBPIX_SCALE + 8

			if (edge_eval(v1.fx, v1.fy, v2.fx, v2.fy, cx0, cy0) + e0.bias) < 0 &&
			   (edge_eval(v1.fx, v1.fy, v2.fx, v2.fy, cx1, cy0) + e0.bias) < 0 &&
			   (edge_eval(v1.fx, v1.fy, v2.fx, v2.fy, cx0, cy1) + e0.bias) < 0 &&
			   (edge_eval(v1.fx, v1.fy, v2.fx, v2.fy, cx1, cy1) + e0.bias) < 0 {
				continue
			}
			if (edge_eval(v2.fx, v2.fy, v0.fx, v0.fy, cx0, cy0) + e1.bias) < 0 &&
			   (edge_eval(v2.fx, v2.fy, v0.fx, v0.fy, cx1, cy0) + e1.bias) < 0 &&
			   (edge_eval(v2.fx, v2.fy, v0.fx, v0.fy, cx0, cy1) + e1.bias) < 0 &&
			   (edge_eval(v2.fx, v2.fy, v0.fx, v0.fy, cx1, cy1) + e1.bias) < 0 {
				continue
			}
			if (edge_eval(v0.fx, v0.fy, v1.fx, v1.fy, cx0, cy0) + e2.bias) < 0 &&
			   (edge_eval(v0.fx, v0.fy, v1.fx, v1.fy, cx1, cy0) + e2.bias) < 0 &&
			   (edge_eval(v0.fx, v0.fy, v1.fx, v1.fy, cx0, cy1) + e2.bias) < 0 &&
			   (edge_eval(v0.fx, v0.fy, v1.fx, v1.fy, cx1, cy1) + e2.bias) < 0 {
				continue
			}

			tile := &fb.tiles[ty * TILES_X + tx]

			for py := y_start; py <= y_end; py += 1 {
				sub_y := i64(py) * SUBPIX_SCALE + 8
				sub_x := i64(x_start) * SUBPIX_SCALE + 8

				w0_raw := edge_eval(v1.fx, v1.fy, v2.fx, v2.fy, sub_x, sub_y)
				w1_raw := edge_eval(v2.fx, v2.fy, v0.fx, v0.fy, sub_x, sub_y)
				w2_raw := edge_eval(v0.fx, v0.fy, v1.fx, v1.fy, sub_x, sub_y)

				local_y := py - tile_py0
				local_x_base := x_start - tile_px0

				for px := x_start; px <= x_end; px += 1 {
					if (w0_raw + e0.bias) >= 0 && (w1_raw + e1.bias) >= 0 && (w2_raw + e2.bias) >= 0 {
						b0 := f32(w0_raw) * inv_area
						b1 := f32(w1_raw) * inv_area
						b2 := f32(w2_raw) * inv_area

						iw := b0 * v0.inv_w + b1 * v1.inv_w + b2 * v2.inv_w
						lp := local_y * TILE_SIZE + (local_x_base + (px - x_start))
						if iw > tile.inv_z[lp] {
							tile.inv_z[lp] = iw
							w := f32(1.0) / iw

							cr := (b0 * v0.col_ow.x + b1 * v1.col_ow.x + b2 * v2.col_ow.x) * w
							cg := (b0 * v0.col_ow.y + b1 * v1.col_ow.y + b2 * v2.col_ow.y) * w
							cb := (b0 * v0.col_ow.z + b1 * v1.col_ow.z + b2 * v2.col_ow.z) * w

							if !flat_unlit {
								nx := (b0 * v0.norm_ow.x + b1 * v1.norm_ow.x + b2 * v2.norm_ow.x) * w
								ny := (b0 * v0.norm_ow.y + b1 * v1.norm_ow.y + b2 * v2.norm_ow.y) * w
								nz := (b0 * v0.norm_ow.z + b1 * v1.norm_ow.z + b2 * v2.norm_ow.z) * w
								n := v3_norm(Vec3{nx, ny, nz})
								ndotl := max(f32(0.0), v3_dot(n, light_dir))
								shade := 0.22 + 0.78 * ndotl
								cr *= shade
								cg *= shade
								cb *= shade
							}

							tile.rgba[lp] = pack_rgba8(cr, cg, cb)
							drawn += 1
						}
					}
					w0_raw += sx0
					w1_raw += sx1
					w2_raw += sx2
				}
			}
		}
	}

	fb.pixels_drawn += drawn
	return drawn
}

draw_mesh_tri :: proc "contextless" (
	fb: ^TiledFramebuffer,
	mvp: Mat4,
	model: Mat4,
	v0, v1, v2: Vertex,
) -> u64 {
	c0 := mat4_mul_v3(mvp, v0.pos)
	c1 := mat4_mul_v3(mvp, v1.pos)
	c2 := mat4_mul_v3(mvp, v2.pos)
	if c0.w <= 0.2 || c1.w <= 0.2 || c2.w <= 0.2 do return 0

	fw := f32(FB_W)
	fh := f32(FB_H)

	iw0 := 1.0 / c0.w
	iw1 := 1.0 / c1.w
	iw2 := 1.0 / c2.w

	n0 := v3_norm(Vec3{
		model.m[0] * v0.norm.x + model.m[4] * v0.norm.y + model.m[8] * v0.norm.z,
		model.m[1] * v0.norm.x + model.m[5] * v0.norm.y + model.m[9] * v0.norm.z,
		model.m[2] * v0.norm.x + model.m[6] * v0.norm.y + model.m[10] * v0.norm.z,
	})
	n1 := v3_norm(Vec3{
		model.m[0] * v1.norm.x + model.m[4] * v1.norm.y + model.m[8] * v1.norm.z,
		model.m[1] * v1.norm.x + model.m[5] * v1.norm.y + model.m[9] * v1.norm.z,
		model.m[2] * v1.norm.x + model.m[6] * v1.norm.y + model.m[10] * v1.norm.z,
	})
	n2 := v3_norm(Vec3{
		model.m[0] * v2.norm.x + model.m[4] * v2.norm.y + model.m[8] * v2.norm.z,
		model.m[1] * v2.norm.x + model.m[5] * v2.norm.y + model.m[9] * v2.norm.z,
		model.m[2] * v2.norm.x + model.m[6] * v2.norm.y + model.m[10] * v2.norm.z,
	})

	sv0 := ScreenVert{
		fx      = round_to_subpix((c0.x * iw0 * 0.5 + 0.5) * fw),
		fy      = round_to_subpix((0.5 - c0.y * iw0 * 0.5) * fh),
		inv_w   = iw0,
		col_ow  = Vec3{v0.color.x * iw0, v0.color.y * iw0, v0.color.z * iw0},
		norm_ow = Vec3{n0.x * iw0, n0.y * iw0, n0.z * iw0},
	}
	sv1 := ScreenVert{
		fx      = round_to_subpix((c1.x * iw1 * 0.5 + 0.5) * fw),
		fy      = round_to_subpix((0.5 - c1.y * iw1 * 0.5) * fh),
		inv_w   = iw1,
		col_ow  = Vec3{v1.color.x * iw1, v1.color.y * iw1, v1.color.z * iw1},
		norm_ow = Vec3{n1.x * iw1, n1.y * iw1, n1.z * iw1},
	}
	sv2 := ScreenVert{
		fx      = round_to_subpix((c2.x * iw2 * 0.5 + 0.5) * fw),
		fy      = round_to_subpix((0.5 - c2.y * iw2 * 0.5) * fh),
		inv_w   = iw2,
		col_ow  = Vec3{v2.color.x * iw2, v2.color.y * iw2, v2.color.z * iw2},
		norm_ow = Vec3{n2.x * iw2, n2.y * iw2, n2.z * iw2},
	}

	return raster_screen_tri(fb, sv0, sv1, sv2, false)
}
