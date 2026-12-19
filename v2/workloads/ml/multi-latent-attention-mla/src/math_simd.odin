package main

import "core:math"
import "core:simd"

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

// Deterministic exp(x) for x in [-80, 20] via range reduction.
exp_det :: proc "contextless" (x_in: f32) -> f32 {
	x := x_in
	if x <= -80.0 {
		return 0.0
	}
	if x > 20.0 {
		x = 20.0
	}
	INV_LN2 :: f32(1.4426950408889634)
	LN2_HI :: f32(0.693145751953125)
	LN2_LO :: f32(1.4286068203094172e-6)
	kf := math.round(x * INV_LN2)
	k := i32(kf)
	r := (x - kf * LN2_HI) - kf * LN2_LO
	poly := 1.0 + r * (1.0 + r * (0.5 + r * (0.16666667 + r * (0.041666668 + r * 0.008333334))))
	exp_bits := (k + 127) << 23
	if exp_bits <= 0 {
		return 0.0
	}
	pow2k := transmute(f32)u32(exp_bits)
	return poly * pow2k
}

silu_det :: proc "contextless" (x: f32) -> f32 {
	if x >= 0.0 {
		return x / (1.0 + exp_det(-x))
	}
	e := exp_det(x)
	return x * (e / (1.0 + e))
}

simd_dot :: proc "contextless" (a: []f32, b: []f32, n: int) -> f32 {
	acc := F32x4{0, 0, 0, 0}
	i := 0
	for ; i + 4 <= n; i += 4 {
		va := F32x4{a[i], a[i + 1], a[i + 2], a[i + 3]}
		vb := F32x4{b[i], b[i + 1], b[i + 2], b[i + 3]}
		acc += va * vb
	}
	arr := simd.to_array(acc)
	sum := arr[0] + arr[1] + arr[2] + arr[3]
	for ; i < n; i += 1 {
		sum += a[i] * b[i]
	}
	return sum
}

simd_axpy :: proc "contextless" (dst: []f32, scale: f32, src: []f32, n: int) {
	vs := F32x4{scale, scale, scale, scale}
	i := 0
	for ; i + 4 <= n; i += 4 {
		vd := F32x4{dst[i], dst[i + 1], dst[i + 2], dst[i + 3]}
		vx := F32x4{src[i], src[i + 1], src[i + 2], src[i + 3]}
		arr := simd.to_array(vd + vs * vx)
		dst[i + 0] = arr[0]
		dst[i + 1] = arr[1]
		dst[i + 2] = arr[2]
		dst[i + 3] = arr[3]
	}
	for ; i < n; i += 1 {
		dst[i] += scale * src[i]
	}
}

simd_add_inplace :: proc "contextless" (dst: []f32, src: []f32, n: int) {
	i := 0
	for ; i + 4 <= n; i += 4 {
		vd := F32x4{dst[i], dst[i + 1], dst[i + 2], dst[i + 3]}
		vx := F32x4{src[i], src[i + 1], src[i + 2], src[i + 3]}
		arr := simd.to_array(vd + vx)
		dst[i + 0] = arr[0]
		dst[i + 1] = arr[1]
		dst[i + 2] = arr[2]
		dst[i + 3] = arr[3]
	}
	for ; i < n; i += 1 {
		dst[i] += src[i]
	}
}

rmsnorm_simd :: proc "contextless" (x: []f32, gamma: []f32, out: []f32, n: int) {
	sq := F32x4{0, 0, 0, 0}
	for i := 0; i < n; i += 4 {
		vx := F32x4{x[i], x[i + 1], x[i + 2], x[i + 3]}
		sq += vx * vx
	}
	arr := simd.to_array(sq)
	mean_sq := (arr[0] + arr[1] + arr[2] + arr[3]) / f32(n)
	inv_rms := 1.0 / math.sqrt(mean_sq + 1e-5)
	vinv := F32x4{inv_rms, inv_rms, inv_rms, inv_rms}
	for i := 0; i < n; i += 4 {
		vx := F32x4{x[i], x[i + 1], x[i + 2], x[i + 3]}
		vg := F32x4{gamma[i], gamma[i + 1], gamma[i + 2], gamma[i + 3]}
		res := simd.to_array(vx * vinv * vg)
		out[i + 0] = res[0]
		out[i + 1] = res[1]
		out[i + 2] = res[2]
		out[i + 3] = res[3]
	}
}

// Apply decoupled Rotary Position Embedding in-place on D_ROPE vector (paired 2k, 2k+1).
apply_rope_inplace :: proc "contextless" (vec: []f32, pos: int, rope_inv_freq: ^[D_ROPE / 2]f32) {
	p := f32(pos)
	for k := 0; k < D_ROPE / 2; k += 1 {
		angle := p * rope_inv_freq[k]
		c := cos_poly(angle)
		s := sin_poly(angle)
		x0 := vec[2 * k]
		x1 := vec[2 * k + 1]
		vec[2 * k] = x0 * c - x1 * s
		vec[2 * k + 1] = x0 * s + x1 * c
	}
}
