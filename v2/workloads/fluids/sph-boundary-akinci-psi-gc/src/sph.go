package main

import "math"

const MaxFluidParticles = 384

type FluidParticle struct {
	Pos     Vec3
	Vel     Vec3
	Force   Vec3
	Density float64
	Press   float64
}

type SimState struct {
	Params     SPHParams
	Fluid      [MaxFluidParticles]FluidParticle
	NumFluid   int32
	Boundary   BoundarySystem
	FluidHash  SpatialHash
	BoundHash  SpatialHash
	FluidPos   [MaxFluidParticles]Vec3
	BoundPos   [MaxBoundaryParticles]Vec3
	SimTime    float64
	LeakCount  uint32
	TotalSteps int32
}

var gSim SimState

func (s *SimState) InitScene() {
	spacing := 0.045
	s.Params = NewSPHParams(spacing)
	s.NumFluid = 0
	s.SimTime = 0
	s.LeakCount = 0
	s.TotalSteps = 0

	// Build closed-bottom open-top rigid tank from triangle pairs: [0, 0.54] x [0, 0.45] x [0, 0.27]
	s.Boundary = BoundarySystem{}
	x0, x1 := 0.0, 0.54
	y0, y1 := 0.0, 0.42
	z0, z1 := 0.0, 0.27

	// Bottom floor (y = y0)
	s.Boundary.AddQuad(Vec3{x0, y0, z0}, Vec3{x1, y0, z0}, Vec3{x1, y0, z1}, Vec3{x0, y0, z1}, 0)
	// Left wall (x = x0)
	s.Boundary.AddQuad(Vec3{x0, y0, z0}, Vec3{x0, y0, z1}, Vec3{x0, y1, z1}, Vec3{x0, y1, z0}, 0)
	// Right wall (x = x1)
	s.Boundary.AddQuad(Vec3{x1, y0, z0}, Vec3{x1, y1, z0}, Vec3{x1, y1, z1}, Vec3{x1, y0, z1}, 0)
	// Front & back walls
	s.Boundary.AddQuad(Vec3{x0, y0, z0}, Vec3{x0, y1, z0}, Vec3{x1, y1, z0}, Vec3{x1, y0, z0}, 0)
	s.Boundary.AddQuad(Vec3{x0, y0, z1}, Vec3{x1, y0, z1}, Vec3{x1, y1, z1}, Vec3{x0, y1, z1}, 0)

	// Moving rigid wedge/paddle mesh (BodyID = 1)
	s.Boundary.Body = RigidBody{
		CenterOfMass: Vec3{0.38, 0.16, 0.135},
		Mass:         2.5,
		InertiaZ:     0.08,
	}
	px0, px1 := 0.36, 0.40
	py0, py1 := 0.05, 0.27
	pz0, pz1 := 0.04, 0.23
	s.Boundary.AddQuad(Vec3{px0, py0, pz0}, Vec3{px0, py0, pz1}, Vec3{px0, py1, pz1}, Vec3{px0, py1, pz0}, 1)
	s.Boundary.AddQuad(Vec3{px1, py0, pz0}, Vec3{px1, py1, pz0}, Vec3{px1, py1, pz1}, Vec3{px1, py0, pz1}, 1)

	s.Boundary.SampleTriangles(spacing * 0.88)
	s.Boundary.ComputeAkinciPsi(&s.Params, &s.BoundHash, s.BoundPos[:])

	// Dam-break fluid block on the left side of the tank: 6 x 8 x 5 = 240 particles
	for iy := 0; iy < 8; iy++ {
		for ix := 0; ix < 6; ix++ {
			for iz := 0; iz < 5; iz++ {
				if s.NumFluid >= MaxFluidParticles {
					break
				}
				px := 0.045 + float64(ix)*spacing
				py := 0.045 + float64(iy)*spacing
				pz := 0.045 + float64(iz)*spacing
				s.Fluid[s.NumFluid] = FluidParticle{
					Pos:     Vec3{px, py, pz},
					Density: s.Params.RestDens,
				}
				s.NumFluid++
			}
		}
	}
}

