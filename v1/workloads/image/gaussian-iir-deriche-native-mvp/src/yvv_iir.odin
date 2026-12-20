package main

import "core:simd"

IMG_W :: 96
IMG_H :: 96
IMG_PIXELS :: IMG_W * IMG_H

Vec4 :: #simd[4]f32

YvvCoeffs :: struct {
	b1, b2, b3: f32,
	B:          f32,
	M:          [3][3]f32, // Triggs-Sdika exact boundary transition matrix
}

compute_yvv_coeffs :: proc "contextless" (sigma: f32) -> YvvCoeffs {
	q: f32
	if sigma >= 2.5 {
		q = 0.98711 * sigma - 0.96330
	} else {
		// Standard Young-van-Vliet piecewise polynomial for 0.5 <= sigma < 2.5
		q = 3.97156 - 4.14554 * fast_sqrt_f32(1.0 - 0.26891 * sigma)
	}
	q2 := q * q
	q3 := q2 * q

	b0 := 1.57825 + 2.44413 * q + 1.4281 * q2 + 0.422205 * q3
	b1 := (2.44413 * q + 2.85619 * q2 + 1.26661 * q3) / b0
	b2 := -(1.4281 * q2 + 1.26661 * q3) / b0
	b3 := (0.422205 * q3) / b0
	B := 1.0 - (b1 + b2 + b3)

	// Triggs-Sdika exact 3x3 boundary matrix M for clamped (constant extension) ends
	// Triggs-Sdika uses u[n] = B*x[n] - a1*u[n-1] - a2*u[n-2] - a3*u[n-3], so a_i = -b_i.
	a1 := -b1
	a2 := -b2
	a3 := -b3
	scale := 1.0 / ((1.0 + a1 - a2 + a3) * (1.0 - a1 - a2 - a3) * (1.0 + a2 + (a1 - a3) * a3))

	c: YvvCoeffs
	c.b1 = b1
	c.b2 = b2
	c.b3 = b3
	c.B = B
	c.M[0][0] = scale * (-a3 * a1 + 1.0 - a3 * a3 - a2)
	c.M[0][1] = scale * ((a3 + a1) * (a2 + a3 * a1))
	c.M[0][2] = scale * (a3 * (a1 + a3 * a2))
	c.M[1][0] = scale * (a1 + a3 * a2)
	c.M[1][1] = scale * (-(a2 - 1.0) * (a2 + a3 * a1))
	c.M[1][2] = scale * (-(a3 * a1 + a3 * a3 + a2 - 1.0) * a3)
	c.M[2][0] = scale * (a3 * a1 + a2 + a1 * a1 - a2 * a2)
	c.M[2][1] = scale * (a1 * a2 + a3 * a2 * a2 - a1 * a3 * a3 - a3 * a3 * a3 - a3 * a2 + a3)
	c.M[2][2] = scale * (a3 * (a1 + a3 * a2))
	return c
}

fast_sqrt_f32 :: proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 { return 0.0 }
	g := x * 0.5 + 0.5
	for _ in 0 ..< 8 {
		g = 0.5 * (g + x / g)
	}
	return g
}

splat4 :: #force_inline proc "contextless" (v: f32) -> Vec4 {
	return Vec4{v, v, v, v}
}

/// Applies 1D Young-van-Vliet causal + anticausal IIR Gaussian filter over a strided scanline
/// of RGBA Vec4 pixels in SIMD128 registers with Triggs-Sdika boundary conditions.
yvv_filter_line :: proc "contextless" (
	buf: [^]Vec4,
	stride: int,
	len: int,
	c: YvvCoeffs,
	work: []Vec4,
) {
	vB := splat4(c.B)
	vb1 := splat4(c.b1)
	vb2 := splat4(c.b2)
	vb3 := splat4(c.b3)

	// Left boundary clamped steady state: w[-1] = w[-2] = w[-3] = in[0]
	in0 := buf[0]
	w_m3 := in0
	w_m2 := in0
	w_m1 := in0

	// Forward causal pass
	for i in 0 ..< len {
		x := buf[i * stride]
		w := vB * x + vb1 * w_m1 + vb2 * w_m2 + vb3 * w_m3
		work[i] = w
		w_m3 = w_m2
		w_m2 = w_m1
		w_m1 = w
	}

	// Triggs-Sdika right boundary steady-state correction
	u_plus := buf[(len - 1) * stride]
	v0 := work[len - 1] - u_plus
	v1 := work[len - 2] - u_plus
	v2 := work[len - 3] - u_plus

	// Backward anticausal state initialization: out[len], out[len+1], out[len+2]
	out_p1 := u_plus + splat4(c.M[0][0]) * v0 + splat4(c.M[0][1]) * v1 + splat4(c.M[0][2]) * v2
	out_p2 := u_plus + splat4(c.M[1][0]) * v0 + splat4(c.M[1][1]) * v1 + splat4(c.M[1][2]) * v2
	out_p3 := u_plus + splat4(c.M[2][0]) * v0 + splat4(c.M[2][1]) * v1 + splat4(c.M[2][2]) * v2

	// Backward anticausal pass
	for i := len - 1; i >= 0; i -= 1 {
		y := vB * work[i] + vb1 * out_p1 + vb2 * out_p2 + vb3 * out_p3
		buf[i * stride] = y
		out_p3 = out_p2
		out_p2 = out_p1
		out_p1 = y
	}
}

/// Separable 2D Young-van-Vliet infinite-radius Gaussian blur in O(1)/pixel using SIMD128.
gaussian_blur_yvv_2d :: proc "contextless" (
	src: []Vec4,
	dst: []Vec4,
	sigma: f32,
	work: []Vec4,
) {
	for i in 0 ..< IMG_PIXELS {
		dst[i] = src[i]
	}
	c := compute_yvv_coeffs(sigma)

	// Horizontal rows
	for y in 0 ..< IMG_H {
		yvv_filter_line(&dst[y * IMG_W], 1, IMG_W, c, work)
	}
	// Vertical columns
	for x in 0 ..< IMG_W {
		yvv_filter_line(&dst[x], IMG_W, IMG_H, c, work)
	}
}
