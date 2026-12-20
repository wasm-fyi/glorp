package main

import "math"

const (
	MaxVerts = 256
	MaxTris  = 512
)

type TriIdx struct {
	I0, I1, I2 uint16
}

type TriMesh struct {
	Verts     [MaxVerts]Vec3
	NumVerts  int
	Tris      [MaxTris]TriIdx
	Cache     [MaxTris]TriEdgeCache
	TriMin    [MaxTris]Vec3
	TriMax    [MaxTris]Vec3
	NumTris   int
}

func (m *TriMesh) Reset() {
	m.NumVerts = 0
	m.NumTris = 0
}

func (m *TriMesh) AddVertex(v Vec3) uint16 {
	idx := uint16(m.NumVerts)
	m.Verts[m.NumVerts] = v
	m.NumVerts++
	return idx
}

func (m *TriMesh) AddTriangle(i0, i1, i2 uint16) {
	a := m.Verts[i0]
	b := m.Verts[i1]
	c := m.Verts[i2]
	t := m.NumTris
	m.Tris[t] = TriIdx{i0, i1, i2}
	m.Cache[t] = MakeTriEdgeCache(a, b, c)
	m.TriMin[t] = Vec3{
		math.Min(a.X, math.Min(b.X, c.X)),
		math.Min(a.Y, math.Min(b.Y, c.Y)),
		math.Min(a.Z, math.Min(b.Z, c.Z)),
	}
	m.TriMax[t] = Vec3{
		math.Max(a.X, math.Max(b.X, c.X)),
		math.Max(a.Y, math.Max(b.Y, c.Y)),
		math.Max(a.Z, math.Max(b.Z, c.Z)),
	}
	m.NumTris++
}

func boxDistSq(p, bmin, bmax Vec3) float64 {
	var d2 float64
	if p.X < bmin.X {
		dx := bmin.X - p.X
		d2 += dx * dx
	} else if p.X > bmax.X {
		dx := p.X - bmax.X
		d2 += dx * dx
	}
	if p.Y < bmin.Y {
		dy := bmin.Y - p.Y
		d2 += dy * dy
	} else if p.Y > bmax.Y {
		dy := p.Y - bmax.Y
		d2 += dy * dy
	}
	if p.Z < bmin.Z {
		dz := bmin.Z - p.Z
		d2 += dz * dz
	} else if p.Z > bmax.Z {
		dz := p.Z - bmax.Z
		d2 += dz * dz
	}
	return d2
}

type QueryHit struct {
	Closest Vec3
	DistSq  float64
	TriID   int
	Feature FeatureKind
}

// ClosestPoint finds the closest point on the indexed mesh to p using
// AABB lower-bound pruning and cached Voronoi-region triangle tests.
func (m *TriMesh) ClosestPoint(p Vec3) QueryHit {
	best := QueryHit{
		DistSq: math.Inf(1),
		TriID:  -1,
	}
	for i := 0; i < m.NumTris; i++ {
		if boxDistSq(p, m.TriMin[i], m.TriMax[i]) > best.DistSq {
			continue
		}
		q, feat := ClosestPointOnTriangle(p, &m.Cache[i])
		d2 := p.DistSq(q)
		if d2 < best.DistSq {
			best.Closest = q
			best.DistSq = d2
			best.TriID = i
			best.Feature = feat
		}
	}
	return best
}

// BuildTerrainMesh constructs a deterministic 12x12 warped terrain patch (144 verts, 242 tris).
func (m *TriMesh) BuildTerrainMesh() {
	m.Reset()
	const grid = 12
	for gy := 0; gy < grid; gy++ {
		v := float64(gy) / float64(grid-1)
		for gx := 0; gx < grid; gx++ {
			u := float64(gx) / float64(grid-1)
			x := (u - 0.5) * 8.0 + 0.12*math.Sin(v*5.0)
			y := (v - 0.5) * 8.0 + 0.12*math.Cos(u*4.0)
			z := 0.9*math.Sin(x*0.9)*math.Cos(y*0.8) + 0.25*math.Cos(x*1.7+y*1.3)
			m.AddVertex(Vec3{x, y, z})
		}
	}
	for gy := 0; gy < grid-1; gy++ {
		for gx := 0; gx < grid-1; gx++ {
			i0 := uint16(gy*grid + gx)
			i1 := i0 + 1
			i2 := i0 + grid
			i3 := i2 + 1
			if (gx+gy)&1 == 0 {
				m.AddTriangle(i0, i1, i3)
				m.AddTriangle(i0, i3, i2)
			} else {
				m.AddTriangle(i0, i1, i2)
				m.AddTriangle(i1, i3, i2)
			}
		}
	}
}

// BuildPerturbedOctahedron constructs a 2-level subdivided perturbed octahedron (66 verts, 128 tris).
func (m *TriMesh) BuildPerturbedOctahedron() {
	m.Reset()
	const nu = 8
	const nv = 8
	// Latitude-longitude closed-ish patch with polar caps
	south := m.AddVertex(Vec3{0, 0, -2.1})
	north := m.AddVertex(Vec3{0, 0, 2.2})
	for iy := 1; iy < nv; iy++ {
		phi := (float64(iy)/float64(nv) - 0.5) * math.Pi
		cp := math.Cos(phi)
		sp := math.Sin(phi)
		for ix := 0; ix < nu; ix++ {
			theta := float64(ix) * (2.0 * math.Pi / float64(nu))
			r := 2.0 + 0.3*math.Sin(3.0*theta)*cp + 0.2*math.Cos(2.0*phi)
			m.AddVertex(Vec3{r * cp * math.Cos(theta), r * cp * math.Sin(theta), r * sp})
		}
	}
	// South cap
	for ix := 0; ix < nu; ix++ {
		n0 := uint16(2 + ix)
		n1 := uint16(2 + ((ix + 1) % nu))
		m.AddTriangle(south, n1, n0)
	}
	// Middle bands
	for iy := 0; iy < nv-2; iy++ {
		r0 := 2 + iy*nu
		r1 := 2 + (iy+1)*nu
		for ix := 0; ix < nu; ix++ {
			nx := (ix + 1) % nu
			a := uint16(r0 + ix)
			b := uint16(r0 + nx)
			c := uint16(r1 + ix)
			d := uint16(r1 + nx)
			m.AddTriangle(a, b, d)
			m.AddTriangle(a, d, c)
		}
	}
	// North cap
	topBase := 2 + (nv-2)*nu
	for ix := 0; ix < nu; ix++ {
		n0 := uint16(topBase + ix)
		n1 := uint16(topBase + ((ix + 1) % nu))
		m.AddTriangle(n0, n1, north)
	}
}
