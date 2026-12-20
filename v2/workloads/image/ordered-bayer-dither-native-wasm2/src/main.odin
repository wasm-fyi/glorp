package main

import "base:intrinsics"

IMG_W :: 160
IMG_H :: 120
IMG_PIX :: IMG_W * IMG_H
IMG_RGBA :: IMG_PIX * 4

g_src_rgba: [IMG_RGBA]u8
g_dst_rgba: [IMG_RGBA]u8
g_dst_idx:  [IMG_PIX]u8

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

clamp8 :: #force_inline proc "contextless" (v: int) -> u8 {
	if v < 0 { return 0 }
	if v > 255 { return 255 }
	return u8(v)
}

build_gradient_scene :: proc "contextless" (dst: []u8) {
	for y in 0 ..< IMG_H {
		for x in 0 ..< IMG_W {
			p := (y * IMG_W + x) * 4

			// Smooth sunset sky + shaded sphere + radial alpha vignette
			r := (x * 255) / (IMG_W - 1)
			g := (y * 220) / (IMG_H - 1)
			b := 240 - ((x + y) * 200) / (IMG_W + IMG_H)

			dx := x - 80
			dy := y - 55
			d2 := dx * dx + dy * dy
			if d2 < 900 {
				// Shaded metallic sphere highlight
				shade := 255 - (d2 * 220) / 900
				spec_dx := dx + 10
				spec_dy := dy + 10
				if spec_dx * spec_dx + spec_dy * spec_dy < 80 {
					shade = 255
				}
				r = (r + shade * 2) / 3
				g = (g + shade * 2) / 3
				b = shade
			}

			// Radial alpha vignette
			vx := x - IMG_W / 2
			vy := y - IMG_H / 2
			dist := (vx * vx + vy * vy) / 48
			a := 255 - dist
			if a < 40 { a = 40 }

			dst[p + 0] = clamp8(r)
			dst[p + 1] = clamp8(g)
			dst[p + 2] = clamp8(b)
			dst[p + 3] = clamp8(a)
		}
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	init_bayer_and_palettes()

	// Verify 8x8 Bayer matrix is an exact permutation of 0..63
	seen: [64]u8
	for v in g_bayer_raw {
		if v >= 64 || seen[v] != 0 {
			intrinsics.trap()
		}
		seen[v] = 1
	}

	build_gradient_scene(g_src_rgba[:])

	h: u64 = 14695981039346656037
	h = hash_bytes(h, g_bayer_raw[:])

	// Pass 1: 16-color RGBI/VGA Bayer dithering
	err16 := dither_16color(g_src_rgba[:], g_dst_idx[:], g_dst_rgba[:], IMG_W, IMG_H)
	h = fnv64_u64(h, err16)
	h = hash_bytes(h, g_dst_idx[:])
	h = hash_bytes(h, g_dst_rgba[:])

	// Pass 2: 216-color web-safe cube Bayer dithering
	err216 := dither_216_websafe(g_src_rgba[:], g_dst_idx[:], g_dst_rgba[:], IMG_W, IMG_H)
	if err216 >= err16 {
		intrinsics.trap()
	}
	h = fnv64_u64(h, err216)
	h = hash_bytes(h, g_dst_idx[:])
	h = hash_bytes(h, g_dst_rgba[:])

	return h
}
