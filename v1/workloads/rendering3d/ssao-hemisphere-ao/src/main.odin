package main

g_gbuf: GBuffer
g_ssao: SSAOBuffers

fnv1a64_u64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xFF
		h *= 0x100000001b3
	}
	return h
}

verify_golden_ssao :: proc "contextless" () -> bool {
	init_ssao_kernel_and_noise(&g_ssao)
	render_scene_gbuffer(&g_gbuf, 0.0)
	compute_ssao(&g_gbuf, &g_ssao, 0.55, 0.025)
	bilateral_blur_ssao(&g_gbuf, &g_ssao)

	// Check open back wall upper-center (px=48, py=16) is mostly unoccluded
	open_ao := g_ssao.blur_ao[16 * GBUF_W + 48]
	if open_ao < 0.85 do return false

	// Verify there exists strongly occluded crease pixels (AO < 0.72) and unoccluded pixels
	min_ao: f32 = 1.0
	max_ao: f32 = 0.0
	for i in 0 ..< GBUF_PIXELS {
		v := g_ssao.blur_ao[i]
		if v < min_ao do min_ao = v
		if v > max_ao do max_ao = v
	}
	if min_ao > 0.72 || max_ao < 0.95 do return false

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_golden_ssao() {
		return 0xDEAD0001
	}

	h: u64 = 14695981039346656037
	yaws := [2]f32{-0.18, 0.22}
	radii := [2]f32{0.48, 0.65}

	for pass in 0 ..< 2 {
		render_scene_gbuffer(&g_gbuf, yaws[pass])
		compute_ssao(&g_gbuf, &g_ssao, radii[pass], 0.025)
		bilateral_blur_ssao(&g_gbuf, &g_ssao)

		raw_sum: u64 = 0
		blur_sum: u64 = 0
		for i in 0 ..< GBUF_PIXELS {
			q_raw := u64(clamp_f32(g_ssao.raw_ao[i], 0.0, 1.0) * 65535.0)
			q_blur := u64(clamp_f32(g_ssao.blur_ao[i], 0.0, 1.0) * 65535.0)
			raw_sum += q_raw
			blur_sum += q_blur
			if (i & 7) == 0 {
				h = fnv1a64_u64(h, (q_raw << 16) | q_blur)
			}
		}
		h = fnv1a64_u64(h, raw_sum)
		h = fnv1a64_u64(h, blur_sum)
	}

	return h
}
