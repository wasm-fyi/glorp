package main

import "math"

const (
	GridU     = 32
	GridV     = 32
	NumVerts  = GridU * GridV
	NumTris   = GridU * GridV * 2
	MaxVtxPer = 64
	MaxTriPer = 124
	MaxMeshlets = 64
)

type Vec3 struct {
	X, Y, Z float32
}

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

func v3Len(a Vec3) float32 {
	return float32(math.Sqrt(float64(v3Dot(a, a))))
}

func v3Norm(a Vec3) Vec3 {
	l2 := v3Dot(a, a)
	if l2 <= 1e-20 {
		return Vec3{0, 1, 0}
	}
	inv := float32(1.0 / math.Sqrt(float64(l2)))
	return v3Scale(a, inv)
}

type Mesh struct {
	Pos          [NumVerts]Vec3
	Tris         [NumTris][3]uint16
	TriNorm      [NumTris]Vec3
	TriArea      [NumTris]float32
	TriCenter    [NumTris]Vec3
	VertTriStart [NumVerts + 1]int32
	VertTris     [NumTris * 3]int32
}

func buildProceduralTorusMesh(m *Mesh) {
	const R = 6.0
	const rBase = 2.2
	twoPi := 2.0 * math.Pi

	for iu := 0; iu < GridU; iu++ {
		u := twoPi * float64(iu) / float64(GridU)
		cu, su := math.Cos(u), math.Sin(u)
		for iv := 0; iv < GridV; iv++ {
			v := twoPi * float64(iv) / float64(GridV)
			cv, sv := math.Cos(v), math.Sin(v)
			// Organic displaced torus ripple
			r := rBase + 0.35*math.Sin(3.0*u+2.0*v) + 0.15*math.Cos(5.0*v-u)
			x := (R + r*cv) * cu
			y := r * sv
			z := (R + r*cv) * su
			m.Pos[iu*GridV+iv] = Vec3{float32(x), float32(y), float32(z)}
		}
	}

	ti := 0
	var counts [NumVerts]int32
	for iu := 0; iu < GridU; iu++ {
		nu := (iu + 1) % GridU
		for iv := 0; iv < GridV; iv++ {
			nv := (iv + 1) % GridV
			v00 := uint16(iu*GridV + iv)
			v10 := uint16(nu*GridV + iv)
			v01 := uint16(iu*GridV + nv)
			v11 := uint16(nu*GridV + nv)

			// Outward-facing CCW winding on torus
			m.Tris[ti] = [3]uint16{v00, v10, v11}
			ti++
			m.Tris[ti] = [3]uint16{v00, v11, v01}
			ti++
		}
	}

	for t := 0; t < NumTris; t++ {
		i0, i1, i2 := m.Tris[t][0], m.Tris[t][1], m.Tris[t][2]
		counts[i0]++
		counts[i1]++
		counts[i2]++

		p0, p1, p2 := m.Pos[i0], m.Pos[i1], m.Pos[i2]
		cr := v3Cross(v3Sub(p1, p0), v3Sub(p2, p0))
		area2 := v3Len(cr)
		m.TriArea[t] = 0.5 * area2
		if area2 > 1e-12 {
			m.TriNorm[t] = v3Scale(cr, 1.0/area2)
		} else {
			m.TriNorm[t] = Vec3{0, 1, 0}
		}
		m.TriCenter[t] = v3Scale(v3Add(p0, v3Add(p1, p2)), 1.0/3.0)
	}

	var cur [NumVerts]int32
	offset := int32(0)
	for v := 0; v < NumVerts; v++ {
		m.VertTriStart[v] = offset
		cur[v] = offset
		offset += counts[v]
	}
	m.VertTriStart[NumVerts] = offset

	for t := 0; t < NumTris; t++ {
		for k := 0; k < 3; k++ {
			v := m.Tris[t][k]
			m.VertTris[cur[v]] = int32(t)
			cur[v]++
		}
	}
}
