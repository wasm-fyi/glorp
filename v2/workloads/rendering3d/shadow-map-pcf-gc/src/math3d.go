package main

import "math"

type Vec3 struct {
	X, Y, Z float32
}

type Vec4 struct {
	X, Y, Z, W float32
}

type Mat4 [16]float32 // column-major

func v3Add(a, b Vec3) Vec3      { return Vec3{a.X + b.X, a.Y + b.Y, a.Z + b.Z} }
func v3Sub(a, b Vec3) Vec3      { return Vec3{a.X - b.X, a.Y - b.Y, a.Z - b.Z} }
func v3Scale(a Vec3, s float32) Vec3 { return Vec3{a.X * s, a.Y * s, a.Z * s} }
func v3Dot(a, b Vec3) float32   { return a.X*b.X + a.Y*b.Y + a.Z*b.Z }

func v3Cross(a, b Vec3) Vec3 {
	return Vec3{
		a.Y*b.Z - a.Z*b.Y,
		a.Z*b.X - a.X*b.Z,
		a.X*b.Y - a.Y*b.X,
	}
}

func v3Norm(a Vec3) Vec3 {
	l := float32(math.Sqrt(float64(v3Dot(a, a))))
	if l < 1e-7 {
		return Vec3{0, 1, 0}
	}
	inv := 1.0 / l
	return Vec3{a.X * inv, a.Y * inv, a.Z * inv}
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

func mat4Mul(a, b Mat4) Mat4 {
	var out Mat4
	for c := 0; c < 4; c++ {
		for r := 0; r < 4; r++ {
			out[c*4+r] = a[0*4+r]*b[c*4+0] +
				a[1*4+r]*b[c*4+1] +
				a[2*4+r]*b[c*4+2] +
				a[3*4+r]*b[c*4+3]
		}
	}
	return out
}

func mat4MulVec4(m Mat4, v Vec4) Vec4 {
	return Vec4{
		m[0]*v.X + m[4]*v.Y + m[8]*v.Z + m[12]*v.W,
		m[1]*v.X + m[5]*v.Y + m[9]*v.Z + m[13]*v.W,
		m[2]*v.X + m[6]*v.Y + m[10]*v.Z + m[14]*v.W,
		m[3]*v.X + m[7]*v.Y + m[11]*v.Z + m[15]*v.W,
	}
}

func mat4LookAt(eye, target, up Vec3) Mat4 {
	f := v3Norm(v3Sub(target, eye))
	s := v3Norm(v3Cross(f, up))
	u := v3Cross(s, f)
	return Mat4{
		s.X, u.X, -f.X, 0,
		s.Y, u.Y, -f.Y, 0,
		s.Z, u.Z, -f.Z, 0,
		-v3Dot(s, eye), -v3Dot(u, eye), v3Dot(f, eye), 1,
	}
}

// Orthographic projection mapping z in [-near, -far] -> NDC [0, 1]
func mat4Ortho(l, r, b, t, near, far float32) Mat4 {
	rl := 1.0 / (r - l)
	tb := 1.0 / (t - b)
	fn := 1.0 / (far - near)
	return Mat4{
		2 * rl, 0, 0, 0,
		0, 2 * tb, 0, 0,
		0, 0, -fn, 0,
		-(r + l) * rl, -(t + b) * tb, -near * fn, 1,
	}
}

func mat4Perspective(fovYRad, aspect, near, far float32) Mat4 {
	f := float32(1.0 / math.Tan(float64(fovYRad)*0.5))
	fn := 1.0 / (near - far)
	return Mat4{
		f / aspect, 0, 0, 0,
		0, f, 0, 0,
		0, 0, (far + near) * fn, -1,
		0, 0, 2 * far * near * fn, 0,
	}
}
