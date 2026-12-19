package main

import "core:simd"

g_gauss_a: Pyramid
g_gauss_b: Pyramid
g_gauss_m: Pyramid
g_lap_a:   Pyramid
g_lap_b:   Pyramid
g_lap_out: Pyramid

g_scratch_a: [W0 * H0]F32x4
g_scratch_b: [W0 * H0]F32x4
g_lap_q16:   [W0 * H0 * 3]i16

fnv1a64_u32 :: #force_inline proc "contextless" (h: u64, v: u32) -> u64 {
	return (h ~ u64(v)) * 1099511628211
}

@(export)
benchmark :: proc "c" () -> u64 {
	pyramid_init_layout(&g_gauss_a)
	pyramid_init_layout(&g_gauss_b)
	pyramid_init_layout(&g_gauss_m)
	pyramid_init_layout(&g_lap_a)
	pyramid_init_layout(&g_lap_b)
	pyramid_init_layout(&g_lap_out)

	hash: u64 = 14695981039346656037
	n0 := W0 * H0

	for frame := 0; frame < 2; frame += 1 {
		synthesize_panorama_pair(
			g_gauss_a.data[0:n0],
			g_gauss_b.data[0:n0],
			g_gauss_m.data[0:n0],
			frame,
		)

		build_gaussian_pyramid(&g_gauss_a)
		build_gaussian_pyramid(&g_gauss_b)
		build_gaussian_pyramid(&g_gauss_m)

		build_laplacian_pyramid(&g_gauss_a, &g_lap_a, g_scratch_a[:])
		build_laplacian_pyramid(&g_gauss_b, &g_lap_b, g_scratch_a[:])

		blend_laplacian_pyramids(&g_lap_a, &g_lap_b, &g_gauss_m, &g_lap_out)
		band_sig := laplacian_band0_signature(&g_lap_out, g_lap_q16[:])
		hash = fnv1a64_u32(hash, u32(band_sig))
		hash = fnv1a64_u32(hash, u32(band_sig >> 32))

		out_n := collapse_laplacian_pyramid(&g_lap_out, g_scratch_a[:], g_scratch_b[:])

		SCALE := F32x4{255.0, 255.0, 255.0, 255.0}
		HALF  := F32x4{0.5, 0.5, 0.5, 0.5}
		ZERO  := F32x4{0.0, 0.0, 0.0, 0.0}
		MAXV  := F32x4{255.0, 255.0, 255.0, 255.0}

		for i := 0; i < out_n; i += 1 {
			px := simd.clamp(g_scratch_a[i] * SCALE + HALF, ZERO, MAXV)
			arr := simd.to_array(px)
			packed := (u32(arr[0]) & 0xFF) |
			          ((u32(arr[1]) & 0xFF) << 8) |
			          ((u32(arr[2]) & 0xFF) << 16)
			hash = fnv1a64_u32(hash, packed)
		}
	}
	return hash
}
