package main

import "core:math"
import "core:simd"

g_src:     [IMG_PIXELS]Vec4
g_yvv_a:   [IMG_PIXELS]Vec4
g_yvv_b:   [IMG_PIXELS]Vec4
g_deriche: [IMG_PIXELS]Vec4
g_work:    [IMG_W]Vec4
g_yp:      [IMG_W]Vec4
g_ym:      [IMG_W]Vec4

fnv1a64 :: proc "contextless" (h_in: u64, v_in: u64) -> u64 {
	h := h_in
	v := v_in
	for _ in 0 ..< 8 {
		h ~= (v & 0xFF)
		h *= 1099511628211
		v >>= 8
	}
	return h
}

fast_sin_f64 :: proc "contextless" (x_in: f64) -> f64 {
	PI :: 3.14159265358979323846
	TWO_PI :: 6.28318530717958647692
	x := x_in
	k := f64(int(x / TWO_PI))
	x -= k * TWO_PI
	if x > PI { x -= TWO_PI }
	if x < -PI { x += TWO_PI }
	if x > PI * 0.5 { x = PI - x }
	if x < -PI * 0.5 { x = -PI - x }
	x2 := x * x
	return x * (1.0 - x2 / 6.0 * (1.0 - x2 / 20.0 * (1.0 - x2 / 42.0 * (1.0 - x2 / 72.0))))
}

fast_cos_f64 :: proc "contextless" (x_in: f64) -> f64 {
	return fast_sin_f64(x_in + 1.5707963267948966)
}

synthesize_rgba_image :: proc "contextless" (pass: int) {
	for y in 0 ..< IMG_H {
		fy := f32(y)
		for x in 0 ..< IMG_W {
			fx := f32(x)
			r := 30.0 + 1.8 * fx + 0.5 * fy
			g := 40.0 + 1.5 * fy + 40.0 * f32(fast_sin_f64(f64(fx * 0.15 + f32(pass))))
			b := 210.0 - 1.4 * fx + 30.0 * f32(fast_cos_f64(f64(fy * 0.18)))
			a := f32(255.0)

			// High-frequency impulse + sharp geometric edges
			if x >= 24 && x < 56 && y >= 20 && y < 52 {
				r = 230.0
				g = 65.0
				b = 45.0
			}
			dx := fx - 68.0
			dy := fy - 68.0
			if dx*dx + dy*dy < 196.0 {
				r = 55.0
				g = 225.0
				b = 185.0
			}
			if ((x + y) & 15) == 0 {
				r = 250.0
				g = 250.0
				b = 250.0
			}
			g_src[y*IMG_W + x] = Vec4{r, g, b, a}
		}
	}
}

sum_image_luma :: proc "contextless" (img: []Vec4) -> f64 {
	acc := Vec4{0, 0, 0, 0}
	for i in 0 ..< IMG_PIXELS {
		acc += img[i]
	}
	arr := simd.to_array(acc)
	return f64(arr[0] + arr[1] + arr[2])
}

hash_image_vec4 :: proc "contextless" (h_in: u64, img: []Vec4) -> u64 {
	h := h_in
	for i in 0 ..< IMG_PIXELS {
		arr := simd.to_array(img[i])
		for c in 0 ..< 4 {
			v := arr[c]
			if v < 0.0 { v = 0.0 }
			if v > 255.0 { v = 255.0 }
			q := u64(u32(v * 32.0 + 0.5))
			h = fnv1a64(h, q)
		}
	}
	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037

	for pass in 0 ..< 2 {
		synthesize_rgba_image(pass)
		src_sum := sum_image_luma(g_src[:])

		// 1. Young-van-Vliet infinite-radius Gaussian blur at sigma = 2.0 and sigma = 6.0
		gaussian_blur_yvv_2d(g_src[:], g_yvv_a[:], 2.0, g_work[:])
		gaussian_blur_yvv_2d(g_src[:], g_yvv_b[:], 6.0, g_work[:])

		yvv_a_sum := sum_image_luma(g_yvv_a[:])
		yvv_b_sum := sum_image_luma(g_yvv_b[:])

		// Verify Triggs-Sdika boundary conditions preserve total intensity sum closely
		if math.abs(yvv_a_sum - src_sum) > src_sum * 0.02 {
			return 0xDEAD0001 | u64(pass)
		}
		if math.abs(yvv_b_sum - src_sum) > src_sum * 0.05 {
			return 0xDEAD0002 | u64(pass)
		}

		// 2. Deriche recursive Gaussian blur at sigma = 2.0 and cross-check against YVV
		gaussian_blur_deriche_2d(g_src[:], g_deriche[:], 2.0, g_yp[:], g_ym[:])

		mad_sum: f64 = 0.0
		for i in 0 ..< IMG_PIXELS {
			diff := g_yvv_a[i] - g_deriche[i]
			arr := simd.to_array(diff)
			mad_sum += math.abs(f64(arr[0])) + math.abs(f64(arr[1])) + math.abs(f64(arr[2]))
		}
		mad := mad_sum / f64(IMG_PIXELS * 3)
		if mad > 4.0 {
			return 0xDEAD0003 | u64(pass)
		}

		// 3. Difference-of-Gaussians (DoG) bandpass response using SIMD128 subtraction
		dog_energy: f64 = 0.0
		for i in 0 ..< IMG_PIXELS {
			dog := g_yvv_a[i] - g_yvv_b[i]
			sq := dog * dog
			arr := simd.to_array(sq)
			dog_energy += f64(arr[0] + arr[1] + arr[2])
		}
		if dog_energy < 1000.0 {
			return 0xDEAD0004 | u64(pass)
		}

		h = hash_image_vec4(h, g_yvv_a[:])
		h = hash_image_vec4(h, g_yvv_b[:])
		h = hash_image_vec4(h, g_deriche[:])
		h = fnv1a64(h, u64(mad * 1000.0))
	}

	return h
}
