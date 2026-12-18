package main

import "base:intrinsics"

IMG_W :: 192
IMG_H :: 144
IMG_PIX :: IMG_W * IMG_H

g_src:   [IMG_PIX]u8
g_tmp1:  [IMG_PIX]u8
g_tmp2:  [IMG_PIX]u8
g_erode: [IMG_PIX]u8
g_dilat: [IMG_PIX]u8
g_open:  [IMG_PIX]u8
g_close: [IMG_PIX]u8
g_aux:   [IMG_PIX]u8

fnv64_u64 :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

hash_bytes :: proc "contextless" (h0: u64, data: []u8) -> u64 {
	h := h0
	for b in data {
		h = (h ~ u64(b)) * 1099511628211
	}
	return h
}

xorshift32 :: #force_inline proc "contextless" (s: ^u32) -> u32 {
	x := s^
	x ~= x << 13
	x ~= x >> 17
	x ~= x << 5
	s^ = x
	return x
}

build_specimen_image :: proc "contextless" (dst: []u8, seed: u32) {
	rng := seed
	for y in 0 ..< IMG_H {
		for x in 0 ..< IMG_W {
			// Slow illumination ramp across frame
			bg := 28 + (x * 75) / IMG_W + (y * 55) / IMG_H

			// Bright circular blobs and ridges (extracted by White Top-Hat)
			dx1 := x - 56
			dy1 := y - 48
			if dx1 * dx1 + dy1 * dy1 <= 144 {
				bg += 110
			}
			dx2 := x - 135
			dy2 := y - 92
			if dx2 * dx2 + dy2 * dy2 <= 81 {
				bg += 125
			}
			// Thin bright diagonal stroke
			diff := x - y
			if diff >= 12 && diff <= 15 && x >= 35 && x <= 155 {
				bg += 95
			}
			// Dark pinhole defects
			if (x >= 90 && x <= 93 && y >= 50 && y <= 53) || (x >= 40 && x <= 42 && y >= 105 && y <= 107) {
				bg -= 60
			}

			noise := int(xorshift32(&rng) & 15) - 7
			val := bg + noise
			if val < 0 { val = 0 }
			if val > 255 { val = 255 }
			dst[y * IMG_W + x] = u8(val)
		}
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	build_specimen_image(g_src[:], 0x51A7F00D)

	h: u64 = 14695981039346656037
	radii := [2]int{3, 6}

	for r in radii {
		morph_2d_box(g_src[:], g_tmp2[:], g_erode[:], IMG_W, IMG_H, r, .Erode)
		morph_2d_box(g_src[:], g_tmp2[:], g_dilat[:], IMG_W, IMG_H, r, .Dilate)

		// Verify Van Herk / Gil-Werman matches exact 2D reference on corners & interior samples
		for sy := 0; sy < IMG_H; sy += 35 {
			for sx := 0; sx < IMG_W; sx += 47 {
				if g_erode[sy * IMG_W + sx] != naive_2d_box_ref(g_src[:], IMG_W, IMG_H, sx, sy, r, .Erode) {
					intrinsics.trap()
				}
				if g_dilat[sy * IMG_W + sx] != naive_2d_box_ref(g_src[:], IMG_W, IMG_H, sx, sy, r, .Dilate) {
					intrinsics.trap()
				}
			}
		}

		morph_open(g_src[:], g_tmp1[:], g_tmp2[:], g_open[:], IMG_W, IMG_H, r)
		morph_close(g_src[:], g_tmp1[:], g_tmp2[:], g_close[:], IMG_W, IMG_H, r)

		// Compute morphological gradient (dilate - erode) and white top-hat (src - open)
		grad_sum: u64 = 0
		tophat_sum: u64 = 0
		for i in 0 ..< IMG_PIX {
			if g_erode[i] > g_dilat[i] || g_open[i] > g_close[i] {
				intrinsics.trap()
			}
			grad := g_dilat[i] - g_erode[i]
			th: u8 = g_src[i] > g_open[i] ? (g_src[i] - g_open[i]) : 0
			g_aux[i] = grad ~ th
			grad_sum += u64(grad)
			tophat_sum += u64(th)
		}

		h = fnv64_u64(h, u64(r))
		h = fnv64_u64(h, grad_sum)
		h = fnv64_u64(h, tophat_sum)
		h = hash_bytes(h, g_erode[:])
		h = hash_bytes(h, g_dilat[:])
		h = hash_bytes(h, g_open[:])
		h = hash_bytes(h, g_close[:])
		h = hash_bytes(h, g_aux[:])
	}

	return h
}
