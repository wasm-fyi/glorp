package main

import "math"

type Vec3 struct {
	X, Y, Z float64
}

func (a Vec3) Add(b Vec3) Vec3      { return Vec3{a.X + b.X, a.Y + b.Y, a.Z + b.Z} }
func (a Vec3) Sub(b Vec3) Vec3      { return Vec3{a.X - b.X, a.Y - b.Y, a.Z - b.Z} }
func (a Vec3) Scale(s float64) Vec3 { return Vec3{a.X * s, a.Y * s, a.Z * s} }
func (a Vec3) Dot(b Vec3) float64   { return a.X*b.X + a.Y*b.Y + a.Z*b.Z }
func (a Vec3) Cross(b Vec3) Vec3 {
	return Vec3{
		a.Y*b.Z - a.Z*b.Y,
		a.Z*b.X - a.X*b.Z,
		a.X*b.Y - a.Y*b.X,
	}
}
func (a Vec3) LenSq() float64 { return a.X*a.X + a.Y*a.Y + a.Z*a.Z }
func (a Vec3) Len() float64 {
	l2 := a.LenSq()
	if l2 <= 0 {
		return 0
	}
	return math.Sqrt(l2)
}

// SPHParams holds physical constants and precomputed cubic-spline normalization factors.
type SPHParams struct {
	H          float64 // Smoothing radius
	InvH       float64
	Sigma3D    float64 // 8 / (pi * h^3) for Monaghan cubic spline
	GradNorm   float64 // -48 / (pi * h^4)
	RestDens   float64 // rho_0
	Mass       float64 // fluid particle mass
	StiffnessB float64 // Tait EOS stiffness B
	Gamma      float64 // Tait exponent (7)
	Viscosity  float64 // XSPH / artificial viscosity alpha
	BoundaryNu float64 // Boundary friction coefficient
	Dt         float64
	Gravity    Vec3
}

func NewSPHParams(spacing float64) SPHParams {
	h := spacing * 2.0
	rho0 := 1000.0
	vol := spacing * spacing * spacing
	mass := rho0 * vol
	c0 := 22.0 // numerical speed of sound
	b := rho0 * c0 * c0 / 7.0
	invH := 1.0 / h
	invPiH3 := 1.0 / (math.Pi * h * h * h)
	return SPHParams{
		H:          h,
		InvH:       invH,
		Sigma3D:    8.0 * invPiH3,
		GradNorm:   -48.0 * invPiH3 * invH,
		RestDens:   rho0,
		Mass:       mass,
		StiffnessB: b,
		Gamma:      7.0,
		Viscosity:  0.08,
		BoundaryNu: 0.04,
		Dt:         0.0018,
		Gravity:    Vec3{0, -9.81, 0},
	}
}

// CubicSplineW evaluates the Monaghan 3D cubic spline kernel W(r, h) with support [0, h].
func (p *SPHParams) CubicSplineW(r float64) float64 {
	q := r * p.InvH
	if q >= 1.0 {
		return 0.0
	}
	if q <= 0.5 {
		q2 := q * q
		return p.Sigma3D * (1.0 - 6.0*q2 + 6.0*q2*q)
	}
	t := 1.0 - q
	return p.Sigma3D * 2.0 * t * t * t
}

// CubicSplineGradW returns grad_i W(x_i - x_j, h).
func (p *SPHParams) CubicSplineGradW(diff Vec3) Vec3 {
	r2 := diff.LenSq()
	if r2 <= 1e-24 || r2 >= p.H*p.H {
		return Vec3{}
	}
	r := math.Sqrt(r2)
	q := r * p.InvH
	var dWdr float64
	if q <= 0.5 {
		dWdr = p.GradNorm * q * (3.0*q - 2.0) / r
	} else {
		t := 1.0 - q
		dWdr = -p.GradNorm * t * t / r
	}
	return diff.Scale(dWdr)
}

const (
	GridDimX    = 16
	GridDimY    = 16
	GridDimZ    = 16
	TotalCells  = GridDimX * GridDimY * GridDimZ
	MaxAllParts = 1024
)

// SpatialHash accelerates O(N) neighbor queries on uniform cell spacing h.
type SpatialHash struct {
	CellStart [TotalCells]int32
	CellCount [TotalCells]int32
	CellEnd   [TotalCells]int32
	SortedID  [MaxAllParts]int32
	PartCell  [MaxAllParts]int32
	Origin    Vec3
	InvCell   float64
}

func (sh *SpatialHash) Reset(origin Vec3, cellSize float64) {
	sh.Origin = origin
	sh.InvCell = 1.0 / cellSize
	for i := 0; i < TotalCells; i++ {
		sh.CellCount[i] = 0
		sh.CellStart[i] = 0
		sh.CellEnd[i] = 0
	}
}

func (sh *SpatialHash) CellCoords(pos Vec3) (int32, int32, int32) {
	cx := int32(math.Floor((pos.X - sh.Origin.X) * sh.InvCell))
	cy := int32(math.Floor((pos.Y - sh.Origin.Y) * sh.InvCell))
	cz := int32(math.Floor((pos.Z - sh.Origin.Z) * sh.InvCell))
	if cx < 0 {
		cx = 0
	} else if cx >= GridDimX {
		cx = GridDimX - 1
	}
	if cy < 0 {
		cy = 0
	} else if cy >= GridDimY {
		cy = GridDimY - 1
	}
	if cz < 0 {
		cz = 0
	} else if cz >= GridDimZ {
		cz = GridDimZ - 1
	}
	return cx, cy, cz
}

func CellIndex(cx, cy, cz int32) int32 {
	return (cz*GridDimY+cy)*GridDimX + cx
}

func (sh *SpatialHash) Build(positions []Vec3, count int32) {
	for i := int32(0); i < count; i++ {
		cx, cy, cz := sh.CellCoords(positions[i])
		cid := CellIndex(cx, cy, cz)
		sh.PartCell[i] = cid
		sh.CellCount[cid]++
	}
	offset := int32(0)
	for c := 0; c < TotalCells; c++ {
		sh.CellStart[c] = offset
		sh.CellEnd[c] = offset
		offset += sh.CellCount[c]
	}
	for i := int32(0); i < count; i++ {
		cid := sh.PartCell[i]
		slot := sh.CellEnd[cid]
		sh.SortedID[slot] = i
		sh.CellEnd[cid] = slot + 1
	}
}
