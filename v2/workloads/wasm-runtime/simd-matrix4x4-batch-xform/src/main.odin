package main

import "core:simd"

g_src: SoaVertices
g_dst: SoaVertices

sin_cos_approx :: proc "contextless" (a: f32) -> (f32, f32) {
	// Wrap angle to [-pi, pi]
	PI :: 3.14159265358979323846
	TWO_PI :: 6.28318530717958647692
	x := a
	for x > PI  { x -= TWO_PI }
	for x < -PI { x += TWO_PI }
	// 5th-order Taylor on folded [-pi/2, pi/2]
	s_x := x
	if s_x > PI * 0.5  { s_x = PI - s_x }
	if s_x < -PI * 0.5 { s_x = -PI - s_x }
	s2 := s_x * s_x
	s := s_x * (1.0 - s2 * (0.16666667 - s2 * (0.00833333 - s2 * 0.00019841)))

	c_x := x + PI * 0.5
	if c_x > PI { c_x -= TWO_PI }
	if c_x > PI * 0.5  { c_x = PI - c_x }
	if c_x < -PI * 0.5 { c_x = -PI - c_x }
	c2 := c_x * c_x
	c := c_x * (1.0 - c2 * (0.16666667 - c2 * (0.00833333 - c2 * 0.00019841)))
	return s, c
}

init_mesh :: proc "contextless" () {
	for p := 0; p < NUM_PACKS; p += 1 {
		ax, ay, az, aw: [4]f32
		for lane := 0; lane < 4; lane += 1 {
			idx := p * 4 + lane
			u := f32(idx % 64) * (6.2831853 / 64.0)
			v := f32(idx / 64) * (6.2831853 / 32.0)
			su, cu := sin_cos_approx(u)
			sv, cv := sin_cos_approx(v)
			r := 2.4 + 0.85 * cv
			ax[lane] = r * cu
			ay[lane] = r * su
			az[lane] = 0.85 * sv
			aw[lane] = 1.0
		}
		g_src.x[p] = simd.from_array(ax)
		g_src.y[p] = simd.from_array(ay)
		g_src.z[p] = simd.from_array(az)
		g_src.w[p] = simd.from_array(aw)
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	init_mesh()

	proj := make_perspective(0.75, 16.0 / 9.0, 0.25, 120.0)
	total_hash: u64 = 14695981039346656037

	for frame := 0; frame < 8; frame += 1 {
		ang := f32(frame) * 0.41 + 0.23
		s, c := sin_cos_approx(ang)
		mv := make_model_view(c, s, 0.35 * s, -0.25 * c, -7.5 - 0.3 * f32(frame), 1.15)
		mvp := mat4_mul(proj, mv)

		transform_batch_soa(mvp, &g_src, &g_dst, NUM_PACKS)

		// Cross-check AOS splat-mul-add against SOA output on pack 0 lane 0
		sx0 := simd.to_array(g_src.x[0])[0]
		sy0 := simd.to_array(g_src.y[0])[0]
		sz0 := simd.to_array(g_src.z[0])[0]
		sw0 := simd.to_array(g_src.w[0])[0]
		aos_v := simd.to_array(mat4_mul_vec4_splat(mvp, F32x4{sx0, sy0, sz0, sw0}))
		dx0 := simd.to_array(g_dst.x[0])[0]
		dy0 := simd.to_array(g_dst.y[0])[0]
		if (aos_v[0] - dx0) * (aos_v[0] - dx0) > 1e-6 || (aos_v[1] - dy0) * (aos_v[1] - dy0) > 1e-6 {
			return 0xDEAD0001
		}

		fh, inside := quantize_and_clip_soa(&g_dst, NUM_PACKS)
		total_hash = (total_hash ~ fh ~ u64(inside)) * 1099511628211
	}

	return total_hash
}
