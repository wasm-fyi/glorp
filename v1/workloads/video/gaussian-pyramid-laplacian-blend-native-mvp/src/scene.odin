package main

W0 :: 192
H0 :: 128
PYR_LEVELS :: 6

// Deterministic polynomial cos/sin for freestanding Wasm (no host imports)
cos_poly :: proc "contextless" (x_in: f32) -> f32 {
	PI :: f32(3.14159265358979323846)
	TWO_PI :: f32(6.28318530717958647692)
	x := x_in
	for x > PI {
		x -= TWO_PI
	}
	for x < -PI {
		x += TWO_PI
	}
	sign: f32 = 1.0
	if x > PI * 0.5 {
		x = PI - x
		sign = -1.0
	} else if x < -PI * 0.5 {
		x = -PI - x
		sign = -1.0
	}
	x2 := x * x
	return sign * (1.0 + x2 * (-0.5 + x2 * (0.041666667 + x2 * (-0.0013888889 + x2 * 0.000024801587))))
}

sin_poly :: proc "contextless" (x_in: f32) -> f32 {
	return cos_poly(x_in - 1.5707963267948966)
}

// Synthesize two exposure-mismatched panoramic source frames and a curved seam mask.
synthesize_panorama_pair :: proc "contextless" (
	img_a: []F32x4,
	img_b: []F32x4,
	mask: []F32x4,
	frame_idx: int,
) {
	phase := f32(frame_idx) * 0.45
	for y := 0; y < H0; y += 1 {
		ny := f32(y) / f32(H0 - 1)
		// Curved panoramic seam boundary with subtle feather transition
		seam_x := 0.5 + 0.07 * sin_poly(ny * 5.2 + phase)
		for x := 0; x < W0; x += 1 {
			nx := f32(x) / f32(W0 - 1)
			idx := y * W0 + x

			// Shared scene geometry: horizon + ridge + fine architectural stripes
			ridge := 0.54 + 0.11 * sin_poly(nx * 7.5 + 0.4) + 0.04 * cos_poly(nx * 19.0)
			sky := 1.0 - ny
			tex := 0.5 + 0.5 * sin_poly(nx * 72.0 + ny * 34.0)

			base_r, base_g, base_b: f32
			if ny < ridge {
				base_r = 0.22 + 0.48 * (1.0 - sky) + 0.06 * tex
				base_g = 0.44 + 0.34 * (1.0 - sky) + 0.05 * tex
				base_b = 0.78 + 0.16 * sky
			} else {
				stripe := 0.08 * sin_poly(nx * 110.0) * cos_poly(ny * 85.0)
				base_r = 0.28 + 0.22 * tex + stripe
				base_g = 0.36 + 0.18 * (1.0 - ny) + stripe
				base_b = 0.20 + 0.10 * tex
			}

			// Camera A: warmer, +0.35 EV brighter exposure
			a_r := base_r * 1.26 + 0.04
			a_g := base_g * 1.18 + 0.02
			a_b := base_b * 1.04
			if a_r > 1.0 { a_r = 1.0 }
			if a_g > 1.0 { a_g = 1.0 }
			if a_b > 1.0 { a_b = 1.0 }

			// Camera B: cooler, -0.30 EV darker exposure
			b_r := base_r * 0.78
			b_g := base_g * 0.86 + 0.01
			b_b := base_b * 0.96 + 0.03
			if b_r > 1.0 { b_r = 1.0 }
			if b_g > 1.0 { b_g = 1.0 }
			if b_b > 1.0 { b_b = 1.0 }

			// Smooth feathered mask (alpha = 1 on left -> A, 0 on right -> B)
			d := (seam_x - nx) * 14.0
			m: f32
			if d <= -1.0 {
				m = 0.0
			} else if d >= 1.0 {
				m = 1.0
			} else {
				// Smoothstep transition across seam
				t := 0.5 * (d + 1.0)
				m = t * t * (3.0 - 2.0 * t)
			}

			img_a[idx] = F32x4{a_r, a_g, a_b, 1.0}
			img_b[idx] = F32x4{b_r, b_g, b_b, 1.0}
			mask[idx] = F32x4{m, m, m, m}
		}
	}
}
