package main

import "math"

const (
	MaxPrims     = 3072
	MaxBvh2Nodes = MaxPrims * 2
	MaxBvh4Nodes = MaxPrims
	NumBins      = 16
	MaxLeafPrims = 4
	InfPos       = float32(1e30)
	InfNeg       = float32(-1e30)
)

// Contiguous SoA triangle geometry and precomputed primitive bounds
type TriangleScene struct {
	NumPrims int32

	// Triangle vertices in SoA (v0, edge1 = v1-v0, edge2 = v2-v0)
	V0X [MaxPrims]float32
	V0Y [MaxPrims]float32
	V0Z [MaxPrims]float32
	E1X [MaxPrims]float32
	E1Y [MaxPrims]float32
	E1Z [MaxPrims]float32
	E2X [MaxPrims]float32
	E2Y [MaxPrims]float32
	E2Z [MaxPrims]float32

	// Reordered leaf-contiguous triangles for high-throughput BVH traversal
	OrdV0X [MaxPrims]float32
	OrdV0Y [MaxPrims]float32
	OrdV0Z [MaxPrims]float32
	OrdE1X [MaxPrims]float32
	OrdE1Y [MaxPrims]float32
	OrdE1Z [MaxPrims]float32
	OrdE2X [MaxPrims]float32
	OrdE2Y [MaxPrims]float32
	OrdE2Z [MaxPrims]float32
	OrigID [MaxPrims]int32

	// Primitive AABB min/max and centroids in SoA
	MinX [MaxPrims]float32
	MinY [MaxPrims]float32
	MinZ [MaxPrims]float32
	MaxX [MaxPrims]float32
	MaxY [MaxPrims]float32
	MaxZ [MaxPrims]float32
	CenX [MaxPrims]float32
	CenY [MaxPrims]float32
	CenZ [MaxPrims]float32
}

type xorshift32 struct {
	state uint32
}

func (r *xorshift32) nextU32() uint32 {
	x := r.state
	x ^= x << 13
	x ^= x >> 17
	x ^= x << 5
	r.state = x
	return x
}

func (r *xorshift32) nextF32() float32 {
	return float32(r.nextU32()&0xFFFFFF) * (1.0 / 16777216.0)
}

func (r *xorshift32) rangeF32(lo, hi float32) float32 {
	return lo + (hi-lo)*r.nextF32()
}

func minF32(a, b float32) float32 {
	if a < b {
		return a
	}
	return b
}

func maxF32(a, b float32) float32 {
	if a > b {
		return a
	}
	return b
}

func (s *TriangleScene) addTri(ax, ay, az, bx, by, bz, cx, cy, cz float32) {
	if s.NumPrims >= MaxPrims {
		return
	}
	i := s.NumPrims
	s.V0X[i] = ax
	s.V0Y[i] = ay
	s.V0Z[i] = az
	s.E1X[i] = bx - ax
	s.E1Y[i] = by - ay
	s.E1Z[i] = bz - az
	s.E2X[i] = cx - ax
	s.E2Y[i] = cy - ay
	s.E2Z[i] = cz - az

	mnx := minF32(ax, minF32(bx, cx))
	mny := minF32(ay, minF32(by, cy))
	mnz := minF32(az, minF32(bz, cz))
	mxx := maxF32(ax, maxF32(bx, cx))
	mxy := maxF32(ay, maxF32(by, cy))
	mxz := maxF32(az, maxF32(bz, cz))

	s.MinX[i] = mnx
	s.MinY[i] = mny
	s.MinZ[i] = mnz
	s.MaxX[i] = mxx
	s.MaxY[i] = mxy
	s.MaxZ[i] = mxz
	s.CenX[i] = 0.5 * (mnx + mxx)
	s.CenY[i] = 0.5 * (mny + mxy)
	s.CenZ[i] = 0.5 * (mnz + mxz)
	s.NumPrims++
}

