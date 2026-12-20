package main

import "math"

type Vec3 struct {
	X, Y, Z float64
}

func (a Vec3) Add(b Vec3) Vec3      { return Vec3{a.X + b.X, a.Y + b.Y, a.Z + b.Z} }
func (a Vec3) Sub(b Vec3) Vec3      { return Vec3{a.X - b.X, a.Y - b.Y, a.Z - b.Z} }
func (a Vec3) Scale(s float64) Vec3 { return Vec3{a.X * s, a.Y * s, a.Z * s} }
func (a Vec3) Dot(b Vec3) float64   { return a.X*b.X + a.Y*b.Y + a.Z*b.Z }
func (a Vec3) Len2() float64        { return a.X*a.X + a.Y*a.Y + a.Z*a.Z }
func (a Vec3) Len() float64         { return math.Sqrt(a.Len2()) }

func (a Vec3) Cross(b Vec3) Vec3 {
	return Vec3{
		a.Y*b.Z - a.Z*b.Y,
		a.Z*b.X - a.X*b.Z,
		a.X*b.Y - a.Y*b.X,
	}
}

func (a Vec3) Min(b Vec3) Vec3 {
	x, y, z := a.X, a.Y, a.Z
	if b.X < x {
		x = b.X
	}
	if b.Y < y {
		y = b.Y
	}
	if b.Z < z {
		z = b.Z
	}
	return Vec3{x, y, z}
}

func (a Vec3) Max(b Vec3) Vec3 {
	x, y, z := a.X, a.Y, a.Z
	if b.X > x {
		x = b.X
	}
	if b.Y > y {
		y = b.Y
	}
	if b.Z > z {
		z = b.Z
	}
	return Vec3{x, y, z}
}

type Triangle struct {
	A, B, C  Vec3
	Centroid Vec3
	AreaVec  Vec3 // area * unit_normal = 0.5 * (B-A) x (C-A)
	Area     float64
}

// Exact Van Oosterom-Strackee solid angle winding contribution of triangle `t` at `q`
func triangleWinding(t *Triangle, q Vec3) float64 {
	a := t.A.Sub(q)
	b := t.B.Sub(q)
	c := t.C.Sub(q)
	la := a.Len()
	lb := b.Len()
	lc := c.Len()
	if la < 1e-12 || lb < 1e-12 || lc < 1e-12 {
		return 0.0
	}
	det := a.Dot(b.Cross(c))
	denom := la*lb*lc + a.Dot(b)*lc + b.Dot(c)*la + c.Dot(a)*lb
	omega := 2.0 * math.Atan2(det, denom)
	return omega * (1.0 / (4.0 * math.Pi))
}
