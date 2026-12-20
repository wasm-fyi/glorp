package main

import "math"

type Vec3 struct {
	X, Y, Z float64
}

func V3(x, y, z float64) Vec3 { return Vec3{x, y, z} }

func (a Vec3) Add(b Vec3) Vec3 { return Vec3{a.X + b.X, a.Y + b.Y, a.Z + b.Z} }
func (a Vec3) Sub(b Vec3) Vec3 { return Vec3{a.X - b.X, a.Y - b.Y, a.Z - b.Z} }
func (a Vec3) Mul(s float64) Vec3 { return Vec3{a.X * s, a.Y * s, a.Z * s} }
func (a Vec3) Neg() Vec3       { return Vec3{-a.X, -a.Y, -a.Z} }
func (a Vec3) Dot(b Vec3) float64 {
	return a.X*b.X + a.Y*b.Y + a.Z*b.Z
}
func (a Vec3) Cross(b Vec3) Vec3 {
	return Vec3{
		a.Y*b.Z - a.Z*b.Y,
		a.Z*b.X - a.X*b.Z,
		a.X*b.Y - a.Y*b.X,
	}
}
func (a Vec3) LenSq() float64 { return a.X*a.X + a.Y*a.Y + a.Z*a.Z }
func (a Vec3) Len() float64   { return math.Sqrt(a.LenSq()) }

func (a Vec3) Normalized() Vec3 {
	l := a.Len()
	if l < 1e-12 {
		return Vec3{0, 1, 0}
	}
	return a.Mul(1.0 / l)
}

type Quat struct {
	X, Y, Z, W float64
}

func QuatFromAxisAngle(axis Vec3, angle float64) Quat {
	u := axis.Normalized()
	half := 0.5 * angle
	s := math.Sin(half)
	c := math.Cos(half)
	return Quat{u.X * s, u.Y * s, u.Z * s, c}
}

func (q Quat) Rotate(v Vec3) Vec3 {
	tx := 2.0 * (q.Y*v.Z - q.Z*v.Y)
	ty := 2.0 * (q.Z*v.X - q.X*v.Z)
	tz := 2.0 * (q.X*v.Y - q.Y*v.X)
	return Vec3{
		v.X + q.W*tx + (q.Y*tz - q.Z*ty),
		v.Y + q.W*ty + (q.Z*tx - q.X*tz),
		v.Z + q.W*tz + (q.X*ty - q.Y*tx),
	}
}

func (q Quat) InvRotate(v Vec3) Vec3 {
	inv := Quat{-q.X, -q.Y, -q.Z, q.W}
	return inv.Rotate(v)
}

type Pose struct {
	Pos Vec3
	Rot Quat
}
