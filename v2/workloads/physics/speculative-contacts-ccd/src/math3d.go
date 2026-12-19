package main

import "math"

type Vec3 struct {
	X, Y, Z float32
}

type Quat struct {
	X, Y, Z, W float32
}

type Mat3 struct {
	M [9]float32
}

type AABB struct {
	Min Vec3
	Max Vec3
}

func v3(x, y, z float32) Vec3 { return Vec3{X: x, Y: y, Z: z} }

func v3Add(a, b Vec3) Vec3 { return Vec3{a.X + b.X, a.Y + b.Y, a.Z + b.Z} }
func v3Sub(a, b Vec3) Vec3 { return Vec3{a.X - b.X, a.Y - b.Y, a.Z - b.Z} }
func v3Scale(a Vec3, s float32) Vec3 { return Vec3{a.X * s, a.Y * s, a.Z * s} }
func v3Dot(a, b Vec3) float32 { return a.X*b.X + a.Y*b.Y + a.Z*b.Z }
func v3Cross(a, b Vec3) Vec3 {
	return Vec3{
		a.Y*b.Z - a.Z*b.Y,
		a.Z*b.X - a.X*b.Z,
		a.X*b.Y - a.Y*b.X,
	}
}
func v3LenSq(a Vec3) float32 { return a.X*a.X + a.Y*a.Y + a.Z*a.Z }
func v3Len(a Vec3) float32   { return float32(math.Sqrt(float64(v3LenSq(a)))) }

func v3Normalize(a Vec3) Vec3 {
	l := v3Len(a)
	if l < 1e-12 {
		return Vec3{0, 1, 0}
	}
	inv := float32(1.0) / l
	return Vec3{a.X * inv, a.Y * inv, a.Z * inv}
}

func absf(x float32) float32 {
	if x < 0 {
		return -x
	}
	return x
}

func minf(a, b float32) float32 {
	if a < b {
		return a
	}
	return b
}

func maxf(a, b float32) float32 {
	if a > b {
		return a
	}
	return b
}

func clampf(v, lo, hi float32) float32 {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func quatIdentity() Quat { return Quat{0, 0, 0, 1} }

func quatNormalize(q Quat) Quat {
	l := float32(math.Sqrt(float64(q.X*q.X + q.Y*q.Y + q.Z*q.Z + q.W*q.W)))
	if l < 1e-12 {
		return quatIdentity()
	}
	inv := float32(1.0) / l
	return Quat{q.X * inv, q.Y * inv, q.Z * inv, q.W * inv}
}

func quatIntegrate(q Quat, omega Vec3, dt float32) Quat {
	half := float32(0.5) * dt
	ox, oy, oz := omega.X*half, omega.Y*half, omega.Z*half
	nq := Quat{
		X: q.X + (ox*q.W + oy*q.Z - oz*q.Y),
		Y: q.Y + (oy*q.W + oz*q.X - ox*q.Z),
		Z: q.Z + (oz*q.W + ox*q.Y - oy*q.X),
		W: q.W - (ox*q.X + oy*q.Y + oz*q.Z),
	}
	return quatNormalize(nq)
}

func quatToMat3(q Quat) Mat3 {
	xx, yy, zz := q.X*q.X, q.Y*q.Y, q.Z*q.Z
	xy, xz, yz := q.X*q.Y, q.X*q.Z, q.Y*q.Z
	wx, wy, wz := q.W*q.X, q.W*q.Y, q.W*q.Z
	return Mat3{M: [9]float32{
		1 - 2*(yy+zz), 2 * (xy - wz), 2 * (xz + wy),
		2 * (xy + wz), 1 - 2*(xx+zz), 2 * (yz - wx),
		2 * (xz - wy), 2 * (yz + wx), 1 - 2*(xx+yy),
	}}
}

func mat3MulVec(m Mat3, v Vec3) Vec3 {
	return Vec3{
		m.M[0]*v.X + m.M[1]*v.Y + m.M[2]*v.Z,
		m.M[3]*v.X + m.M[4]*v.Y + m.M[5]*v.Z,
		m.M[6]*v.X + m.M[7]*v.Y + m.M[8]*v.Z,
	}
}

func mat3TransposeMulVec(m Mat3, v Vec3) Vec3 {
	return Vec3{
		m.M[0]*v.X + m.M[3]*v.Y + m.M[6]*v.Z,
		m.M[1]*v.X + m.M[4]*v.Y + m.M[7]*v.Z,
		m.M[2]*v.X + m.M[5]*v.Y + m.M[8]*v.Z,
	}
}

func computeWorldInvInertia(rot Mat3, invI Vec3) Mat3 {
	// R * diag(invI) * R^T
	var out Mat3
	for r := 0; r < 3; r++ {
		r0 := rot.M[r*3+0] * invI.X
		r1 := rot.M[r*3+1] * invI.Y
		r2 := rot.M[r*3+2] * invI.Z
		for c := 0; c < 3; c++ {
			out.M[r*3+c] = r0*rot.M[c*3+0] + r1*rot.M[c*3+1] + r2*rot.M[c*3+2]
		}
	}
	return out
}

func buildTangentBasis(n Vec3) (Vec3, Vec3) {
	var t1 Vec3
	if absf(n.X) >= 0.57735 {
		t1 = v3Normalize(Vec3{n.Y, -n.X, 0})
	} else {
		t1 = v3Normalize(Vec3{0, n.Z, -n.Y})
	}
	t2 := v3Cross(n, t1)
	return t1, t2
}