func (s *SimState) Step() {
	p := &s.Params
	origin := Vec3{-0.15, -0.15, -0.15}

	// 1. Build spatial hashes for fluid and updated boundary particles
	for i := int32(0); i < s.NumFluid; i++ {
		s.FluidPos[i] = s.Fluid[i].Pos
	}
	s.FluidHash.Reset(origin, p.H)
	s.FluidHash.Build(s.FluidPos[:], s.NumFluid)

	for i := int32(0); i < s.Boundary.NumTotal; i++ {
		s.BoundPos[i] = s.Boundary.Parts[i].WorldPos
		s.Boundary.Parts[i].Force = Vec3{}
	}
	s.BoundHash.Reset(origin, p.H)
	s.BoundHash.Build(s.BoundPos[:], s.Boundary.NumTotal)

	h2 := p.H * p.H

	// 2. Akinci density & Tait EOS pressure evaluation
	for i := int32(0); i < s.NumFluid; i++ {
		pi := s.Fluid[i].Pos
		cx, cy, cz := s.FluidHash.CellCoords(pi)
		rho := 0.0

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

					// Fluid neighbors
					for k := s.FluidHash.CellStart[cid]; k < s.FluidHash.CellEnd[cid]; k++ {
						j := s.FluidHash.SortedID[k]
						diff := pi.Sub(s.FluidPos[j])
						r2 := diff.LenSq()
						if r2 < h2 {
							rho += p.Mass * p.CubicSplineW(math.Sqrt(r2))
						}
					}

					// Boundary neighbors weighted by Akinci psi_b
					for k := s.BoundHash.CellStart[cid]; k < s.BoundHash.CellEnd[cid]; k++ {
						b := s.BoundHash.SortedID[k]
						diff := pi.Sub(s.BoundPos[b])
						r2 := diff.LenSq()
						if r2 < h2 {
							rho += s.Boundary.Parts[b].Psi * p.CubicSplineW(math.Sqrt(r2))
						}
					}
				}
			}
		}

		if rho < p.RestDens*0.5 {
			rho = p.RestDens * 0.5
		}
		s.Fluid[i].Density = rho
		ratio := rho / p.RestDens
		r2 := ratio * ratio
		r7 := r2 * r2 * r2 * ratio
		press := p.StiffnessB * (r7 - 1.0)
		if press < 0.0 {
			press = 0.0
		}
		s.Fluid[i].Press = press
	}

	// 3. Pressure + viscosity forces (fluid-fluid and Akinci fluid-boundary coupling)
	s.Boundary.Body.AccumForce = Vec3{}
	s.Boundary.Body.AccumTorque = Vec3{}
	cs := 22.0

	for i := int32(0); i < s.NumFluid; i++ {
		pi := s.Fluid[i].Pos
		vi := s.Fluid[i].Vel
		rhoi := s.Fluid[i].Density
		pressOverRho2_i := s.Fluid[i].Press / (rhoi * rhoi)
		fTotal := p.Gravity.Scale(p.Mass)

		cx, cy, cz := s.FluidHash.CellCoords(pi)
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

					// Fluid-fluid interactions
					for k := s.FluidHash.CellStart[cid]; k < s.FluidHash.CellEnd[cid]; k++ {
						j := s.FluidHash.SortedID[k]
						if j == i {
							continue
						}
						xij := pi.Sub(s.FluidPos[j])
						r2 := xij.LenSq()
						if r2 >= h2 || r2 <= 1e-24 {
							continue
						}
						gradW := p.CubicSplineGradW(xij)
						rhoj := s.Fluid[j].Density
						pressTerm := pressOverRho2_i + s.Fluid[j].Press/(rhoj*rhoj)
						fTotal = fTotal.Sub(gradW.Scale(p.Mass * p.Mass * pressTerm))

						vij := vi.Sub(s.Fluid[j].Vel)
						vx := vij.Dot(xij)
						if vx < 0 {
							mu := p.H * vx / (r2 + 0.01*h2)
							rhoAvg := 0.5 * (rhoi + rhoj)
							piVisc := (-p.Viscosity * cs * mu) / rhoAvg
							fTotal = fTotal.Sub(gradW.Scale(p.Mass * p.Mass * piVisc))
						}
					}

					// Fluid-boundary Akinci coupling: F_{i<-b} = -m_i * psi_b * (2 * p_i / rho_i^2) * gradW
					for k := s.BoundHash.CellStart[cid]; k < s.BoundHash.CellEnd[cid]; k++ {
						b := s.BoundHash.SortedID[k]
						xib := pi.Sub(s.BoundPos[b])
						r2 := xib.LenSq()
						if r2 >= h2 || r2 <= 1e-24 {
							continue
						}
						gradW := p.CubicSplineGradW(xib)
						psiB := s.Boundary.Parts[b].Psi
						// Symmetrized Akinci pressure clamping at boundary (mirrored p_i)
						fPress := gradW.Scale(-p.Mass * psiB * (2.0 * pressOverRho2_i))

						vib := vi.Sub(s.Boundary.Parts[b].Vel)
						vx := vib.Dot(xib)
						fVisc := Vec3{}
						if vx < 0 {
							mu := p.H * vx / (r2 + 0.01*h2)
							piVisc := (-p.BoundaryNu * cs * mu) / rhoi
							fVisc = gradW.Scale(-p.Mass * psiB * piVisc)
						}

						fCouple := fPress.Add(fVisc)
						fTotal = fTotal.Add(fCouple)

						// Newton's 3rd law reaction on dynamic rigid body
						if s.Boundary.Parts[b].BodyID == 1 {
							fReact := fCouple.Scale(-1.0)
							s.Boundary.Body.AccumForce = s.Boundary.Body.AccumForce.Add(fReact)
							rArm := s.BoundPos[b].Sub(s.Boundary.Body.CenterOfMass)
							s.Boundary.Body.AccumTorque = s.Boundary.Body.AccumTorque.Add(rArm.Cross(fReact))
						}
					}
				}
			}
		}
		s.Fluid[i].Force = fTotal
	}

	// 4. Symplectic Euler integration + leak detection
	invMass := 1.0 / p.Mass
	for i := int32(0); i < s.NumFluid; i++ {
		acc := s.Fluid[i].Force.Scale(invMass)
		s.Fluid[i].Vel = s.Fluid[i].Vel.Add(acc.Scale(p.Dt))
		s.Fluid[i].Pos = s.Fluid[i].Pos.Add(s.Fluid[i].Vel.Scale(p.Dt))

		pos := s.Fluid[i].Pos
		if pos.X < -0.02 || pos.X > 0.56 || pos.Y < -0.02 || pos.Z < -0.02 || pos.Z > 0.29 {
			s.LeakCount++
		}
	}

	// 5. Advance dynamic rigid body & recompute dynamic boundary world positions
	s.SimTime += p.Dt
	s.Boundary.UpdateDynamicBody(s.SimTime, p.Dt)
	s.TotalSteps++
}
