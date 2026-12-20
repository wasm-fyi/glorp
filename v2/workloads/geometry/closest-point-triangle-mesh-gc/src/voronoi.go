package main

// Vec3 represents a 3D point or vector in float64 precision.
type Vec3 struct {
	X, Y, Z float64
}

func (a Vec3) Add(b Vec3) Vec3 { return Vec3{a.X + b.X, a.Y + b.Y, a.Z + b.Z} }
func (a Vec3) Sub(b Vec3) Vec3 { return Vec3{a.X - b.X, a.Y - b.Y, a.Z - b.Z} }
func (a Vec3) Scale(s float64) Vec3 {
	return Vec3{a.X * s, a.Y * s, a.Z * s}
}
func (a Vec3) Dot(b Vec3) float64 { return a.X*b.X + a.Y*b.Y + a.Z*b.Z }
func (a Vec3) LenSq() float64     { return a.X*a.X + a.Y*a.Y + a.Z*a.Z }
func (a Vec3) DistSq(b Vec3) float64 {
	dx := a.X - b.X
	dy := a.Y - b.Y
	dz := a.Z - b.Z
	return dx*dx + dy*dy + dz*dz
}

type FeatureKind uint8

const (
	FeatVertexA FeatureKind = 1
	FeatVertexB FeatureKind = 2
	FeatVertexC FeatureKind = 3
	FeatEdgeAB  FeatureKind = 4
	FeatEdgeBC  FeatureKind = 5
	FeatEdgeAC  FeatureKind = 6
	FeatFace    FeatureKind = 7
)

// TriEdgeCache stores precomputed triangle edge vectors and dot products
// so repeated closest-point queries against a triangle mesh avoid redundant work.
type TriEdgeCache struct {
	A, B, C Vec3
	AB, AC  Vec3
	D00     float64 // AB . AB
	D01     float64 // AB . AC
	D11     float64 // AC . AC
}

func MakeTriEdgeCache(a, b, c Vec3) TriEdgeCache {
	ab := b.Sub(a)
	ac := c.Sub(a)
	return TriEdgeCache{
		A:   a,
		B:   b,
		C:   c,
		AB:  ab,
		AC:  ac,
		D00: ab.Dot(ab),
		D01: ab.Dot(ac),
		D11: ac.Dot(ac),
	}
}

// ClosestPointOnTriangle computes the closest point on triangle (A, B, C) to p
// using Christer Ericson's Voronoi-region classification (Real-Time Collision Detection, 5.1.5).
func ClosestPointOnTriangle(p Vec3, tc *TriEdgeCache) (Vec3, FeatureKind) {
	// Check if P in vertex region outside A
	ap := p.Sub(tc.A)
	d1 := tc.AB.Dot(ap)
	d2 := tc.AC.Dot(ap)
	if d1 <= 0.0 && d2 <= 0.0 {
		return tc.A, FeatVertexA
	}

	// Check if P in vertex region outside B
	bp := p.Sub(tc.B)
	d3 := tc.AB.Dot(bp)
	d4 := tc.AC.Dot(bp)
	if d3 >= 0.0 && d4 <= d3 {
		return tc.B, FeatVertexB
	}

	// Check if P in edge region of AB; if so return projection onto AB
	vc := d1*d4 - d3*d2
	if vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0 {
		denom := d1 - d3
		v := 0.0
		if denom != 0.0 {
			v = d1 / denom
		}
		return tc.A.Add(tc.AB.Scale(v)), FeatEdgeAB
	}

	// Check if P in vertex region outside C
	cp := p.Sub(tc.C)
	d5 := tc.AB.Dot(cp)
	d6 := tc.AC.Dot(cp)
	if d6 >= 0.0 && d5 <= d6 {
		return tc.C, FeatVertexC
	}

	// Check if P in edge region of AC; if so return projection onto AC
	vb := d5*d2 - d1*d6
	if vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0 {
		denom := d2 - d6
		w := 0.0
		if denom != 0.0 {
			w = d2 / denom
		}
		return tc.A.Add(tc.AC.Scale(w)), FeatEdgeAC
	}

	// Check if P in edge region of BC; if so return projection onto BC
	va := d3*d6 - d5*d4
	if va <= 0.0 && (d4-d3) >= 0.0 && (d5-d6) >= 0.0 {
		d43 := d4 - d3
		d56 := d5 - d6
		denom := d43 + d56
		w := 0.0
		if denom != 0.0 {
			w = d43 / denom
		}
		return tc.B.Add(tc.C.Sub(tc.B).Scale(w)), FeatEdgeBC
	}

	// P inside face region: compute barycentric coordinates via Voronoi areas (va, vb, vc)
	sum := va + vb + vc
	if sum == 0.0 {
		return tc.A, FeatVertexA
	}
	inv := 1.0 / sum
	v := vb * inv
	w := vc * inv
	return tc.A.Add(tc.AB.Scale(v)).Add(tc.AC.Scale(w)), FeatFace
}