func (s *TriangleScene) addUVSphere(cx, cy, cz, radius float32, rings, segs int) {
	for r := 0; r < rings; r++ {
		t0 := float64(r) * math.Pi / float64(rings)
		t1 := float64(r+1) * math.Pi / float64(rings)
		st0, ct0 := float32(math.Sin(t0)), float32(math.Cos(t0))
		st1, ct1 := float32(math.Sin(t1)), float32(math.Cos(t1))

		for g := 0; g < segs; g++ {
			p0 := float64(g) * 2.0 * math.Pi / float64(segs)
			p1 := float64(g+1) * 2.0 * math.Pi / float64(segs)
			sp0, cp0 := float32(math.Sin(p0)), float32(math.Cos(p0))
			sp1, cp1 := float32(math.Sin(p1)), float32(math.Cos(p1))

			x00 := cx + radius*st0*cp0
			y00 := cy + radius*ct0
			z00 := cz + radius*st0*sp0

			x10 := cx + radius*st0*cp1
			y10 := cy + radius*ct0
			z10 := cz + radius*st0*sp1

			x01 := cx + radius*st1*cp0
			y01 := cy + radius*ct1
			z01 := cz + radius*st1*sp0

			x11 := cx + radius*st1*cp1
			y11 := cy + radius*ct1
			z11 := cz + radius*st1*sp1

			if r > 0 {
				s.addTri(x00, y00, z00, x01, y01, z01, x10, y10, z10)
			}
			if r < rings-1 {
				s.addTri(x10, y10, z10, x01, y01, z01, x11, y11, z11)
			}
		}
	}
}

func (s *TriangleScene) addTorus(cx, cy, cz, majorR, minorR float32, uSegs, vSegs int) {
	for u := 0; u < uSegs; u++ {
		a0 := float64(u) * 2.0 * math.Pi / float64(uSegs)
		a1 := float64(u+1) * 2.0 * math.Pi / float64(uSegs)
		ca0, sa0 := float32(math.Cos(a0)), float32(math.Sin(a0))
		ca1, sa1 := float32(math.Cos(a1)), float32(math.Sin(a1))

		for v := 0; v < vSegs; v++ {
			b0 := float64(v) * 2.0 * math.Pi / float64(vSegs)
			b1 := float64(v+1) * 2.0 * math.Pi / float64(vSegs)
			cb0, sb0 := float32(math.Cos(b0)), float32(math.Sin(b0))
			cb1, sb1 := float32(math.Cos(b1)), float32(math.Sin(b1))

			r0 := majorR + minorR*cb0
			r1 := majorR + minorR*cb1

			x00, y00, z00 := cx+r0*ca0, cy+minorR*sb0, cz+r0*sa0
			x10, y10, z10 := cx+r0*ca1, cy+minorR*sb0, cz+r0*sa1
			x01, y01, z01 := cx+r1*ca0, cy+minorR*sb1, cz+r1*sa0
			x11, y11, z11 := cx+r1*ca1, cy+minorR*sb1, cz+r1*sa1

			s.addTri(x00, y00, z00, x10, y10, z10, x11, y11, z11)
			s.addTri(x00, y00, z00, x11, y11, z11, x01, y01, z01)
		}
	}
}

func (s *TriangleScene) addBox(x0, y0, z0, x1, y1, z1 float32) {
	// 6 faces * 2 triangles = 12 triangles
	// -Z and +Z
	s.addTri(x0, y0, z0, x1, y1, z0, x1, y0, z0)
	s.addTri(x0, y0, z0, x0, y1, z0, x1, y1, z0)
	s.addTri(x0, y0, z1, x1, y0, z1, x1, y1, z1)
	s.addTri(x0, y0, z1, x1, y1, z1, x0, y1, z1)
	// -Y and +Y
	s.addTri(x0, y0, z0, x1, y0, z0, x1, y0, z1)
	s.addTri(x0, y0, z0, x1, y0, z1, x0, y0, z1)
	s.addTri(x0, y1, z0, x1, y1, z1, x1, y1, z0)
	s.addTri(x0, y1, z0, x0, y1, z1, x1, y1, z1)
	// -X and +X
	s.addTri(x0, y0, z0, x0, y0, z1, x0, y1, z1)
	s.addTri(x0, y0, z0, x0, y1, z1, x0, y1, z0)
	s.addTri(x1, y0, z0, x1, y1, z1, x1, y0, z1)
	s.addTri(x1, y0, z0, x1, y1, z0, x1, y1, z1)
}

var gTerrainHeights [29][29]float32

