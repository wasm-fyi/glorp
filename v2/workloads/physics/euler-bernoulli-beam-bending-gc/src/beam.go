package main

import "math"

const (
	MaxNodes    = 32
	DofPerNode  = 4 // [wy, tz, wz, ty]
	MaxDofs     = MaxNodes * DofPerNode
	MaxElements = MaxNodes - 1
)

// BeamSection defines geometric and material properties of a beam segment.
type BeamSection struct {
	YoungModulus float64 // E (Pa)
	Area         float64 // A (m^2)
	Iy           float64 // Second moment of area about local Y (bending in XZ)
	Iz           float64 // Second moment of area about local Z (bending in XY)
	HeightY      float64 // Half-depth c_y for flexural stress (m)
	HeightZ      float64 // Half-depth c_z for flexural stress (m)
	ShearFactorY float64 // Q/(I*b) coefficient ~ 1.5/A for rectangle
	ShearFactorZ float64
	Density      float64 // rho (kg/m^3)
	RollAngle    float64 // Cross-section roll alpha about beam X axis (rad)
}

// BeamElement connects node i and node i+1 with length L and distributed loads.
type BeamElement struct {
	Length float64
	Sec    BeamSection
	Qy0    float64 // Distributed load along global Y at left end (N/m)
	Qy1    float64 // Distributed load along global Y at right end (N/m)
	Qz0    float64 // Distributed load along global Z at left end (N/m)
	Qz1    float64 // Distributed load along global Z at right end (N/m)
}

// ElementMatrices holds the 8x8 element stiffness, consistent mass, and load vector.
type ElementMatrices struct {
	K [8][8]float64
	M [8][8]float64
	F [8]float64
}

// ElementScratch holds reusable temporary matrices so TinyGo makes zero heap allocations.
type ElementScratch struct {
	Ky, My, Kz, Mz [4][4]float64
	KLoc, MLoc     [8][8]float64
	T, Tk, Tm      [8][8]float64
}

// buildPlanarHermite builds the 4x4 Hermite cubic stiffness and mass matrices.
// If negSlope is true, DOFs are [w, -w'] (for [wz, ty]); otherwise [w, w'] (for [wy, tz]).
func buildPlanarHermite(L, EI, rhoA float64, negSlope bool, k4 *[4][4]float64, m4 *[4][4]float64) {
	L2 := L * L
	L3 := L2 * L
	cK := EI / L3
	cM := (rhoA * L) / 420.0
	s := 1.0
	if negSlope {
		s = -1.0
	}

	k4[0] = [4]float64{12.0 * cK, 6.0 * s * L * cK, -12.0 * cK, 6.0 * s * L * cK}
	k4[1] = [4]float64{6.0 * s * L * cK, 4.0 * L2 * cK, -6.0 * s * L * cK, 2.0 * L2 * cK}
	k4[2] = [4]float64{-12.0 * cK, -6.0 * s * L * cK, 12.0 * cK, -6.0 * s * L * cK}
	k4[3] = [4]float64{6.0 * s * L * cK, 2.0 * L2 * cK, -6.0 * s * L * cK, 4.0 * L2 * cK}

	m4[0] = [4]float64{156.0 * cM, 22.0 * s * L * cM, 54.0 * cM, -13.0 * s * L * cM}
	m4[1] = [4]float64{22.0 * s * L * cM, 4.0 * L2 * cM, 13.0 * s * L * cM, -3.0 * L2 * cM}
	m4[2] = [4]float64{54.0 * cM, 13.0 * s * L * cM, 156.0 * cM, -22.0 * s * L * cM}
	m4[3] = [4]float64{-13.0 * s * L * cM, -3.0 * L2 * cM, -22.0 * s * L * cM, 4.0 * L2 * cM}
}

