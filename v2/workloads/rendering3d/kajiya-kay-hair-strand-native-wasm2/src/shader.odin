package main

SHIFT_TEX_N :: 64
FB_W :: 128
FB_H :: 128
FB_PIXELS :: FB_W * FB_H

ShiftNoiseMap :: struct {
	data: [SHIFT_TEX_N * SHIFT_TEX_N]f32,
}

Framebuffer :: struct {
	rgba: [FB_PIXELS]u32,
	zbuf: [FB_PIXELS]f32,
}

build_shift_noise_map :: proc "contextless" (tex: ^ShiftNoiseMap) {
	// Anisotropic longitudinal hair fiber shift noise (high freq across U, smooth along V)
	for y := 0; y < SHIFT_TEX_N; y += 1 {
		v := f32(y) / f32(SHIFT_TEX_N)
		for x := 0; x < SHIFT_TEX_N; x += 1 {
			u := f32(x) / f32(SHIFT_TEX_N)
			s1 := m_sin(u * 37.0 * f32(TWO_PI) + v * 2.0 * f32(TWO_PI))
			s2 := m_cos(u * 19.0 * f32(TWO_PI) - v * 5.0 * f32(TWO_PI) + 1.1)
			n := hash_u32(u32(x * 131 + (y >> 2) * 977))
			val := 0.5 + 0.25 * s1 + 0.15 * s2 + 0.15 * (n - 0.5)
			tex.data[y * SHIFT_TEX_N + x] = m_clamp(val, 0.0, 1.0)
		}
	}
}

sample_shift_noise :: proc "contextless" (tex: ^ShiftNoiseMap, u, v: f32) -> f32 {
	fu := (u - f32(m_floori(u))) * f32(SHIFT_TEX_N)
	fv := (v - f32(m_floori(v))) * f32(SHIFT_TEX_N)
	x0 := m_floori(fu) & (SHIFT_TEX_N - 1)
	y0 := m_floori(fv) & (SHIFT_TEX_N - 1)
	x1 := (x0 + 1) & (SHIFT_TEX_N - 1)
	y1 := (y0 + 1) & (SHIFT_TEX_N - 1)
	tx := fu - f32(m_floori(fu))
	ty := fv - f32(m_floori(fv))

	a := tex.data[y0 * SHIFT_TEX_N + x0]
	b := tex.data[y0 * SHIFT_TEX_N + x1]
	c := tex.data[y1 * SHIFT_TEX_N + x0]
	d := tex.data[y1 * SHIFT_TEX_N + x1]
	return m_lerp(m_lerp(a, b, tx), m_lerp(c, d, tx), ty)
}

shift_tangent :: proc "contextless" (t, n: Vec3, shift: f32) -> Vec3 {
	return v3_norm(v3_add(t, v3_scale(n, shift)))
}

kajiya_kay_strand_specular :: proc "contextless" (t, v, l: Vec3, exp: f32) -> f32 {
	h := v3_norm(v3_add(l, v))
	dot_th := v3_dot(t, h)
	sin_th := m_sqrt(m_max(0.0, 1.0 - dot_th * dot_th))
	dir_atten := m_smoothstep(-1.0, 0.0, dot_th)
	return dir_atten * m_pow_pos(sin_th, exp)
}

