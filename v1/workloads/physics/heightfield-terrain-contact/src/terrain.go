package main

import "math"

const (
	GridN    = 64
	CellSize = 0.5
	HalfSpan = 0.5 * float64(GridN-1) * CellSize
)

type Vec3 struct {
	X, Y, Z float64
}

func vAdd(a, b Vec3) Vec3 { return Vec3{a.X + b.X, a.Y + b.Y, a.Z + b.Z} }
func vSub(a, b Vec3) Vec3 { return Vec3{a.X - b.X, a.Y - b.Y, a.Z - b.Z} }
func vScale(a Vec3, s float64) Vec3 {
	return Vec3{a.X * s, a.Y * s, a.Z * s}
}
func vDot(a, b Vec3) float64 { return a.X*b.X + a.Y*b.Y + a.Z*b.Z }
func vCross(a, b Vec3) Vec3 {
	return Vec3{
		a.Y*b.Z - a.Z*b.Y,
		a.Z*b.X - a.X*b.Z,
		a.X*b.Y - a.Y*b.X,
	}
}
func vLenSq(a Vec3) float64 { return a.X*a.X + a.Y*a.Y + a.Z*a.Z }
func vNorm(a Vec3) Vec3 {
	l2 := vLenSq(a)
	if l2 < 1e-24 {
		return Vec3{0, 1, 0}
	}
	inv := 1.0 / math.Sqrt(l2)
	return Vec3{a.X * inv, a.Y * inv, a.Z * inv}
}

type Heightfield struct {
	H        [GridN][GridN]float64
	OriginX  float64
	OriginZ  float64
	CellSize float64
}

func (hf *Heightfield) InitPlane(slopeX, slopeZ, baseY float64) {
	hf.OriginX = -HalfSpan
	hf.OriginZ = -HalfSpan
	hf.CellSize = CellSize
	for iz := 0; iz < GridN; iz++ {
		z := hf.OriginZ + float64(iz)*hf.CellSize
		for ix := 0; ix < GridN; ix++ {
			x := hf.OriginX + float64(ix)*hf.CellSize
			hf.H[iz][ix] = baseY + slopeX*x + slopeZ*z
		}
	}
}

func (hf *Heightfield) InitRidge() {
	hf.OriginX = -HalfSpan
	hf.OriginZ = -HalfSpan
	hf.CellSize = CellSize
	for iz := 0; iz < GridN; iz++ {
		z := hf.OriginZ + float64(iz)*hf.CellSize
		for ix := 0; ix < GridN; ix++ {
			x := hf.OriginX + float64(ix)*hf.CellSize
			hf.H[iz][ix] = 1.6 - 0.65*math.Abs(x) - 0.05*z
		}
	}
}

func (hf *Heightfield) InitProceduralTerrain(seed int) {
	hf.OriginX = -HalfSpan
	hf.OriginZ = -HalfSpan
	hf.CellSize = CellSize
	phase := 0.7 * float64(seed)
	for iz := 0; iz < GridN; iz++ {
		z := hf.OriginZ + float64(iz)*hf.CellSize
		for ix := 0; ix < GridN; ix++ {
			x := hf.OriginX + float64(ix)*hf.CellSize
			r := math.Hypot(x-2.0, z+1.5)
			crater := -1.15 * math.Exp(-0.08*r*r)
			ridge := 0.85 * math.Abs(math.Sin(0.23*x+0.14*z+phase))
			undulation := 0.55*math.Sin(0.35*x+phase)*math.Cos(0.28*z) +
				0.22*math.Sin(0.85*x-0.65*z+0.4) +
				0.09*math.Cos(1.7*x+1.3*z)
			bowl := 0.018 * (x*x + z*z)
			hf.H[iz][ix] = ridge + undulation + crater + bowl
		}
	}
}

func (hf *Heightfield) Vertex(ix, iz int) Vec3 {
	if ix < 0 {
		ix = 0
	} else if ix >= GridN {
		ix = GridN - 1
	}
	if iz < 0 {
		iz = 0
	} else if iz >= GridN {
		iz = GridN - 1
	}
	return Vec3{
		X: hf.OriginX + float64(ix)*hf.CellSize,
		Y: hf.H[iz][ix],
		Z: hf.OriginZ + float64(iz)*hf.CellSize,
	}
}

// GetCellTriangles returns the 2 triangles covering cell (ix, iz) with upward (+Y) winding.
func (hf *Heightfield) GetCellTriangles(ix, iz int) (a0, b0, c0, a1, b1, c1 Vec3) {
	v00 := hf.Vertex(ix, iz)
	v10 := hf.Vertex(ix+1, iz)
	v01 := hf.Vertex(ix, iz+1)
	v11 := hf.Vertex(ix+1, iz+1)

	if ((ix + iz) & 1) == 0 {
		// Diagonal from (0,0) to (1,1); CCW viewed from +Y means cross(b-a, c-a).Y > 0
		a0, b0, c0 = v00, v01, v11
		a1, b1, c1 = v00, v11, v10
	} else {
		// Diagonal from (1,0) to (0,1)
		a0, b0, c0 = v00, v01, v10
		a1, b1, c1 = v10, v01, v11
	}
	return
}

// BarycentricXZ computes 2D barycentric weights (u, v, w) of point (px, pz) in triangle (a, b, c).
func BarycentricXZ(px, pz float64, a, b, c Vec3) (u, v, w float64, ok bool) {
	v0x := b.X - a.X
	v0z := b.Z - a.Z
	v1x := c.X - a.X
	v1z := c.Z - a.Z
	v2x := px - a.X
	v2z := pz - a.Z

	denom := v0x*v1z - v1x*v0z
	if math.Abs(denom) < 1e-16 {
		return 0, 0, 0, false
	}
	inv := 1.0 / denom
	v = (v2x*v1z - v1x*v2z) * inv
	w = (v0x*v2z - v2x*v0z) * inv
	u = 1.0 - v - w
	return u, v, w, true
}

// SampleHeightAndNormal evaluates exact barycentric elevation and triangle normal at (x, z).
func (hf *Heightfield) SampleHeightAndNormal(x, z float64) (y float64, n Vec3) {
	fx := (x - hf.OriginX) / hf.CellSize
	fz := (z - hf.OriginZ) / hf.CellSize
	ix := int(math.Floor(fx))
	iz := int(math.Floor(fz))
	if ix < 0 {
		ix = 0
	} else if ix >= GridN-1 {
		ix = GridN - 2
	}
	if iz < 0 {
		iz = 0
	} else if iz >= GridN-1 {
		iz = GridN - 2
	}

	a0, b0, c0, a1, b1, c1 := hf.GetCellTriangles(ix, iz)
	u0, v0, w0, ok0 := BarycentricXZ(x, z, a0, b0, c0)
	if ok0 && u0 >= -1e-9 && v0 >= -1e-9 && w0 >= -1e-9 {
		y = u0*a0.Y + v0*b0.Y + w0*c0.Y
		n = vNorm(vCross(vSub(b0, a0), vSub(c0, a0)))
		if n.Y < 0 {
			n = vScale(n, -1.0)
		}
		return
	}
	u1, v1, w1, ok1 := BarycentricXZ(x, z, a1, b1, c1)
	if ok1 {
		y = u1*a1.Y + v1*b1.Y + w1*c1.Y
		n = vNorm(vCross(vSub(b1, a1), vSub(c1, a1)))
		if n.Y < 0 {
			n = vScale(n, -1.0)
		}
		return
	}
	return a0.Y, Vec3{0, 1, 0}
}
