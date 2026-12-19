package main

FB_W :: 84
FB_H :: 64

g_scene: Scene
g_fb: [FB_W * FB_H * 4]u8

fnv1a64_u64 :: proc "contextless" (h, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 0x100000001b3
	}
	return acc
}

quant_u8 :: proc "contextless" (v: f64) -> u8 {
	c := clamp_d(v, 0.0, 1.0)
	return u8(sqrt_d(c) * 255.0 + 0.5)
}

verify_whitted_kats :: proc "contextless" (s: ^Scene, checksum: ^u64) -> bool {
	// KAT 1: Normal-incidence Schlick Fresnel for IOR=1.5 is 0.04
	r0 := fresnel_schlick(1.0, 1.5)
	if fabs_d(r0 - 0.04) > 1e-6 {
		return false
	}
	// KAT 2: Grazing incidence approaches 1.0
	rg := fresnel_schlick(0.0, 1.5)
	if fabs_d(rg - 1.0) > 1e-6 {
		return false
	}
	// KAT 3: Total Internal Reflection when exiting denser medium (eta = 1.5) at grazing angle
	_, ok_tir := v_refract(v_norm(Vec3{0.96, -0.28, 0.0}), Vec3{0.0, 1.0, 0.0}, 1.5)
	if ok_tir {
		return false
	}
	// KAT 4: Hard shadow test directly behind hero glass sphere towards Light 0
	st: TraceStats
	if !is_shadowed(s, Vec3{-0.9, -0.79, 0.7}, s.lights[0].pos, &st) {
		return false
	}

	checksum^ = fnv1a64_u64(checksum^, u64(r0 * 1000000.0))
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	init_whitted_scene(&g_scene)
	checksum: u64 = 14695981039346656037

	if !verify_whitted_kats(&g_scene, &checksum) {
		return 0xDEAD0004
	}

	cams := [2]Vec3{
		Vec3{0.0, 1.05, -4.15},
		Vec3{-2.25, 1.35, -3.55},
	}
	targets := [2]Vec3{
		Vec3{0.0, 0.0, 0.45},
		Vec3{0.15, 0.05, 0.55},
	}

	w_f := f64(FB_W)
	h_f := f64(FB_H)
	aspect := w_f / h_f

	for f in 0 ..< 2 {
		cam_p := cams[f]
		fwd := v_norm(v_sub(targets[f], cam_p))
		right := v_norm(v_cross(fwd, Vec3{0.0, 1.0, 0.0}))
		up := v_cross(right, fwd)

		stats: TraceStats

		for py in 0 ..< FB_H {
			ny := 1.0 - 2.0 * ((f64(py) + 0.5) / h_f)
			for px in 0 ..< FB_W {
				nx := (2.0 * ((f64(px) + 0.5) / w_f) - 1.0) * aspect
				rd := v_norm(v_add(v_scale(fwd, 1.65), v_add(v_scale(right, nx), v_scale(up, ny))))
				stats.primary_rays += 1
				col := trace_ray(&g_scene, cam_p, rd, 0, &stats)

				idx := (py * FB_W + px) * 4
				g_fb[idx + 0] = quant_u8(col.x)
				g_fb[idx + 1] = quant_u8(col.y)
				g_fb[idx + 2] = quant_u8(col.z)
				g_fb[idx + 3] = 255
			}
		}

		checksum = fnv1a64_u64(checksum, u64(stats.primary_rays))
		checksum = fnv1a64_u64(checksum, u64(stats.reflect_rays))
		checksum = fnv1a64_u64(checksum, u64(stats.refract_rays))
		checksum = fnv1a64_u64(checksum, u64(stats.tir_events))
		checksum = fnv1a64_u64(checksum, u64(stats.shadow_hits))

		for p := 0; p < len(g_fb); p += 4 {
			packed := (u64(g_fb[p]) << 24) |
				(u64(g_fb[p + 1]) << 16) |
				(u64(g_fb[p + 2]) << 8) |
				u64(g_fb[p + 3])
			checksum = fnv1a64_u64(checksum, packed)
		}
	}

	return checksum
}