shade_hair_pixel :: proc "contextless" (
	tex: ^ShiftNoiseMap,
	pos, normal, tangent, view_dir, light_dir: Vec3,
	u, v, is_hair: f32,
) -> Vec3 {
	if is_hair < 0.5 {
		// Dark warm studio scalp/mannequin under-head
		ndotl := m_max(v3_dot(normal, light_dir), 0.0)
		rim := m_pow_pos(1.0 - m_max(v3_dot(normal, view_dir), 0.0), 3.0)
		base := Vec3{0.18, 0.14, 0.12}
		lit := 0.25 + 0.75 * ndotl
		return Vec3{
			base.x * lit + rim * 0.06,
			base.y * lit + rim * 0.05,
			base.z * lit + rim * 0.05,
		}
	}

	// Ensure tangent & normal are oriented smoothly toward view for ribbon backfaces
	n := normal
	if v3_dot(n, view_dir) < 0.0 {
		n = v3_scale(n, -1.0)
	}

	// Dual shifted tangents from noise map (Kajiya-Kay + Scheuermann dual-lobe)
	shift_sample := sample_shift_noise(tex, u * 4.0, v * 1.5) - 0.5
	t1 := shift_tangent(tangent, n, -0.08 + shift_sample * 0.36) // Primary cuticle lobe
	t2 := shift_tangent(tangent, n, 0.16 + shift_sample * 0.62)  // Secondary tinted lobe

	// Kajiya-Kay diffuse term: sin(T, L) with wrap softening
	dot_tl := v3_dot(tangent, light_dir)
	sin_tl := m_sqrt(m_max(0.0, 1.0 - dot_tl * dot_tl))
	diff := m_clamp(sin_tl * 0.85 + 0.15, 0.0, 1.0)

	// Dual specular lobes
	spec1 := kajiya_kay_strand_specular(t1, view_dir, light_dir, 96.0)
	spec2 := kajiya_kay_strand_specular(t2, view_dir, light_dir, 28.0)

	// Chestnut-auburn base hair + golden-amber secondary scatter + root-to-tip AO
	ao := 0.45 + 0.55 * m_smoothstep(0.0, 0.45, v)
	fiber_var := 0.85 + 0.30 * sample_shift_noise(tex, u * 9.0, v * 0.25)
	base_r: f32 = 0.26 * fiber_var
	base_g: f32 = 0.13 * fiber_var
	base_b: f32 = 0.07 * fiber_var

	sec_r: f32 = 0.78
	sec_g: f32 = 0.44
	sec_b: f32 = 0.20

	// Fresnel-like rim scatter
	fres := m_pow_pos(1.0 - m_max(v3_dot(n, view_dir), 0.0), 2.5)
	amb: f32 = 0.20

	r := base_r * (amb + diff * 0.92) * ao + sec_r * spec2 * 0.58 * ao + spec1 * 0.68 + fres * 0.08
	g := base_g * (amb + diff * 0.88) * ao + sec_g * spec2 * 0.52 * ao + spec1 * 0.66 + fres * 0.05
	b := base_b * (amb + diff * 0.82) * ao + sec_b * spec2 * 0.45 * ao + spec1 * 0.62 + fres * 0.04

	return Vec3{r, g, b}
}

pack_rgba :: proc "contextless" (c: Vec3) -> u32 {
	r := u32(m_clamp(c.x, 0.0, 1.0) * 255.0 + 0.5)
	g := u32(m_clamp(c.y, 0.0, 1.0) * 255.0 + 0.5)
	b := u32(m_clamp(c.z, 0.0, 1.0) * 255.0 + 0.5)
	return (0xFF << 24) | (b << 16) | (g << 8) | r
}

edge_fn :: proc "contextless" (ax, ay, bx, by, cx, cy: f32) -> f32 {
	return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
}

