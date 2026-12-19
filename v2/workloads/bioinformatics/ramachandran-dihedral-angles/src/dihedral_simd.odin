package main

import "core:simd"

F32x4 :: #simd[4]f32

PI_F32 :: f32(3.14159265358979323846)
RAD_TO_DEG :: f32(57.2957795130823208768)
DEG_TO_RAD :: f32(0.01745329251994329577)

ATAN_LUT_N :: 1024
g_atan_lut: [ATAN_LUT_N + 1]f32

sqrt_f32 :: #force_inline proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 {
		return 0.0
	}
	bits := transmute(u32)x
	guess_bits := 0x1fbd1df5 + (bits >> 1)
	y := transmute(f32)guess_bits
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	y = 0.5 * (y + x / y)
	return y
}

atan_unit_poly :: proc "contextless" (t: f32) -> f32 {
	// High-accuracy Chebyshev/minimax polynomial on [0, 1] (< 1.5e-6 rad max error)
	// Using range reduction at tan(pi/8) = sqrt(2)-1 for uniform precision
	if t > 0.41421356237 {
		u := (t - 1.0) / (t + 1.0)
		u2 := u * u
		p := u * (0.99999933 + u2 * (-0.33329856 + u2 * (0.19946536 + u2 * (-0.13908534 + u2 * 0.08703951))))
		return 0.7853981633974483 + p
	}
	t2 := t * t
	return t * (0.99999933 + t2 * (-0.33329856 + t2 * (0.19946536 + t2 * (-0.13908534 + t2 * 0.08703951))))
}

init_atan_lut :: proc "contextless" () {
	inv_n := f32(1.0) / f32(ATAN_LUT_N)
	for i := 0; i <= ATAN_LUT_N; i += 1 {
		t := f32(i) * inv_n
		g_atan_lut[i] = atan_unit_poly(t)
	}
}

/// Fast atan2(y, x) using the precomputed 1024-entry octant LUT with linear interpolation
atan2_lut_f32 :: #force_inline proc "contextless" (y, x: f32) -> f32 {
	ax := x if x >= 0.0 else -x
	ay := y if y >= 0.0 else -y
	if ax < 1e-12 && ay < 1e-12 {
		return 0.0
	}

	swap := ay > ax
	num := ax if swap else ay
	den := ay if swap else ax
	r := num / den // in [0, 1]

	pos := r * f32(ATAN_LUT_N)
	idx := i32(pos)
	if idx >= ATAN_LUT_N {
		idx = ATAN_LUT_N - 1
	} else if idx < 0 {
		idx = 0
	}
	frac := pos - f32(idx)
	a := g_atan_lut[idx] + frac * (g_atan_lut[idx + 1] - g_atan_lut[idx])

	if swap {
		a = 0.5 * PI_F32 - a
	}
	if x < 0.0 {
		a = PI_F32 - a
	}
	if y < 0.0 {
		a = -a
	}
	return a
}

/// Pure sin/cos (degrees -> radians) for NeRF protein backbone construction
sin_cos_f32 :: proc "contextless" (rad: f32) -> (f32, f32) {
	// Reduce to [-pi, pi]
	two_pi := f32(2.0) * PI_F32
	x := rad
	k := i32(x / two_pi)
	x -= f32(k) * two_pi
	if x > PI_F32 { x -= two_pi }
	if x < -PI_F32 { x += two_pi }

	// Map to [-pi/2, pi/2]
	cos_sign := f32(1.0)
	if x > 0.5 * PI_F32 {
		x = PI_F32 - x
		cos_sign = -1.0
	} else if x < -0.5 * PI_F32 {
		x = -PI_F32 - x
		cos_sign = -1.0
	}
	x2 := x * x
	s := x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0 - x2 / 362880.0))))
	c := cos_sign * (1.0 - x2 * (0.5 - x2 * (1.0 / 24.0 - x2 * (1.0 / 720.0 - x2 / 40320.0))))
	return s, c
}

/// Computes 4 dihedral torsion angles (in degrees) simultaneously using SIMD128
/// SoA cross-product normal vectors n1 = b1 x b2, n2 = b2 x b3, m1 = n1 x n2.
dihedral_4x_simd :: proc "contextless" (
	p0x, p0y, p0z: F32x4,
	p1x, p1y, p1z: F32x4,
	p2x, p2y, p2z: F32x4,
	p3x, p3y, p3z: F32x4,
) -> [4]f32 {
	b1x := p1x - p0x
	b1y := p1y - p0y
	b1z := p1z - p0z

	b2x := p2x - p1x
	b2y := p2y - p1y
	b2z := p2z - p1z

	b3x := p3x - p2x
	b3y := p3y - p2y
	b3z := p3z - p2z

	// Normalize middle bond b2 across 4 lanes
	b2_len2 := b2x * b2x + b2y * b2y + b2z * b2z
	a_len2 := simd.to_array(b2_len2)
	u_inv := F32x4{
		1.0 / sqrt_f32(a_len2[0] + 1e-12),
		1.0 / sqrt_f32(a_len2[1] + 1e-12),
		1.0 / sqrt_f32(a_len2[2] + 1e-12),
		1.0 / sqrt_f32(a_len2[3] + 1e-12),
	}
	ux := b2x * u_inv
	uy := b2y * u_inv
	uz := b2z * u_inv

	// SIMD128 cross products: n1 = b1 x b2, n2 = b2 x b3
	n1x := b1y * b2z - b1z * b2y
	n1y := b1z * b2x - b1x * b2z
	n1z := b1x * b2y - b1y * b2x

	n2x := b2y * b3z - b2z * b3y
	n2y := b2z * b3x - b2x * b3z
	n2z := b2x * b3y - b2y * b3x

	// Cross product of normal vectors: c = n1 x n2
	cx := n1y * n2z - n1z * n2y
	cy := n1z * n2x - n1x * n2z
	cz := n1x * n2y - n1y * n2x

	// x = n1 . n2, y = (n1 x n2) . u_hat
	vx := n1x * n2x + n1y * n2y + n1z * n2z
	vy := cx * ux + cy * uy + cz * uz

	ax := simd.to_array(vx)
	ay := simd.to_array(vy)

	out: [4]f32
	for k := 0; k < 4; k += 1 {
		out[k] = atan2_lut_f32(ay[k], ax[k]) * RAD_TO_DEG
	}
	return out
}
