package main

import "math"

const (
	MaxVerts = 1024
	MaxTris  = 2048
)

type Vertex struct {
	Pos    Vec3
	Normal Vec3
}

type Tri struct {
	I0, I1, I2 uint16
}

type Mesh struct {
	Verts    [MaxVerts]Vertex
	NumVerts int
	Tris     [MaxTris]Tri
	NumTris  int
}

func recomputeSmoothNormals(m *Mesh) {
	for i := 0; i < m.NumVerts; i++ {
		m.Verts[i].Normal = Vec3{0, 0, 0}
	}
	for t := 0; t < m.NumTris; t++ {
		tri := m.Tris[t]
		p0 := m.Verts[tri.I0].Pos
		p1 := m.Verts[tri.I1].Pos
		p2 := m.Verts[tri.I2].Pos
		fn := v3Cross(v3Sub(p1, p0), v3Sub(p2, p0))
		m.Verts[tri.I0].Normal = v3Add(m.Verts[tri.I0].Normal, fn)
		m.Verts[tri.I1].Normal = v3Add(m.Verts[tri.I1].Normal, fn)
		m.Verts[tri.I2].Normal = v3Add(m.Verts[tri.I2].Normal, fn)
	}
	for i := 0; i < m.NumVerts; i++ {
		m.Verts[i].Normal = v3Norm(m.Verts[i].Normal)
	}
}

func buildTorusMesh(m *Mesh, majorR, minorR float32, segU, segV int) {
	m.NumVerts = 0
	m.NumTris = 0
	for iu := 0; iu < segU; iu++ {
		u := 2.0 * math.Pi * float64(iu) / float64(segU)
		cu := float32(math.Cos(u))
		su := float32(math.Sin(u))
		for iv := 0; iv < segV; iv++ {
			v := 2.0 * math.Pi * float64(iv) / float64(segV)
			cv := float32(math.Cos(v))
			sv := float32(math.Sin(v))
			r := majorR + minorR*cv
			px := r * cu
			py := minorR * sv
			pz := r * su
			nx := cu * cv
			ny := sv
			nz := su * cv
			m.Verts[m.NumVerts] = Vertex{
				Pos:    Vec3{px, py, pz},
				Normal: v3Norm(Vec3{nx, ny, nz}),
			}
			m.NumVerts++
		}
	}
	for iu := 0; iu < segU; iu++ {
		nu := (iu + 1) % segU
		for iv := 0; iv < segV; iv++ {
			nv := (iv + 1) % segV
			a := uint16(iu*segV + iv)
			b := uint16(nu*segV + iv)
			c := uint16(nu*segV + nv)
			d := uint16(iu*segV + nv)
			m.Tris[m.NumTris] = Tri{a, b, c}
			m.NumTris++
			m.Tris[m.NumTris] = Tri{a, c, d}
			m.NumTris++
		}
	}
}

func buildSphereMesh(m *Mesh, radius float32, rings, sectors int) {
	m.NumVerts = 0
	m.NumTris = 0
	for r := 0; r <= rings; r++ {
		theta := math.Pi * float64(r) / float64(rings)
		st := float32(math.Sin(theta))
		ct := float32(math.Cos(theta))
		for s := 0; s < sectors; s++ {
			phi := 2.0 * math.Pi * float64(s) / float64(sectors)
			sp := float32(math.Sin(phi))
			cp := float32(math.Cos(phi))
			n := Vec3{st * cp, ct, st * sp}
			m.Verts[m.NumVerts] = Vertex{
				Pos:    v3Mul(n, radius),
				Normal: n,
			}
			m.NumVerts++
		}
	}
	for r := 0; r < rings; r++ {
		for s := 0; s < sectors; s++ {
			ns := (s + 1) % sectors
			a := uint16(r*sectors + s)
			b := uint16((r+1)*sectors + s)
			c := uint16((r+1)*sectors + ns)
			d := uint16(r*sectors + ns)
			if r > 0 {
				m.Tris[m.NumTris] = Tri{a, d, c}
				m.NumTris++
			}
			if r+1 < rings {
				m.Tris[m.NumTris] = Tri{a, c, b}
				m.NumTris++
			}
		}
	}
	recomputeSmoothNormals(m)
}

func buildOctaCapsuleMesh(m *Mesh, radius, height float32, sides int) {
	m.NumVerts = 0
	m.NumTris = 0
	// Bottom cap center (0), bottom ring (1..sides), top ring (sides+1..2*sides), top cap center
	m.Verts[0] = Vertex{Pos: Vec3{0, -height*0.5 - radius*0.4, 0}}
	m.NumVerts = 1
	for ring := 0; ring < 2; ring++ {
		y := -height * 0.5
		if ring == 1 {
			y = height * 0.5
		}
		for s := 0; s < sides; s++ {
			a := 2.0 * math.Pi * float64(s) / float64(sides)
			m.Verts[m.NumVerts] = Vertex{
				Pos: Vec3{radius * float32(math.Cos(a)), y, radius * float32(math.Sin(a))},
			}
			m.NumVerts++
		}
	}
	topCenter := uint16(m.NumVerts)
	m.Verts[m.NumVerts] = Vertex{Pos: Vec3{0, height*0.5 + radius*0.4, 0}}
	m.NumVerts++

	for s := 0; s < sides; s++ {
		ns := (s + 1) % sides
		b0 := uint16(1 + s)
		b1 := uint16(1 + ns)
		t0 := uint16(1 + sides + s)
		t1 := uint16(1 + sides + ns)
		m.Tris[m.NumTris] = Tri{0, b1, b0}
		m.NumTris++
		m.Tris[m.NumTris] = Tri{b0, b1, t1}
		m.NumTris++
		m.Tris[m.NumTris] = Tri{b0, t1, t0}
		m.NumTris++
		m.Tris[m.NumTris] = Tri{topCenter, t0, t1}
		m.NumTris++
	}
	recomputeSmoothNormals(m)
}