render_hair_scene :: proc "contextless" (
	fb: ^Framebuffer,
	mesh: ^HairMesh,
	tex: ^ShiftNoiseMap,
	vp: Mat4,
	cam_pos, light_dir: Vec3,
) {
	// Studio dark gradient backdrop
	for y := 0; y < FB_H; y += 1 {
		t := f32(y) / f32(FB_H - 1)
		bg := pack_rgba(Vec3{m_lerp(0.08, 0.16, t), m_lerp(0.09, 0.15, t), m_lerp(0.13, 0.21, t)})
		row := y * FB_W
		for x := 0; x < FB_W; x += 1 {
			fb.rgba[row + x] = bg
			fb.zbuf[row + x] = 1e9
		}
	}

	l_n := v3_norm(light_dir)
	half_w := 0.5 * f32(FB_W)
	half_h := 0.5 * f32(FB_H)

	for t: i32 = 0; t < mesh.tri_count; t += 1 {
		v0 := mesh.verts[mesh.indices[t * 3 + 0]]
		v1 := mesh.verts[mesh.indices[t * 3 + 1]]
		v2 := mesh.verts[mesh.indices[t * 3 + 2]]

		c0 := mat4_mul_v4(vp, v0.pos, 1.0)
		c1 := mat4_mul_v4(vp, v1.pos, 1.0)
		c2 := mat4_mul_v4(vp, v2.pos, 1.0)
		if c0.w <= 0.1 || c1.w <= 0.1 || c2.w <= 0.1 do continue

		iw0 := 1.0 / c0.w
		iw1 := 1.0 / c1.w
		iw2 := 1.0 / c2.w

		sx0 := (c0.x * iw0 + 1.0) * half_w
		sy0 := (1.0 - c0.y * iw0) * half_h
		sz0 := c0.z * iw0

		sx1 := (c1.x * iw1 + 1.0) * half_w
		sy1 := (1.0 - c1.y * iw1) * half_h
		sz1 := c1.z * iw1

		sx2 := (c2.x * iw2 + 1.0) * half_w
		sy2 := (1.0 - c2.y * iw2) * half_h
		sz2 := c2.z * iw2

		area := edge_fn(sx0, sy0, sx1, sy1, sx2, sy2)
		if m_abs(area) < 1e-4 do continue

		// Hair strands are two-sided; scalp head proxy is front-face only
		if v0.is_hair < 0.5 && area > 0.0 do continue
		inv_area := 1.0 / area
		sign_flip: f32 = area > 0.0 ? 1.0 : -1.0

		min_x := m_floori(m_min(sx0, m_min(sx1, sx2)))
		max_x := m_floori(m_max(sx0, m_max(sx1, sx2))) + 1
		min_y := m_floori(m_min(sy0, m_min(sy1, sy2)))
		max_y := m_floori(m_max(sy0, m_max(sy1, sy2))) + 1
		if max_x < 0 || min_x >= FB_W || max_y < 0 || min_y >= FB_H do continue
		if min_x < 0 do min_x = 0
		if max_x >= FB_W do max_x = FB_W - 1
		if min_y < 0 do min_y = 0
		if max_y >= FB_H do max_y = FB_H - 1

		for py := min_y; py <= max_y; py += 1 {
			fy := f32(py) + 0.5
			for px := min_x; px <= max_x; px += 1 {
				fx := f32(px) + 0.5
				w0 := edge_fn(sx1, sy1, sx2, sy2, fx, fy) * sign_flip
				w1 := edge_fn(sx2, sy2, sx0, sy0, fx, fy) * sign_flip
				w2 := edge_fn(sx0, sy0, sx1, sy1, fx, fy) * sign_flip
				if w0 < 0.0 || w1 < 0.0 || w2 < 0.0 do continue

				b0 := (w0 * sign_flip) * inv_area
				b1 := (w1 * sign_flip) * inv_area
				b2 := (w2 * sign_flip) * inv_area

				depth := b0 * sz0 + b1 * sz1 + b2 * sz2
				if depth < -1.0 || depth > 1.0 do continue
				pidx := py * FB_W + px
				if depth >= fb.zbuf[pidx] do continue
				fb.zbuf[pidx] = depth

				inv_w := b0 * iw0 + b1 * iw1 + b2 * iw2
				w := 1.0 / inv_w

				px_w := (b0 * v0.pos.x * iw0 + b1 * v1.pos.x * iw1 + b2 * v2.pos.x * iw2) * w
				py_w := (b0 * v0.pos.y * iw0 + b1 * v1.pos.y * iw1 + b2 * v2.pos.y * iw2) * w
				pz_w := (b0 * v0.pos.z * iw0 + b1 * v1.pos.z * iw1 + b2 * v2.pos.z * iw2) * w
				world_p := Vec3{px_w, py_w, pz_w}

				n := v3_norm(Vec3{
					(b0 * v0.normal.x * iw0 + b1 * v1.normal.x * iw1 + b2 * v2.normal.x * iw2) * w,
					(b0 * v0.normal.y * iw0 + b1 * v1.normal.y * iw1 + b2 * v2.normal.y * iw2) * w,
					(b0 * v0.normal.z * iw0 + b1 * v1.normal.z * iw1 + b2 * v2.normal.z * iw2) * w,
				})
				tang := v3_norm(Vec3{
					(b0 * v0.tangent.x * iw0 + b1 * v1.tangent.x * iw1 + b2 * v2.tangent.x * iw2) * w,
					(b0 * v0.tangent.y * iw0 + b1 * v1.tangent.y * iw1 + b2 * v2.tangent.y * iw2) * w,
					(b0 * v0.tangent.z * iw0 + b1 * v1.tangent.z * iw1 + b2 * v2.tangent.z * iw2) * w,
				})
				iu := (b0 * v0.u * iw0 + b1 * v1.u * iw1 + b2 * v2.u * iw2) * w
				iv := (b0 * v0.v * iw0 + b1 * v1.v * iw1 + b2 * v2.v * iw2) * w

				view_dir := v3_norm(v3_sub(cam_pos, world_p))
				col := shade_hair_pixel(tex, world_p, n, tang, view_dir, l_n, iu, iv, v0.is_hair)
				fb.rgba[pidx] = pack_rgba(col)
			}
		}
	}
}