// ComputeElementMatrices computes the 8x8 Hermitian stiffness & mass matrices in global frame.
func ComputeElementMatrices(el *BeamElement, out *ElementMatrices, scr *ElementScratch) {
	L := el.Length
	L2 := L * L
	rhoA := el.Sec.Density * el.Sec.Area

	buildPlanarHermite(L, el.Sec.YoungModulus*el.Sec.Iz, rhoA, false, &scr.Ky, &scr.My)
	buildPlanarHermite(L, el.Sec.YoungModulus*el.Sec.Iy, rhoA, true, &scr.Kz, &scr.Mz)

	// Local 8x8 ordering: node0 [wy, tz, wz, ty], node1 [wy, tz, wz, ty]
	// Map planar indices (0,1,2,3) -> local 8-DOF indices:
	//   XY plane (wy, tz): [0, 1, 4, 5]
	//   XZ plane (wz, ty): [2, 3, 6, 7]
	for i := 0; i < 8; i++ {
		for j := 0; j < 8; j++ {
			scr.KLoc[i][j] = 0.0
			scr.MLoc[i][j] = 0.0
		}
	}
	xyIdx := [4]int{0, 1, 4, 5}
	xzIdx := [4]int{2, 3, 6, 7}

	for a := 0; a < 4; a++ {
		for b := 0; b < 4; b++ {
			ia, ib := xyIdx[a], xyIdx[b]
			scr.KLoc[ia][ib] = scr.Ky[a][b]
			scr.MLoc[ia][ib] = scr.My[a][b]

			ja, jb := xzIdx[a], xzIdx[b]
			scr.KLoc[ja][jb] = scr.Kz[a][b]
			scr.MLoc[ja][jb] = scr.Mz[a][b]
		}
	}

	// Apply cross-section roll angle transformation T (u_local = T * u_global) if non-zero.
	if math.Abs(el.Sec.RollAngle) > 1e-12 {
		c := math.Cos(el.Sec.RollAngle)
		s := math.Sin(el.Sec.RollAngle)
		for i := 0; i < 8; i++ {
			for j := 0; j < 8; j++ {
				scr.T[i][j] = 0.0
			}
		}
		for n := 0; n < 2; n++ {
			off := n * 4
			// wy' = c*wy + s*wz
			scr.T[off+0][off+0] = c
			scr.T[off+0][off+2] = s
			// tz' = c*tz - s*ty
			scr.T[off+1][off+1] = c
			scr.T[off+1][off+3] = -s
			// wz' = -s*wy + c*wz
			scr.T[off+2][off+0] = -s
			scr.T[off+2][off+2] = c
			// ty' = s*tz + c*ty
			scr.T[off+3][off+1] = s
			scr.T[off+3][off+3] = c
		}
		for i := 0; i < 8; i++ {
			for j := 0; j < 8; j++ {
				var sk, sm float64
				for r := 0; r < 8; r++ {
					sk += scr.KLoc[i][r] * scr.T[r][j]
					sm += scr.MLoc[i][r] * scr.T[r][j]
				}
				scr.Tk[i][j] = sk
				scr.Tm[i][j] = sm
			}
		}
		for i := 0; i < 8; i++ {
			for j := 0; j < 8; j++ {
				var sk, sm float64
				for r := 0; r < 8; r++ {
					sk += scr.T[r][i] * scr.Tk[r][j]
					sm += scr.T[r][i] * scr.Tm[r][j]
				}
				out.K[i][j] = sk
				out.M[i][j] = sm
			}
		}
	} else {
		out.K = scr.KLoc
		out.M = scr.MLoc
	}

	// Consistent nodal load vector for linearly varying distributed loads in global Y and Z:
	//   [wy0, tz0, wy1, tz1] = L/60 * [21*q0+9*q1, (3*q0+2*q1)*L, 9*q0+21*q1, -(2*q0+3*q1)*L]
	//   For [wz0, ty0, wz1, ty1], ty = -dwz/dx negates the moment entries!
	cL := L / 60.0
	out.F[0] = cL * (21.0*el.Qy0 + 9.0*el.Qy1)
	out.F[1] = cL * (3.0*el.Qy0 + 2.0*el.Qy1) * L
	out.F[4] = cL * (9.0*el.Qy0 + 21.0*el.Qy1)
	out.F[5] = -cL * (2.0*el.Qy0 + 3.0*el.Qy1) * L

	out.F[2] = cL * (21.0*el.Qz0 + 9.0*el.Qz1)
	out.F[3] = -cL * (3.0*el.Qz0 + 2.0*el.Qz1) * L
	out.F[6] = cL * (9.0*el.Qz0 + 21.0*el.Qz1)
	out.F[7] = cL * (2.0*el.Qz0 + 3.0*el.Qz1) * L
	_ = L2
}

// EvalHermiteDeflection evaluates transverse displacement and derivatives at xi in [0, 1].
func EvalHermiteDeflection(w0, theta0, w1, theta1, L, xi float64, negSlope bool) (w, dw, d2w, d3w float64) {
	t0 := theta0
	t1 := theta1
	if negSlope {
		t0 = -t0
		t1 = -t1
	}
	xi2 := xi * xi
	xi3 := xi2 * xi

	n1 := 1.0 - 3.0*xi2 + 2.0*xi3
	n2 := L * (xi - 2.0*xi2 + xi3)
	n3 := 3.0*xi2 - 2.0*xi3
	n4 := L * (-xi2 + xi3)
	w = n1*w0 + n2*t0 + n3*w1 + n4*t1

	dn1 := (-6.0*xi + 6.0*xi2) / L
	dn2 := 1.0 - 4.0*xi + 3.0*xi2
	dn3 := (6.0*xi - 6.0*xi2) / L
	dn4 := -2.0*xi + 3.0*xi2
	dw = dn1*w0 + dn2*t0 + dn3*w1 + dn4*t1

	invL2 := 1.0 / (L * L)
	d2n1 := (-6.0 + 12.0*xi) * invL2
	d2n2 := (-4.0 + 6.0*xi) / L
	d2n3 := (6.0 - 12.0*xi) * invL2
	d2n4 := (-2.0 + 6.0*xi) / L
	d2w = d2n1*w0 + d2n2*t0 + d2n3*w1 + d2n4*t1

	invL3 := invL2 / L
	d3n1 := 12.0 * invL3
	d3n2 := 6.0 * invL2
	d3n3 := -12.0 * invL3
	d3n4 := 6.0 * invL2
	d3w = d3n1*w0 + d3n2*t0 + d3n3*w1 + d3n4*t1
	return
}
