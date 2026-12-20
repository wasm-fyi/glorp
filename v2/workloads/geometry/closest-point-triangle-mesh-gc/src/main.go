package main

import "math"

var gMesh TriMesh

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func quantizeF64(v float64) uint64 {
	// Quantize to 1e-9 grid so minor rounding variations do not skew integer hash,
	// while still validating exact geometric coordinates.
	q := int64(math.Round(v * 1e6))
	return uint64(q)
}

var gUnitTC TriEdgeCache

type katCase struct {
	p    Vec3
	feat FeatureKind
	exp  Vec3
}

var gKATCases = [7]katCase{
	{Vec3{-1.0, -1.0, 0.5}, FeatVertexA, Vec3{0, 0, 0}},
	{Vec3{3.0, -0.5, -1.0}, FeatVertexB, Vec3{2, 0, 0}},
	{Vec3{-0.5, 3.0, 0.25}, FeatVertexC, Vec3{0, 2, 0}},
	{Vec3{1.0, -1.0, 0.0}, FeatEdgeAB, Vec3{1, 0, 0}},
	{Vec3{2.0, 2.0, 1.0}, FeatEdgeBC, Vec3{1, 1, 0}},
	{Vec3{-1.0, 1.0, -2.0}, FeatEdgeAC, Vec3{0, 1, 0}},
	{Vec3{0.5, 0.5, 3.0}, FeatFace, Vec3{0.5, 0.5, 0}},
}

func verifyAllVoronoiRegions() bool {
	// Single canonical triangle in XY plane: A=(0,0,0), B=(2,0,0), C=(0,2,0)
	gUnitTC = MakeTriEdgeCache(Vec3{0, 0, 0}, Vec3{2, 0, 0}, Vec3{0, 2, 0})

	for i := 0; i < len(gKATCases); i++ {
		q, f := ClosestPointOnTriangle(gKATCases[i].p, &gUnitTC)
		if f != gKATCases[i].feat || q.DistSq(gKATCases[i].exp) > 1e-12 {
			return false
		}
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyAllVoronoiRegions() {
		return 0xDEAD0001
	}

	var acc uint64 = 14695981039346656037
	var featureMask uint32

	// 1. Warped terrain mesh queries
	gMesh.BuildTerrainMesh()
	var rng uint64 = 0x123456789abcdef0
	for i := 0; i < 160; i++ {
		rng ^= rng << 13
		rng ^= rng >> 7
		rng ^= rng << 17
		fx := float64(int64(rng&0xFFFF)-32768) / 3276.8
		fy := float64(int64((rng>>16)&0xFFFF)-32768) / 3276.8
		fz := float64(int64((rng>>32)&0xFFFF)-32768) / 6553.6
		hit := gMesh.ClosestPoint(Vec3{fx, fy, fz})
		featureMask |= 1 << uint(hit.Feature)
		acc = fnv1a64(acc, uint64(hit.TriID))
		acc = fnv1a64(acc, uint64(hit.Feature))
		acc = fnv1a64(acc, quantizeF64(hit.Closest.X))
		acc = fnv1a64(acc, quantizeF64(hit.Closest.Y))
		acc = fnv1a64(acc, quantizeF64(hit.Closest.Z))
		acc = fnv1a64(acc, quantizeF64(hit.DistSq))
	}

	// 2. Perturbed octahedron queries (interior & exterior rays)
	gMesh.BuildPerturbedOctahedron()
	for i := 0; i < 120; i++ {
		t := float64(i) * 0.173
		r := 0.4 + 3.2*float64(i%7)/6.0
		p := Vec3{
			r * math.Cos(t) * math.Sin(t*0.7+0.3),
			r * math.Sin(t) * math.Sin(t*0.7+0.3),
			r * math.Cos(t*0.7+0.3),
		}
		hit := gMesh.ClosestPoint(p)
		featureMask |= 1 << uint(hit.Feature)
		acc = fnv1a64(acc, uint64(hit.TriID))
		acc = fnv1a64(acc, uint64(hit.Feature))
		acc = fnv1a64(acc, quantizeF64(hit.Closest.X))
		acc = fnv1a64(acc, quantizeF64(hit.Closest.Y))
		acc = fnv1a64(acc, quantizeF64(hit.Closest.Z))
	}

	acc = fnv1a64(acc, uint64(featureMask))
	return acc
}

func main() {}
