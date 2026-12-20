package main

import "core:simd"
import "base:intrinsics"

F32x4 :: #simd[4]f32
I32x4 :: #simd[4]i32

PI :: f32(3.14159265358979323846)
TWO_PI :: f32(6.28318530717958647692)
HALF_PI :: f32(1.57079632679489661923)

Vec3 :: [3]f32
Mat3 :: [3][3]f32
Mat6 :: [6][6]f32
Vec6 :: [6]f32

SE3 :: struct {
	R: Mat3,
	t: Vec3,
}

sqrt_f32 :: proc "contextless" (x: f32) -> f32 {
	if x <= 0.0 {
		return 0.0
	}
	return intrinsics.sqrt(x)
}

abs_f32 :: proc "contextless" (x: f32) -> f32 {
	return x < 0.0 ? -x : x
}

cos_f32 :: proc "contextless" (x_in: f32) -> f32 {
	x := x_in
	for x > PI {
		x -= TWO_PI
	}
	for x < -PI {
		x += TWO_PI
	}
	sign: f32 = 1.0
	if x > HALF_PI {
		x = PI - x
		sign = -1.0
	} else if x < -HALF_PI {
		x = -PI - x
		sign = -1.0
	}
	x2 := x * x
	return sign * (1.0 + x2 * (-0.5 + x2 * (0.041666667 + x2 * (-0.0013888889 + x2 * 0.000024801587))))
}

sin_f32 :: proc "contextless" (x: f32) -> f32 {
	return cos_f32(x - HALF_PI)
}