// Build heterogeneous multi-scale 3D scenes that stress SAH binning & spatial clustering
func buildScene(s *TriangleScene, sceneID int) {
	s.NumPrims = 0
	rng := xorshift32{state: uint32(0x9E3779B9) ^ (uint32(sceneID+1) * 0x45D9F3B)}

	if sceneID == 0 {
		// Scene 0: Cornell enclosure + geodesic spheres + tilted torus + dense micro-leaf canopy
		// Large enclosure floor & back wall (multi-scale triangles)
		s.addTri(-12, -4, -12, 12, -4, -12, 12, -4, 12)
		s.addTri(-12, -4, -12, 12, -4, 12, -12, -4, 12)
		s.addTri(-12, -4, -12, -12, 12, -12, 12, 12, -12)
		s.addTri(-12, -4, -12, 12, 12, -12, 12, -4, -12)

		// Three tessellated spheres at varied scales
		s.addUVSphere(-3.2, 0.5, -1.5, 2.1, 14, 22)
		s.addUVSphere(3.4, -0.8, 1.2, 1.5, 12, 18)
		s.addUVSphere(0.0, 3.6, -2.5, 1.2, 10, 16)

		// High-curvature torus centerpiece
		s.addTorus(0.2, 0.2, 1.8, 2.2, 0.55, 24, 12)

		// Architectural pedestals
		s.addBox(-5.5, -4.0, -4.0, -1.0, -1.6, 0.8)
		s.addBox(1.8, -4.0, -0.5, 5.0, -2.3, 2.9)

		// Dense clustered foliage / particle triangles (exercises deep SAH subdivision)
		centers := [4][3]float32{
			{-4.5, 4.2, 2.2},
			{4.8, 3.8, -2.0},
			{0.0, -2.2, 4.8},
			{-2.2, 2.5, -4.8},
		}
		for s.NumPrims < 2600 {
			c := centers[rng.nextU32()&3]
			px := c[0] + rng.rangeF32(-1.8, 1.8)
			py := c[1] + rng.rangeF32(-1.4, 1.4)
			pz := c[2] + rng.rangeF32(-1.8, 1.8)
			sc := rng.rangeF32(0.08, 0.32)
			ax := px + rng.rangeF32(-sc, sc)
			ay := py + rng.rangeF32(-sc, sc)
			az := pz + rng.rangeF32(-sc, sc)
			bx := px + rng.rangeF32(-sc, sc)
			by := py + rng.rangeF32(-sc, sc)
			bz := pz + rng.rangeF32(-sc, sc)
			cx := px + rng.rangeF32(-sc, sc)
			cy := py + rng.rangeF32(-sc, sc)
			cz := pz + rng.rangeF32(-sc, sc)
			s.addTri(ax, ay, az, bx, by, bz, cx, cy, cz)
		}
	} else {
		// Scene 1: Procedural terrain heightfield mesh + architectural colonnade + hanging rings
		const gridN = 28
		for gz := 0; gz <= gridN; gz++ {
			fz := (float32(gz)/float32(gridN) - 0.5) * 16.0
			for gx := 0; gx <= gridN; gx++ {
				fx := (float32(gx)/float32(gridN) - 0.5) * 16.0
				h := float32(math.Sin(float64(fx*0.65))*math.Cos(float64(fz*0.55)))*1.4 +
					float32(math.Sin(float64((fx+fz)*1.1)))*0.35 - 2.5
				gTerrainHeights[gz][gx] = h
			}
		}
		for gz := 0; gz < gridN; gz++ {
			z0 := (float32(gz)/float32(gridN) - 0.5) * 16.0
			z1 := (float32(gz+1)/float32(gridN) - 0.5) * 16.0
			for gx := 0; gx < gridN; gx++ {
				x0 := (float32(gx)/float32(gridN) - 0.5) * 16.0
				x1 := (float32(gx+1)/float32(gridN) - 0.5) * 16.0
				h00 := gTerrainHeights[gz][gx]
				h10 := gTerrainHeights[gz][gx+1]
				h01 := gTerrainHeights[gz+1][gx]
				h11 := gTerrainHeights[gz+1][gx+1]
				s.addTri(x0, h00, z0, x1, h10, z0, x1, h11, z1)
				s.addTri(x0, h00, z0, x1, h11, z1, x0, h01, z1)
			}
		}

		// Colonnade pillars along perimeter
		for k := 0; k < 6; k++ {
			x := -6.0 + float32(k)*2.4
			s.addBox(x-0.35, -3.0, -5.8, x+0.35, 4.2, -5.1)
			s.addBox(x-0.35, -3.0, 5.1, x+0.35, 4.2, 5.8)
		}

		// Two suspended torus rings & central dome
		s.addTorus(0.0, 2.8, 0.0, 3.0, 0.42, 22, 10)
		s.addUVSphere(0.0, 0.8, 0.0, 1.35, 10, 16)

		// Scattered debris / crystal shards
		for s.NumPrims < 2600 {
			px := rng.rangeF32(-7.0, 7.0)
			py := rng.rangeF32(-1.5, 4.5)
			pz := rng.rangeF32(-7.0, 7.0)
			sc := rng.rangeF32(0.10, 0.45)
			s.addTri(
				px, py+sc, pz,
				px+sc*0.8, py-sc*0.4, pz+sc*0.5,
				px-sc*0.7, py-sc*0.5, pz-sc*0.6,
			)
		}
	}
}
