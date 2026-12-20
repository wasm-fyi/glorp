package main

g_hair_mesh: HairMesh
g_shift_tex: ShiftNoiseMap
g_hair_fb: Framebuffer

fnv1a64_u32 :: proc "contextless" (h, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

@(export)
benchmark :: proc "c" () -> u64 {
	build_shift_noise_map(&g_shift_tex)
	build_head_and_hair_mesh(&g_hair_mesh)

	aspect := f32(FB_W) / f32(FB_H)
	proj := mat4_perspective(48.0 * f32(PI) / 180.0, aspect, 0.2, 20.0)

	eyes := [2]Vec3{
		Vec3{0.0, 0.65, 3.25},
		Vec3{2.45, 0.95, 2.15},
	}
	lights := [2]Vec3{
		Vec3{1.5, 2.8, 2.2},
		Vec3{-2.2, 1.9, -1.6},
	}

	h: u64 = 14695981039346656037
	h = fnv1a64_u32(h, u64(g_hair_mesh.vert_count))
	h = fnv1a64_u32(h, u64(g_hair_mesh.tri_count))

	for f := 0; f < 2; f += 1 {
		view := mat4_look_at(eyes[f], Vec3{0.0, 0.05, 0.0}, Vec3{0.0, 1.0, 0.0})
		vp := mat4_mul(proj, view)
		render_hair_scene(&g_hair_fb, &g_hair_mesh, &g_shift_tex, vp, eyes[f], lights[f])

		for i := 0; i < FB_PIXELS; i += 1 {
			h = fnv1a64_u32(h, u64(g_hair_fb.rgba[i]))
		}
	}

	return h
}
