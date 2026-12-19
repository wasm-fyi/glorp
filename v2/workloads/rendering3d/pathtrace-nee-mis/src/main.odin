package main

Workspace :: struct {
	scene:   Scene,
	bvh:     Bvh,
	disp:    BsdfDispatch,
	fb_rgb8: [IMG_W * IMG_H * 3]u8,
}

g_ws: Workspace

self_check :: proc "contextless" (ws: ^Workspace) -> u64 {
	// 1. Verify SAH BVH matches brute-force intersection across 64 deterministic probe rays
	rng := pcg_seed(0xC0FFEE42, 7)
	for i := 0; i < 64; i += 1 {
		nx := pcg_f32(&rng) * 2.0 - 1.0
		ny := pcg_f32(&rng) * 2.0 - 1.0
		r := make_ray(Vec3{0.0, 2.0, 5.4}, v3_norm(Vec3{nx * 0.75, ny * 0.75, -1.0}))
		hb := bvh_intersect(&ws.bvh, &ws.scene, r, 1e-3, 1e20)
		hr := scene_intersect_bruteforce(&ws.scene, r, 1e-3, 1e20)
		if hb.hit != hr.hit do return 0xDEAD0001
		if hb.hit && abs_f32(hb.t - hr.t) > 1e-4 do return 0xDEAD0002
	}

	// 2. Verify Veach balance-heuristic MIS partition of unity: w(a, b) + w(b, a) == 1
	w1 := mis_balance(0.35, 1.45)
	w2 := mis_balance(1.45, 0.35)
	if abs_f32((w1 + w2) - 1.0) > 1e-6 do return 0xDEAD0003

	// 3. Verify GGX & Coated Plastic BSDF sample -> eval PDF consistency
	onb := onb_from_normal(Vec3{0, 1, 0})
	wo := v3_norm(Vec3{0.4, 0.8, 0.3})
	mat_ggx := Material{kind = MAT_GGX_CONDUCTOR, f0 = Vec3{0.9, 0.7, 0.3}, roughness = 0.25}
	wi, f, pdf, ok := ws.disp.sample_fns[MAT_GGX_CONDUCTOR](mat_ggx, onb, wo, 0.37, 0.61, 0.2)
	if !ok || pdf <= 0.0 || v3_max_comp(f) <= 0.0 do return 0xDEAD0004
	_, pdf_eval := ws.disp.eval_fns[MAT_GGX_CONDUCTOR](mat_ggx, onb, wo, wi)
	if abs_f32(pdf - pdf_eval) > 1e-5 do return 0xDEAD0005

	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	// Full reset & rebuild for 100% idempotency across repeated calls
	scene_build_cornell_mis(&g_ws.scene)
	bvh_build(&g_ws.bvh, &g_ws.scene)
	g_ws.disp = make_bsdf_dispatch()

	err := self_check(&g_ws)
	if err != 0 do return err

	stats := render_frame(&g_ws.bvh, &g_ws.scene, &g_ws.disp, &g_ws.fb_rgb8)
	if stats.nee_hits == 0 || stats.avg_luminance <= 0.01 {
		return 0xDEAD0010
	}

	// Fold entire RGB8 framebuffer + path-tracer telemetry into canonical u64 checksum
	h: u64 = 0x4E45454D49535054 // "NEEMISPT"
	nbytes := IMG_W * IMG_H * 3
	for i := 0; i + 8 <= nbytes; i += 8 {
		word := u64(g_ws.fb_rgb8[i + 0]) |
			(u64(g_ws.fb_rgb8[i + 1]) << 8) |
			(u64(g_ws.fb_rgb8[i + 2]) << 16) |
			(u64(g_ws.fb_rgb8[i + 3]) << 24) |
			(u64(g_ws.fb_rgb8[i + 4]) << 32) |
			(u64(g_ws.fb_rgb8[i + 5]) << 40) |
			(u64(g_ws.fb_rgb8[i + 6]) << 48) |
			(u64(g_ws.fb_rgb8[i + 7]) << 56)
		h = mix64(h ~ word)
	}
	h = mix64(h ~ stats.total_rays)
	h = mix64(h ~ (stats.nee_hits << 16) ~ stats.implicit_hits)
	h = mix64(h ~ u64(canonical_f32_bits(stats.avg_luminance)))
	return h
}
