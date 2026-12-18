package main

RGB :: struct {
	r: u8,
	g: u8,
	b: u8,
}

// 16-color standard RGBI/VGA palette
PALETTE_16 := [16]RGB{
	{  0,   0,   0}, // Black
	{128,   0,   0}, // Maroon
	{  0, 128,   0}, // Green
	{128, 128,   0}, // Olive
	{  0,   0, 128}, // Navy
	{128,   0, 128}, // Purple
	{  0, 128, 128}, // Teal
	{192, 192, 192}, // Silver
	{128, 128, 128}, // Gray
	{255,   0,   0}, // Red
	{  0, 255,   0}, // Lime
	{255, 255,   0}, // Yellow
	{  0,   0, 255}, // Blue
	{255,   0, 255}, // Fuchsia
	{  0, 255, 255}, // Aqua
	{255, 255, 255}, // White
}

g_bayer_raw:  [64]u8
g_bayer_norm: [64]i32 // centered in [-63 .. +63] over denominator 128
g_pal216:     [216]RGB

// Recursively constructs the 8x8 Bayer threshold matrix from 2x2 -> 4x4 -> 8x8
// and populates the centered signed threshold LUT and 6x6x6 web-safe palette.
init_bayer_and_palettes :: proc "contextless" () {
	m2 := [4]u8{0, 2, 3, 1}
	m4: [16]u8

	// 2x2 -> 4x4
	for y in 0 ..< 4 {
		for x in 0 ..< 4 {
			sub := m2[(y & 1) * 2 + (x & 1)]
			quad := ((y >> 1) * 2 + (x >> 1))
			m4[y * 4 + x] = 4 * sub + m2[quad]
		}
	}

	// 4x4 -> 8x8
	for y in 0 ..< 8 {
		for x in 0 ..< 8 {
			sub := m4[(y & 3) * 4 + (x & 3)]
			quad := ((y >> 2) * 2 + (x >> 2))
			v := 4 * sub + m2[quad]
			g_bayer_raw[y * 8 + x] = v
			g_bayer_norm[y * 8 + x] = i32(v) * 2 + 1 - 64 // [-63 .. +63], denom 128
		}
	}

	// 216-color 6x6x6 web-safe cube LUT
	idx := 0
	for r in 0 ..< 6 {
		for g in 0 ..< 6 {
			for b in 0 ..< 6 {
				g_pal216[idx] = RGB{u8(r * 51), u8(g * 51), u8(b * 51)}
				idx += 1
			}
		}
	}
}

clamp_u8 :: #force_inline proc "contextless" (v: i32) -> u8 {
	if v < 0 { return 0 }
	if v > 255 { return 255 }
	return u8(v)
}

dither_16color :: proc "contextless" (
	src_rgba: []u8,
	dst_idx: []u8,
	dst_rgba: []u8,
	w: int,
	h: int,
) -> u64 {
	err_sum: u64 = 0
	for y in 0 ..< h {
		row_b := (y & 7) * 8
		for x in 0 ..< w {
			p := (y * w + x) * 4
			t := g_bayer_norm[row_b + (x & 7)]

			// Spread amplitude ~ 88 levels for 16-color palette intervals
			off := (t * 88) >> 7
			pr := clamp_u8(i32(src_rgba[p + 0]) + off)
			pg := clamp_u8(i32(src_rgba[p + 1]) + off)
			pb := clamp_u8(i32(src_rgba[p + 2]) + off)

			best_i: u8 = 0
			best_d: i32 = 0x7FFFFFFF
			for i in 0 ..< 16 {
				c := PALETTE_16[i]
				dr := i32(pr) - i32(c.r)
				dg := i32(pg) - i32(c.g)
				db := i32(pb) - i32(c.b)
				// Perceptual weighted squared RGB distance
				d := dr * dr * 3 + dg * dg * 4 + db * db * 2
				if d < best_d {
					best_d = d
					best_i = u8(i)
				}
			}

			chosen := PALETTE_16[best_i]
			dst_idx[y * w + x] = best_i
			dst_rgba[p + 0] = chosen.r
			dst_rgba[p + 1] = chosen.g
			dst_rgba[p + 2] = chosen.b
			// 1-bit alpha dithering via Bayer threshold
			a_in := i32(src_rgba[p + 3])
			a_thresh := ((t + 64) * 255) >> 7
			dst_rgba[p + 3] = a_in > a_thresh ? 255 : 0

			er := i32(src_rgba[p + 0]) - i32(chosen.r)
			eg := i32(src_rgba[p + 1]) - i32(chosen.g)
			eb := i32(src_rgba[p + 2]) - i32(chosen.b)
			err_sum += u64(er * er + eg * eg + eb * eb)
		}
	}
	return err_sum
}

dither_216_websafe :: proc "contextless" (
	src_rgba: []u8,
	dst_idx: []u8,
	dst_rgba: []u8,
	w: int,
	h: int,
) -> u64 {
	err_sum: u64 = 0
	for y in 0 ..< h {
		row_b := (y & 7) * 8
		for x in 0 ..< w {
			p := (y * w + x) * 4
			t := g_bayer_norm[row_b + (x & 7)]
			// Web-safe channel step is 51; offset scaled to [-25 .. +25]
			off := (t * 51) >> 7

			rr := i32(src_rgba[p + 0]) + off
			gg := i32(src_rgba[p + 1]) + off
			bb := i32(src_rgba[p + 2]) + off

			ri := (rr + 25) / 51
			gi := (gg + 25) / 51
			bi := (bb + 25) / 51
			if ri < 0 { ri = 0 } else if ri > 5 { ri = 5 }
			if gi < 0 { gi = 0 } else if gi > 5 { gi = 5 }
			if bi < 0 { bi = 0 } else if bi > 5 { bi = 5 }

			pidx := ri * 36 + gi * 6 + bi
			chosen := g_pal216[pidx]
			dst_idx[y * w + x] = u8(pidx)
			dst_rgba[p + 0] = chosen.r
			dst_rgba[p + 1] = chosen.g
			dst_rgba[p + 2] = chosen.b
			dst_rgba[p + 3] = src_rgba[p + 3]

			er := i32(src_rgba[p + 0]) - i32(chosen.r)
			eg := i32(src_rgba[p + 1]) - i32(chosen.g)
			eb := i32(src_rgba[p + 2]) - i32(chosen.b)
			err_sum += u64(er * er + eg * eg + eb * eb)
		}
	}
	return err_sum
}
