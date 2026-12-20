package main

import "math"

const (
	MaxHullVerts = 16
	MaxHullFaces = 12
	MaxFaceVerts = 8
)

type Mat3 struct {
	M [9]float64
}

func Mat3Identity() Mat3 {
	return Mat3{M: [9]float64{1, 0, 0, 0, 1, 0, 0, 0, 1}}
}

func Mat3FromAxisAngle(axis Vec3, angle float64) Mat3 {
	u := vNorm(axis)
	c := math.Cos(angle)
	s := math.Sin(angle)
	omc := 1.0 - c
	return Mat3{M: [9]float64{
		c + u.X*u.X*omc, u.X*u.Y*omc - u.Z*s, u.X*u.Z*omc + u.Y*s,
		u.Y*u.X*omc + u.Z*s, c + u.Y*u.Y*omc, u.Y*u.Z*omc - u.X*s,
		u.Z*u.X*omc - u.Y*s, u.Z*u.Y*omc + u.X*s, c + u.Z*u.Z*omc,
	}}
}

func Mat3MulVec(m *Mat3, v Vec3) Vec3 {
	return Vec3{
		X: m.M[0]*v.X + m.M[1]*v.Y + m.M[2]*v.Z,
		Y: m.M[3]*v.X + m.M[4]*v.Y + m.M[5]*v.Z,
		Z: m.M[6]*v.X + m.M[7]*v.Y + m.M[8]*v.Z,
	}
}

func Mat3Mul(a, b *Mat3) Mat3 {
	var out Mat3
	for r := 0; r < 3; r++ {
		for c := 0; c < 3; c++ {
			out.M[r*3+c] = a.M[r*3+0]*b.M[0*3+c] + a.M[r*3+1]*b.M[1*3+c] + a.M[r*3+2]*b.M[2*3+c]
		}
	}
	return out
}

func Mat3Orthonormalize(m *Mat3) Mat3 {
	c0 := vNorm(Vec3{m.M[0], m.M[3], m.M[6]})
	c1Raw := Vec3{m.M[1], m.M[4], m.M[7]}
	c1 := vNorm(vSub(c1Raw, vScale(c0, vDot(c0, c1Raw))))
	c2 := vCross(c0, c1)
	return Mat3{M: [9]float64{
		c0.X, c1.X, c2.X,
		c0.Y, c1.Y, c2.Y,
		c0.Z, c1.Z, c2.Z,
	}}
}

type HullFace struct {
	Normal   Vec3
	NumVerts int
	Idx      [MaxFaceVerts]int
}

type ConvexHull struct {
	NumVerts int
	NumFaces int
	Verts    [MaxHullVerts]Vec3
	Faces    [MaxHullFaces]HullFace
	Radius   float64
}

type RigidBody struct {
	Pos          Vec3
	Vel          Vec3
	Rot          Mat3
	Omega        Vec3
	Mass         float64
	InvMass      float64
	InvInertiaB  Vec3
	Hull         ConvexHull
	WorldVerts   [MaxHullVerts]Vec3
	WorldNormals [MaxHullFaces]Vec3
	WorldFaceD   [MaxHullFaces]float64
	AabbMin      Vec3
	AabbMax      Vec3
}

func MakeBoxHull(hx, hy, hz float64) ConvexHull {
	var h ConvexHull
	h.NumVerts = 8
	h.NumFaces = 6
	h.Verts[0] = Vec3{-hx, -hy, -hz}
	h.Verts[1] = Vec3{hx, -hy, -hz}
	h.Verts[2] = Vec3{hx, hy, -hz}
	h.Verts[3] = Vec3{-hx, hy, -hz}
	h.Verts[4] = Vec3{-hx, -hy, hz}
	h.Verts[5] = Vec3{hx, -hy, hz}
	h.Verts[6] = Vec3{hx, hy, hz}
	h.Verts[7] = Vec3{-hx, hy, hz}

	h.Faces[0] = HullFace{Normal: Vec3{0, 0, -1}, NumVerts: 4, Idx: [MaxFaceVerts]int{0, 3, 2, 1}}
	h.Faces[1] = HullFace{Normal: Vec3{0, 0, 1}, NumVerts: 4, Idx: [MaxFaceVerts]int{4, 5, 6, 7}}
	h.Faces[2] = HullFace{Normal: Vec3{0, -1, 0}, NumVerts: 4, Idx: [MaxFaceVerts]int{0, 1, 5, 4}}
	h.Faces[3] = HullFace{Normal: Vec3{0, 1, 0}, NumVerts: 4, Idx: [MaxFaceVerts]int{3, 7, 6, 2}}
	h.Faces[4] = HullFace{Normal: Vec3{-1, 0, 0}, NumVerts: 4, Idx: [MaxFaceVerts]int{0, 4, 7, 3}}
	h.Faces[5] = HullFace{Normal: Vec3{1, 0, 0}, NumVerts: 4, Idx: [MaxFaceVerts]int{1, 2, 6, 5}}
	h.Radius = math.Sqrt(hx*hx + hy*hy + hz*hz)
	return h
}