dot3 :: proc "contextless" (a, b: Vec3) -> f32 {
	return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

cross3 :: proc "contextless" (a, b: Vec3) -> Vec3 {
	return Vec3{
		a[1] * b[2] - a[2] * b[1],
		a[2] * b[0] - a[0] * b[2],
		a[0] * b[1] - a[1] * b[0],
	}
}

mat3_identity :: proc "contextless" () -> Mat3 {
	return Mat3{
		{1, 0, 0},
		{0, 1, 0},
		{0, 0, 1},
	}
}

mat3_mul :: proc "contextless" (A, B: Mat3) -> Mat3 {
	C: Mat3
	for i in 0 ..< 3 {
		// SIMD128 3-element row dot against 4-padded B columns
		b0 := F32x4{B[0][0], B[0][1], B[0][2], 0}
		b1 := F32x4{B[1][0], B[1][1], B[1][2], 0}
		b2 := F32x4{B[2][0], B[2][1], B[2][2], 0}
		acc := F32x4{A[i][0], A[i][0], A[i][0], 0} * b0
		acc += F32x4{A[i][1], A[i][1], A[i][1], 0} * b1
		acc += F32x4{A[i][2], A[i][2], A[i][2], 0} * b2
		arr := simd.to_array(acc)
		C[i][0] = arr[0]
		C[i][1] = arr[1]
		C[i][2] = arr[2]
	}
	return C
}

mat3_mul_transpose_right :: proc "contextless" (A, B: Mat3) -> Mat3 {
	C: Mat3
	for i in 0 ..< 3 {
		for j in 0 ..< 3 {
			C[i][j] = A[i][0] * B[j][0] + A[i][1] * B[j][1] + A[i][2] * B[j][2]
		}
	}
	return C
}

mat3_vec :: proc "contextless" (A: Mat3, v: Vec3) -> Vec3 {
	return Vec3{
		A[0][0] * v[0] + A[0][1] * v[1] + A[0][2] * v[2],
		A[1][0] * v[0] + A[1][1] * v[1] + A[1][2] * v[2],
		A[2][0] * v[0] + A[2][1] * v[1] + A[2][2] * v[2],
	}
}

skew3 :: proc "contextless" (w: Vec3) -> Mat3 {
	return Mat3{
		{0, -w[2], w[1]},
		{w[2], 0, -w[0]},
		{-w[1], w[0], 0},
	}
}

exp_se3 :: proc "contextless" (xi: Vec6) -> SE3 {
	rho := Vec3{xi[0], xi[1], xi[2]}
	phi := Vec3{xi[3], xi[4], xi[5]}
	th2 := dot3(phi, phi)
	th := sqrt_f32(th2)

	K := skew3(phi)
	K2 := mat3_mul(K, K)

	R := mat3_identity()
	V := mat3_identity()

	c1, c2, c3: f32
	if th < 1e-4 {
		c1 = 1.0 - th2 / 6.0
		c2 = 0.5 - th2 / 24.0
		c3 = (1.0 / 6.0) - th2 / 120.0
	} else {
		s := sin_f32(th)
		c := cos_f32(th)
		inv_th := 1.0 / th
		inv_th2 := inv_th * inv_th
		c1 = s * inv_th
		c2 = (1.0 - c) * inv_th2
		c3 = (th - s) * (inv_th2 * inv_th)
	}

	for i in 0 ..< 3 {
		for j in 0 ..< 3 {
			R[i][j] += c1 * K[i][j] + c2 * K2[i][j]
			V[i][j] += c2 * K[i][j] + c3 * K2[i][j]
		}
	}

	return SE3{R = R, t = mat3_vec(V, rho)}
}

se3_compose :: proc "contextless" (A, B: SE3) -> SE3 {
	return SE3{
		R = mat3_mul(A.R, B.R),
		t = mat3_vec(A.R, B.t) + A.t,
	}
}

invert_3x3_sym :: proc "contextless" (M: Mat3) -> (Mat3, bool) {
	c00 := M[1][1] * M[2][2] - M[1][2] * M[2][1]
	c01 := M[1][2] * M[2][0] - M[1][0] * M[2][2]
	c02 := M[1][0] * M[2][1] - M[1][1] * M[2][0]
	det := M[0][0] * c00 + M[0][1] * c01 + M[0][2] * c02
	if abs_f32(det) < 1e-12 {
		return mat3_identity(), false
	}
	inv_det := 1.0 / det
	c11 := M[0][0] * M[2][2] - M[0][2] * M[2][0]
	c12 := M[0][1] * M[2][0] - M[0][0] * M[2][1]
	c22 := M[0][0] * M[1][1] - M[0][1] * M[1][0]

	Inv: Mat3
	Inv[0][0] = c00 * inv_det
	Inv[0][1] = c01 * inv_det
	Inv[0][2] = c02 * inv_det
	Inv[1][0] = Inv[0][1]
	Inv[1][1] = c11 * inv_det
	Inv[1][2] = c12 * inv_det
	Inv[2][0] = Inv[0][2]
	Inv[2][1] = Inv[1][2]
	Inv[2][2] = c22 * inv_det
	return Inv, true
}

solve_6x6 :: proc "contextless" (A_in: Mat6, b_in: Vec6) -> (Vec6, bool) {
	A := A_in
	b := b_in
	x: Vec6

	for col in 0 ..< 6 {
		piv := col
		max_v := abs_f32(A[col][col])
		for row in (col + 1) ..< 6 {
			v := abs_f32(A[row][col])
			if v > max_v {
				max_v = v
				piv = row
			}
		}
		if max_v < 1e-10 {
			return x, false
		}
		if piv != col {
			for k in col ..< 6 {
				tmp := A[col][k]
				A[col][k] = A[piv][k]
				A[piv][k] = tmp
			}
			bt := b[col]
			b[col] = b[piv]
			b[piv] = bt
		}
		inv_diag := 1.0 / A[col][col]
		for row in (col + 1) ..< 6 {
			fac := A[row][col] * inv_diag
			if fac == 0.0 {
				continue
			}
			for k in col ..< 6 {
				A[row][k] -= fac * A[col][k]
			}
			b[row] -= fac * b[col]
		}
	}

	for i := 5; i >= 0; i -= 1 {
		s := b[i]
		for j in (i + 1) ..< 6 {
			s -= A[i][j] * x[j]
		}
		x[i] = s / A[i][i]
	}
	return x, true
}
