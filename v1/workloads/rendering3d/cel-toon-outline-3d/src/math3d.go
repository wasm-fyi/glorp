package main

import "math"

type Vec3 struct {
	X, Y, Z float32
}

type Vec4 struct {
	X, Y, Z, W float32
}

type Mat4 [16]float32

func v3Add(a, b Vec3) Vec3 { return Vec3{a.X + b.X, a.Y + b.Y, a.Z + b.Z} }
func v3Sub(a, b Vec3) Vec3 { return Vec3{a.X - b.X, a.Y - b.Y, a.Z - b.Z} }
func v3Mul(a Vec3, s float32) Vec3 { return Vec3{a.X * s, a.Y * s, a.Z * s} }
func v3Dot(a, b Vec3) float32 { return a.X*b.X + a.Y*b.Y + a.Z*b.Z }

func v3Cross(a, b Vec3) Vec3 {
	return Vec3{
		a.Y*b.Z - a.Z*b.Y,
		a.Z*b.X - a.X*b.Z,
		a.X*b.Y - a.Y*b.X,
	}
}

func v3Norm(v Vec3) Vec3 {
	l2 := v3Dot(v, v)
	if l2 < 1e-12 {
		return Vec3{0, 0, 1}
	}
	inv := float32(1.0 / math.Sqrt(float64(l2)))
	return Vec3{v.X * inv, v.Y * inv, v.Z * inv}
}

func mat4Mul(a, b Mat4) Mat4 {
	var r Mat4
	for col := 0; col < 4; col++ {
		for row := 0; row < 4; row++ {
			r[col*4+row] = a[0*4+row]*b[col*4+0] +
				a[1*4+row]*b[col*4+1] +
				a[2*4+row]*b[col*4+2] +
				a[3*4+row]*b[col*4+3]
		}
	}
	return r
}

func mat4MulVec4(m Mat4, v Vec4) Vec4 {
	return Vec4{
		m[0]*v.X + m[4]*v.Y + m[8]*v.Z + m[12]*v.W,
		m[1]*v.X + m[5]*v.Y + m[9]*v.Z + m[13]*v.W,
		m[2]*v.X + m[6]*v.Y + m[10]*v.Z + m[14]*v.W,
		m[3]*v.X + m[7]*v.Y + m[11]*v.Z + m[15]*v.W,
	}
}

func mat4MulDir(m Mat4, v Vec3) Vec3 {
	return Vec3{
		m[0]*v.X + m[4]*v.Y + m[8]*v.Z,
		m[1]*v.X + m[5]*v.Y + m[9]*v.Z,
		m[2]*v.X + m[6]*v.Y + m[10]*v.Z,
	}
}

func mat4Perspective(fovYRad, aspect, nearZ, farZ float32) Mat4 {
	f := float32(1.0 / math.Tan(float64(fovYRad)*0.5))
	nf := 1.0 / (nearZ - farZ)
	return Mat4{
		f / aspect, 0, 0, 0,
		0, f, 0, 0,
		0, 0, (farZ + nearZ) * nf, -1,
		0, 0, 2 * farZ * nearZ * nf, 0,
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

func mat4TRS(pos Vec3, yaw, pitch, scale float32) Mat4 {
	cy := float32(math.Cos(float64(yaw)))
	sy := float32(math.Sin(float64(yaw)))
	cp := float32(math.Cos(float64(pitch)))
	sp := float32(math.Sin(float64(pitch)))

	return Mat4{
		cy * scale, sy * sp * scale, -sy * cp * scale, 0,
		0, cp * scale, sp * scale, 0,
		sy * scale, -cy * sp * scale, cy * cp * scale, 0,
		pos.X, pos.Y, pos.Z, 1,
	}
}