func MakeHexPrismHull(radius, halfH float64) ConvexHull {
	var h ConvexHull
	h.NumVerts = 12
	h.NumFaces = 8
	for i := 0; i < 6; i++ {
		ang := (float64(i) * math.Pi) / 3.0
		cx := radius * math.Cos(ang)
		cz := radius * math.Sin(ang)
		h.Verts[i] = Vec3{cx, -halfH, cz}
		h.Verts[6+i] = Vec3{cx, halfH, cz}
	}
	h.Faces[0] = HullFace{Normal: Vec3{0, -1, 0}, NumVerts: 6, Idx: [MaxFaceVerts]int{0, 1, 2, 3, 4, 5}}
	h.Faces[1] = HullFace{Normal: Vec3{0, 1, 0}, NumVerts: 6, Idx: [MaxFaceVerts]int{6, 11, 10, 9, 8, 7}}
	for i := 0; i < 6; i++ {
		next := (i + 1) % 6
		ang := (float64(i) + 0.5) * (math.Pi / 3.0)
		h.Faces[2+i] = HullFace{
			Normal:   Vec3{math.Cos(ang), 0, math.Sin(ang)},
			NumVerts: 4,
			Idx:      [MaxFaceVerts]int{i, 6 + i, 6 + next, next},
		}
	}
	h.Radius = math.Hypot(radius, halfH)
	return h
}

func MakeFrustumHull(botR, topR, halfH float64) ConvexHull {
	var h ConvexHull
	h.NumVerts = 8
	h.NumFaces = 6
	h.Verts[0] = Vec3{-botR, -halfH, -botR}
	h.Verts[1] = Vec3{botR, -halfH, -botR}
	h.Verts[2] = Vec3{botR, -halfH, botR}
	h.Verts[3] = Vec3{-botR, -halfH, botR}
	h.Verts[4] = Vec3{-topR, halfH, -topR}
	h.Verts[5] = Vec3{topR, halfH, -topR}
	h.Verts[6] = Vec3{topR, halfH, topR}
	h.Verts[7] = Vec3{-topR, halfH, topR}

	h.Faces[0] = HullFace{Normal: Vec3{0, -1, 0}, NumVerts: 4, Idx: [MaxFaceVerts]int{0, 1, 2, 3}}
	h.Faces[1] = HullFace{Normal: Vec3{0, 1, 0}, NumVerts: 4, Idx: [MaxFaceVerts]int{4, 7, 6, 5}}
	slopeLen := math.Hypot(2.0*halfH, botR-topR)
	ny := (botR - topR) / slopeLen
	nh := (2.0 * halfH) / slopeLen
	h.Faces[2] = HullFace{Normal: Vec3{0, ny, -nh}, NumVerts: 4, Idx: [MaxFaceVerts]int{0, 4, 5, 1}}
	h.Faces[3] = HullFace{Normal: Vec3{nh, ny, 0}, NumVerts: 4, Idx: [MaxFaceVerts]int{1, 5, 6, 2}}
	h.Faces[4] = HullFace{Normal: Vec3{0, ny, nh}, NumVerts: 4, Idx: [MaxFaceVerts]int{2, 6, 7, 3}}
	h.Faces[5] = HullFace{Normal: Vec3{-nh, ny, 0}, NumVerts: 4, Idx: [MaxFaceVerts]int{3, 7, 4, 0}}
	h.Radius = math.Sqrt(2.0*botR*botR + halfH*halfH)
	return h
}

func (b *RigidBody) UpdateWorldBounds() {
	b.AabbMin = Vec3{1e30, 1e30, 1e30}
	b.AabbMax = Vec3{-1e30, -1e30, -1e30}
	for i := 0; i < b.Hull.NumVerts; i++ {
		w := vAdd(b.Pos, Mat3MulVec(&b.Rot, b.Hull.Verts[i]))
		b.WorldVerts[i] = w
		if w.X < b.AabbMin.X {
			b.AabbMin.X = w.X
		}
		if w.Y < b.AabbMin.Y {
			b.AabbMin.Y = w.Y
		}
		if w.Z < b.AabbMin.Z {
			b.AabbMin.Z = w.Z
		}
		if w.X > b.AabbMax.X {
			b.AabbMax.X = w.X
		}
		if w.Y > b.AabbMax.Y {
			b.AabbMax.Y = w.Y
		}
		if w.Z > b.AabbMax.Z {
			b.AabbMax.Z = w.Z
		}
	}
	for f := 0; f < b.Hull.NumFaces; f++ {
		wn := Mat3MulVec(&b.Rot, b.Hull.Faces[f].Normal)
		b.WorldNormals[f] = wn
		v0 := b.WorldVerts[b.Hull.Faces[f].Idx[0]]
		b.WorldFaceD[f] = vDot(wn, v0)
	}
}
