package main

PI :: 3.14159265358979323846
TWO_PI :: 6.28318530717958647692
HALF_PI :: 1.57079632679489661923

abs_f64 :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

sqrt_f64 :: proc "contextless" (x: f64) -> f64 {
	if x <= 0.0 do return 0.0
	g := x > 1.0 ? x * 0.5 : 1.0
	for i := 0; i < 18; i += 1 {
		g = 0.5 * (g + x / g)
	}
	return g
}

reduce_pi :: proc "contextless" (x: f64) -> f64 {
	k := i64(x / TWO_PI)
	r := x - f64(k) * TWO_PI
	for r > PI {
		r -= TWO_PI
	}
	for r < -PI {
		r += TWO_PI
	}
	return r
}

sin_f64 :: proc "contextless" (x: f64) -> f64 {
	r := reduce_pi(x)
	if r > HALF_PI {
		r = PI - r
	} else if r < -HALF_PI {
		r = -PI - r
	}
	r2 := r * r
	term := r
	sum := r
	for k := 1; k <= 9; k += 1 {
		term *= -r2 / f64((2 * k) * (2 * k + 1))
		sum += term
	}
	return sum
}

cos_f64 :: proc "contextless" (x: f64) -> f64 {
	return sin_f64(x + HALF_PI)
}

vec3_dot :: proc "contextless" (a, b: [3]f64) -> f64 {
	return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

vec3_cross :: proc "contextless" (a, b: [3]f64) -> [3]f64 {
	return [3]f64{
		a[1] * b[2] - a[2] * b[1],
		a[2] * b[0] - a[0] * b[2],
		a[0] * b[1] - a[1] * b[0],
	}
}

vec3_norm :: proc "contextless" (a: [3]f64) -> f64 {
	return sqrt_f64(vec3_dot(a, a))
}

quat_norm :: proc "contextless" (q: [4]f64) -> [4]f64 {
	n := sqrt_f64(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3])
	if n < 1e-15 {
		return [4]f64{1.0, 0.0, 0.0, 0.0}
	}
	inv := 1.0 / n
	return [4]f64{q[0] * inv, q[1] * inv, q[2] * inv, q[3] * inv}
}

quat_mul :: proc "contextless" (a, b: [4]f64) -> [4]f64 {
	return [4]f64{
		a[0] * b[0] - a[1] * b[1] - a[2] * b[2] - a[3] * b[3],
		a[0] * b[1] + a[1] * b[0] + a[2] * b[3] - a[3] * b[2],
		a[0] * b[2] - a[1] * b[3] + a[2] * b[0] + a[3] * b[1],
		a[0] * b[3] + a[1] * b[2] - a[2] * b[1] + a[3] * b[0],
	}
}

quat_to_mat3 :: proc "contextless" (q: [4]f64) -> [9]f64 {
	w, x, y, z := q[0], q[1], q[2], q[3]
	xx, yy, zz := x * x, y * y, z * z
	xy, xz, yz := x * y, x * z, y * z
	wx, wy, wz := w * x, w * y, w * z
	return [9]f64{
		1.0 - 2.0 * (yy + zz), 2.0 * (xy - wz),       2.0 * (xz + wy),
		2.0 * (xy + wz),       1.0 - 2.0 * (xx + zz), 2.0 * (yz - wx),
		2.0 * (xz - wy),       2.0 * (yz + wx),       1.0 - 2.0 * (xx + yy),
	}
}

mat3_mul_vec3 :: proc "contextless" (m: [9]f64, v: [3]f64) -> [3]f64 {
	return [3]f64{
		m[0] * v[0] + m[1] * v[1] + m[2] * v[2],
		m[3] * v[0] + m[4] * v[1] + m[5] * v[2],
		m[6] * v[0] + m[7] * v[1] + m[8] * v[2],
	}
}

// Compute R * diag(d) * R^T * v in two mat3-vec3 transforms without full 3x3*3x3*3x3 build
world_diag_mul :: proc "contextless" (R: [9]f64, diag: [3]f64, v: [3]f64) -> [3]f64 {
	// v_body = R^T * v
	vb := [3]f64{
		R[0] * v[0] + R[3] * v[1] + R[6] * v[2],
		R[1] * v[0] + R[4] * v[1] + R[7] * v[2],
		R[2] * v[0] + R[5] * v[1] + R[8] * v[2],
	}
	// scale in body frame
	sb := [3]f64{diag[0] * vb[0], diag[1] * vb[1], diag[2] * vb[2]}
	// R * sb
	return mat3_mul_vec3(R, sb)
}
