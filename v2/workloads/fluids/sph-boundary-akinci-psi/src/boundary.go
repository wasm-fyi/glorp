package main

import "math"

// Triangle represents a rigid boundary mesh face.
type Triangle struct {
	A, B, C Vec3
	BodyID  int32 // 0 = static tank, 1 = moving rigid paddle
}

const (
	MaxBoundaryParticles = 640
	MaxTriangles         = 48
)

// BoundaryParticle stores a volume-sampled boundary particle with Akinci psi weight.
type BoundaryParticle struct {
	LocalPos Vec3
	WorldPos Vec3
	Vel      Vec3
	Psi      float64 // rho_0 * V_b = rho_0 / sum_k W(x_b - x_k)
	Force    Vec3
	BodyID   int32
}

// RigidBody represents a moving triangle-mesh obstacle coupled to the SPH fluid.
type RigidBody struct {
	CenterOfMass Vec3
	Vel          Vec3
	Omega        Vec3
	AngleZ       float64
	Mass         float64
	InertiaZ     float64
	AccumForce   Vec3
	AccumTorque  Vec3
}

// BoundarySystem manages static + dynamic triangle-sampled Akinci psi boundaries.
type BoundarySystem struct {
	Tris      [MaxTriangles]Triangle
	NumTris   int32
	Parts     [MaxBoundaryParticles]BoundaryParticle
	NumStatic int32
	NumTotal  int32
	Body      RigidBody
}

func (bs *BoundarySystem) AddQuad(p0, p1, p2, p3 Vec3, bodyID int32) {
	if bs.NumTris+2 > MaxTriangles {
		return
	}
	bs.Tris[bs.NumTris] = Triangle{A: p0, B: p1, C: p2, BodyID: bodyID}
	bs.NumTris++
	bs.Tris[bs.NumTris] = Triangle{A: p0, B: p2, C: p3, BodyID: bodyID}
	bs.NumTris++
}

// SampleTriangles populates boundary particles uniformly over each triangle face.
func (bs *BoundarySystem) SampleTriangles(spacing float64) {
	bs.NumStatic = 0
	bs.NumTotal = 0

	// Pass 1: static tank triangles (BodyID == 0), Pass 2: dynamic paddle triangles (BodyID == 1)
	for pass := int32(0); pass < 2; pass++ {
		for t := int32(0); t < bs.NumTris; t++ {
			tri := bs.Tris[t]
			if tri.BodyID != pass {
				continue
			}
			e1 := tri.B.Sub(tri.A)
			e2 := tri.C.Sub(tri.A)
			n1 := int32(math.Ceil(e1.Len() / spacing))
			n2 := int32(math.Ceil(e2.Len() / spacing))
			if n1 < 1 {
				n1 = 1
			}
			if n2 < 1 {
				n2 = 1
			}
			n := n1
			if n2 > n {
				n = n2
			}
			if n > 10 {
				n = 10
			}
			for i := int32(0); i < n; i++ {
				for j := int32(0); j < n-i; j++ {
					if bs.NumTotal >= MaxBoundaryParticles {
						break
					}
					u := (float64(i) + 0.33) / float64(n)
					v := (float64(j) + 0.33) / float64(n)
					if u+v > 0.98 {
						continue
					}
					wp := tri.A.Add(e1.Scale(u)).Add(e2.Scale(v))
					lp := wp
					if pass == 1 {
						lp = wp.Sub(bs.Body.CenterOfMass)
					}
					bs.Parts[bs.NumTotal] = BoundaryParticle{
						LocalPos: lp,
						WorldPos: wp,
						BodyID:   pass,
					}
					bs.NumTotal++
				}
			}
		}
		if pass == 0 {
			bs.NumStatic = bs.NumTotal
		}
	}
}

// ComputeAkinciPsi computes the Akinci volume-weighted psi_b = rho_0 / sum_k W(x_b - x_k)
// separately for static and dynamic boundary domains so overlapping edges never leak or blow up.
func (bs *BoundarySystem) ComputeAkinciPsi(params *SPHParams, hash *SpatialHash, bPos []Vec3) {
	for i := int32(0); i < bs.NumTotal; i++ {
		bPos[i] = bs.Parts[i].WorldPos
	}
	hash.Reset(Vec3{-0.15, -0.15, -0.15}, params.H)
	hash.Build(bPos, bs.NumTotal)

	h2 := params.H * params.H
	for i := int32(0); i < bs.NumTotal; i++ {
		pi := bs.Parts[i].WorldPos
		bodyI := bs.Parts[i].BodyID
		cx, cy, cz := hash.CellCoords(pi)
		delta := 0.0

		for dz := int32(-1); dz <= 1; dz++ {
			nz := cz + dz
			if nz < 0 || nz >= GridDimZ {
				continue
			}
			for dy := int32(-1); dy <= 1; dy++ {
				ny := cy + dy
				if ny < 0 || ny >= GridDimY {
					continue
				}
				for dx := int32(-1); dx <= 1; dx++ {
					nx := cx + dx
					if nx < 0 || nx >= GridDimX {
						continue
					}
					cid := CellIndex(nx, ny, nz)
					start := hash.CellStart[cid]
					end := hash.CellEnd[cid]
					for s := start; s < end; s++ {
						j := hash.SortedID[s]
						if bs.Parts[j].BodyID != bodyI {
							continue
						}
						diff := pi.Sub(bPos[j])
						r2 := diff.LenSq()
						if r2 < h2 {
							delta += params.CubicSplineW(math.Sqrt(r2))
						}
					}
				}
			}
		}

		if delta < params.CubicSplineW(0)*0.25 {
			delta = params.CubicSplineW(0) * 0.25
		}
		bs.Parts[i].Psi = params.RestDens / delta
	}
}

// UpdateDynamicBody advances the oscillating/coupled rigid paddle and updates world positions + velocities.
func (bs *BoundarySystem) UpdateDynamicBody(t, dt float64) {
	// Driven harmonic wave-maker oscillation + hydrodynamic reaction damping
	targetOmega := 1.8 * math.Cos(4.5*t)
	// Couple fluid torque into angular acceleration with restoring spring to wave-maker angle
	springTorque := -18.0*(bs.Body.AngleZ-0.25*math.Sin(4.5*t)) - 2.2*(bs.Body.Omega.Z-targetOmega)
	alphaZ := (bs.Body.AccumTorque.Z + springTorque) / bs.Body.InertiaZ
	bs.Body.Omega.Z += alphaZ * dt
	bs.Body.AngleZ += bs.Body.Omega.Z * dt

	// Horizontal surge coupled with fluid pressure impulse
	springFx := -28.0*(bs.Body.CenterOfMass.X-0.38-0.06*math.Sin(3.2*t)) - 4.0*bs.Body.Vel.X
	ax := (bs.Body.AccumForce.X + springFx) / bs.Body.Mass
	bs.Body.Vel.X += ax * dt
	bs.Body.CenterOfMass.X += bs.Body.Vel.X * dt

	c := math.Cos(bs.Body.AngleZ)
	s := math.Sin(bs.Body.AngleZ)

	for i := bs.NumStatic; i < bs.NumTotal; i++ {
		lp := bs.Parts[i].LocalPos
		rx := c*lp.X - s*lp.Y
		ry := s*lp.X + c*lp.Y
		r := Vec3{rx, ry, lp.Z}
		bs.Parts[i].WorldPos = bs.Body.CenterOfMass.Add(r)
		bs.Parts[i].Vel = bs.Body.Vel.Add(bs.Body.Omega.Cross(r))
	}
}
