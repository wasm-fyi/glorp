package main

import "core:math"

DericheCoeffs :: struct {
	n00, n01, n11, n22, n33: f32,
	d1, d2, d3, d4:          f32,
	// Symmetric smoothing normalization
	sum_scale:               f32,
}

/// Computes 2nd-order Deriche recursive Gaussian smoothing coefficients (causal + anticausal).
compute_deriche_smooth :: proc "contextless" (sigma: f32) -> DericheCoeffs {
	// Deriche 2nd-order canonical approximation (alpha = 1.695 / sigma)
	alpha := 1.695 / sigma
	ema := f32(math.exp(f64(-alpha)))
	ema2 := ema * ema

	k := (1.0 - ema) * (1.0 - ema) / (1.0 + 2.0 * alpha * ema - ema2)

	c: DericheCoeffs
	c.n00 = k
	c.n01 = k * (alpha - 1.0) * ema
	c.n11 = k * (alpha + 1.0) * ema
	c.n22 = -k * ema2
	c.d1 = 2.0 * ema
	c.d2 = -ema2
	c.sum_scale = 1.0
	return c
}

deriche_filter_line :: proc "contextless" (
	buf: [^]Vec4,
	stride: int,
	len: int,
	c: DericheCoeffs,
	yp_buf: []Vec4,
	ym_buf: []Vec4,
) {
	vn00 := splat4(c.n00)
	vn01 := splat4(c.n01)
	vn11 := splat4(c.n11)
	vn22 := splat4(c.n22)
	vd1 := splat4(c.d1)
	vd2 := splat4(c.d2)

	// Causal pass y+[n] = n00*x[n] + n01*x[n-1] + d1*y+[n-1] + d2*y+[n-2]
	// Steady state gain at boundary: (n00 + n01) / (1 - d1 - d2)
	gain := (c.n00 + c.n01) / (1.0 - c.d1 - c.d2)
	x_m1 := buf[0]
	yp_m1 := x_m1 * splat4(gain)
	yp_m2 := yp_m1

	for i in 0 ..< len {
		x := buf[i * stride]
		yp := vn00 * x + vn01 * x_m1 + vd1 * yp_m1 + vd2 * yp_m2
		yp_buf[i] = yp
		x_m1 = x
		yp_m2 = yp_m1
		yp_m1 = yp
	}

	// Anticausal pass y-[n] = n11*x[n+1] + n22*x[n+2] + d1*y-[n+1] + d2*y-[n+2]
	gain_m := (c.n11 + c.n22) / (1.0 - c.d1 - c.d2)
	x_last := buf[(len - 1) * stride]
	x_p1 := x_last
	x_p2 := x_last
	ym_p1 := x_last * splat4(gain_m)
	ym_p2 := ym_p1

	for i := len - 1; i >= 0; i -= 1 {
		ym := vn11 * x_p1 + vn22 * x_p2 + vd1 * ym_p1 + vd2 * ym_p2
		ym_buf[i] = ym
		x_p2 = x_p1
		x_p1 = buf[i * stride]
		ym_p2 = ym_p1
		ym_p1 = ym
	}

	for i in 0 ..< len {
		buf[i * stride] = yp_buf[i] + ym_buf[i]
	}
}

gaussian_blur_deriche_2d :: proc "contextless" (
	src: []Vec4,
	dst: []Vec4,
	sigma: f32,
	yp_buf: []Vec4,
	ym_buf: []Vec4,
) {
	for i in 0 ..< IMG_PIXELS {
		dst[i] = src[i]
	}
	c := compute_deriche_smooth(sigma)
	for y in 0 ..< IMG_H {
		deriche_filter_line(&dst[y * IMG_W], 1, IMG_W, c, yp_buf, ym_buf)
	}
	for x in 0 ..< IMG_W {
		deriche_filter_line(&dst[x], IMG_W, IMG_H, c, yp_buf, ym_buf)
	}
}
