package main

import "core:simd"

// L2 Spherical Harmonics (9 basis bands stored as [9]F32x4 with RGB + pad = 0)
SHProbe :: struct {
	c: [9]F32x4,
}

PI_F :: f32(3.14159265358979323846)

// Standard L2 SH basis evaluation on unit direction d
sh_eval_basis :: proc "contextless" (d: Vec3) -> [9]f32 {
	x := d.x; y := d.y; z := d.z
	return [9]f32{
		0.28209479,                                    // Y00
		0.48860251 * y,                                // Y1-1
		0.48860251 * z,                                // Y10
		0.48860251 * x,                                // Y11
		1.09254843 * x * y,                            // Y2-2
		1.09254843 * y * z,                            // Y2-1
		0.31539157 * (3.0 * z * z - 1.0),              // Y20
		1.09254843 * x * z,                            // Y21
		0.54627422 * (x * x - y * y),                  // Y22
	}
}

sh_project_probe :: proc "contextless" (pos: Vec3) -> SHProbe {
	out: SHProbe
	// Synthesize physically plausible architectural GI at probe position:
	// 1. Directional warm sun (attenuated indoors near negative X/Z corner)
	// 2. Cool sky ambient lobe
	// 3. Three colored point/bounce lights in the room
	sun_dir := v3_norm(Vec3{0.45, 0.72, 0.53})
	roof_open := (pos.x + 12.0) * 0.04
	if roof_open < 0.15 { roof_open = 0.15 }
	if roof_open > 1.0 { roof_open = 1.0 }
	sun_rgb := Vec3{2.8 * roof_open, 2.35 * roof_open, 1.75 * roof_open}

	sun_b := sh_eval_basis(sun_dir)
	for k := 0; k < 9; k += 1 {
		b := sun_b[k]
		out.c[k] = F32x4{sun_rgb.x * b, sun_rgb.y * b, sun_rgb.z * b, 0}
	}

	// Sky lobe + ground warm bounce via 6 cardinal quadrature samples
	sky_dirs := [6]Vec3{
		{ 0,  1,  0},
		{ 0, -1,  0},
		{ 1,  0,  0},
		{-1,  0,  0},
		{ 0,  0,  1},
		{ 0,  0, -1},
	}
	sky_cols := [6]Vec3{
		{0.35, 0.55, 0.95},
		{0.25, 0.18, 0.12},
		{0.42, 0.22, 0.16},
		{0.18, 0.36, 0.28},
		{0.24, 0.28, 0.34},
		{0.30, 0.26, 0.22},
	}
	w_card := f32(4.0 * PI_F / 6.0)
	for s := 0; s < 6; s += 1 {
		sb := sh_eval_basis(sky_dirs[s])
		col := sky_cols[s] * w_card
		for k := 0; k < 9; k += 1 {
			v := F32x4{col.x * sb[k], col.y * sb[k], col.z * sb[k], 0}
			out.c[k] += v
		}
	}

	// 3 local point bounce lights (red pillar, cyan alcove, amber brazier)
	light_pos := [3]Vec3{
		{-6.0, 3.0, -4.0},
		{ 7.0, 4.5,  5.0},
		{ 0.0, 2.0, -8.0},
	}
	light_col := [3]Vec3{
		{3.6, 0.9, 0.5},
		{0.6, 2.8, 3.4},
		{3.2, 2.4, 0.8},
	}
	for li := 0; li < 3; li += 1 {
		delta := light_pos[li] - pos
		d2 := v3_dot(delta, delta) + 2.5
		inv_d := 1.0 / sqrt_f32(d2)
		dir := delta * inv_d
		atten := 8.0 / d2
		lb := sh_eval_basis(dir)
		col := light_col[li] * atten
		for k := 0; k < 9; k += 1 {
			out.c[k] += F32x4{col.x * lb[k], col.y * lb[k], col.z * lb[k], 0}
		}
	}

	return out
}

// SIMD128 barycentric blend of 4 L2 SH probes
sh_interpolate_simd :: proc "contextless" (
	p0, p1, p2, p3: ^SHProbe,
	w0, w1, w2, w3: f32,
) -> SHProbe {
	out: SHProbe
	vw0 := F32x4{w0, w0, w0, 0}
	vw1 := F32x4{w1, w1, w1, 0}
	vw2 := F32x4{w2, w2, w2, 0}
	vw3 := F32x4{w3, w3, w3, 0}
	for k := 0; k < 9; k += 1 {
		out.c[k] = p0.c[k] * vw0 + p1.c[k] * vw1 + p2.c[k] * vw2 + p3.c[k] * vw3
	}
	return out
}

// Ramamoorthi-Hanrahan L2 SH irradiance evaluation: A0 = pi, A1 = 2*pi/3, A2 = pi/4
sh_eval_irradiance :: proc "contextless" (sh: ^SHProbe, n: Vec3) -> Vec3 {
	b := sh_eval_basis(n)
	k0 := f32(PI_F) * b[0]
	k1 := f32(2.0 * PI_F / 3.0)
	k2 := f32(PI_F * 0.25)

	acc := sh.c[0] * F32x4{k0, k0, k0, 0}
	for i := 1; i <= 3; i += 1 {
		w := k1 * b[i]
		acc += sh.c[i] * F32x4{w, w, w, 0}
	}
	for i := 4; i < 9; i += 1 {
		w := k2 * b[i]
		acc += sh.c[i] * F32x4{w, w, w, 0}
	}
	r := simd.extract(acc, 0)
	g := simd.extract(acc, 1)
	bl := simd.extract(acc, 2)
	if r < 0 { r = 0 }
	if g < 0 { g = 0 }
	if bl < 0 { bl = 0 }
	return Vec3{r, g, bl}
}
