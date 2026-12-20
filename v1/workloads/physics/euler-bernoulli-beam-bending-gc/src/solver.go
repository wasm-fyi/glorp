package main

import "math"

// BeamModel holds a multi-span 4-DOF-per-node structural beam FEA problem
// in fixed static arrays (zero heap allocation, 100% idempotent).
type BeamModel struct {
	NumNodes    int
	Elements    [MaxElements]BeamElement
	ElemMats    [MaxElements]ElementMatrices
	PointLoads  [MaxDofs]float64
	SpringK     [MaxDofs]float64
	Fixed       [MaxDofs]bool
	FixedVal    [MaxDofs]float64
	K           [MaxDofs][MaxDofs]float64
	M           [MaxDofs][MaxDofs]float64
	KRaw        [MaxDofs][MaxDofs]float64
	F           [MaxDofs]float64
	U           [MaxDofs]float64
	LU          [MaxDofs][MaxDofs]float64
	Piv         [MaxDofs]int
	TmpB        [MaxDofs]float64
	TmpVec      [MaxDofs]float64
	TmpRhs      [MaxDofs]float64
	TmpNext     [MaxDofs]float64
	Scr         ElementScratch
	MaxDeflY    float64
	MaxDeflZ    float64
	MaxMoment   float64
	MaxShear    float64
	MaxFlexStr  float64
	MaxShearStr float64
	FundOmega1  float64
}

func (m *BeamModel) Reset(numNodes int) {
	*m = BeamModel{}
	m.NumNodes = numNodes
}

func (m *BeamModel) FixClamp(node int) {
	base := node * DofPerNode
	for d := 0; d < DofPerNode; d++ {
		m.Fixed[base+d] = true
		m.FixedVal[base+d] = 0.0
	}
}

func (m *BeamModel) FixPin(node int) {
	base := node * DofPerNode
	m.Fixed[base+0] = true // wy = 0
	m.Fixed[base+2] = true // wz = 0
}

// AssembleAndSolve assembles global K, M, F, applies Dirichlet BCs, solves K*u = F,
// post-processes moments/shears/stresses, and computes fundamental frequency omega1.
func (m *BeamModel) AssembleAndSolve() bool {
	ne := m.NumNodes - 1
	nd := m.NumNodes * DofPerNode

	for e := 0; e < ne; e++ {
		ComputeElementMatrices(&m.Elements[e], &m.ElemMats[e], &m.Scr)
		off := e * DofPerNode
		for i := 0; i < 8; i++ {
			m.F[off+i] += m.ElemMats[e].F[i]
			for j := 0; j < 8; j++ {
				m.K[off+i][off+j] += m.ElemMats[e].K[i][j]
				m.M[off+i][off+j] += m.ElemMats[e].M[i][j]
			}
		}
	}

	for i := 0; i < nd; i++ {
		m.F[i] += m.PointLoads[i]
		m.K[i][i] += m.SpringK[i]
		for j := 0; j < nd; j++ {
			m.KRaw[i][j] = m.K[i][j]
		}
	}

	// Apply Dirichlet boundary conditions symmetrically
	for i := 0; i < nd; i++ {
		if m.Fixed[i] {
			val := m.FixedVal[i]
			for r := 0; r < nd; r++ {
				if r != i && !m.Fixed[r] {
					m.F[r] -= m.K[r][i] * val
				}
				m.K[r][i] = 0.0
				m.K[i][r] = 0.0
				m.M[r][i] = 0.0
				m.M[i][r] = 0.0
			}
			m.K[i][i] = 1.0
			m.M[i][i] = 0.0
			m.F[i] = val
		}
	}

	// Factorize K with partial pivoting into m.LU
	if !m.factorizeLU(nd) {
		return false
	}
	m.solveLU(nd, &m.F, &m.U)

	// Post-process internal bending moments, shear forces, deflections, and stresses
	m.postProcess(ne)

	// Compute fundamental natural frequency omega1 via inverse iteration on K * x = lambda * M * x
	m.FundOmega1 = m.computeFundamentalFreq(nd)
	return true
}

func (m *BeamModel) factorizeLU(n int) bool {
	for i := 0; i < n; i++ {
		m.Piv[i] = i
		for j := 0; j < n; j++ {
			m.LU[i][j] = m.K[i][j]
		}
	}
	for k := 0; k < n; k++ {
		pivRow := k
		maxAbs := math.Abs(m.LU[k][k])
		for r := k + 1; r < n; r++ {
			v := math.Abs(m.LU[r][k])
			if v > maxAbs {
				maxAbs = v
				pivRow = r
			}
		}
		if maxAbs < 1e-18 {
			return false
		}
		if pivRow != k {
			for j := 0; j < n; j++ {
				m.LU[k][j], m.LU[pivRow][j] = m.LU[pivRow][j], m.LU[k][j]
			}
			m.Piv[k], m.Piv[pivRow] = m.Piv[pivRow], m.Piv[k]
		}
		diag := m.LU[k][k]
		for i := k + 1; i < n; i++ {
			factor := m.LU[i][k] / diag
			m.LU[i][k] = factor
			for j := k + 1; j < n; j++ {
				m.LU[i][j] -= factor * m.LU[k][j]
			}
		}
	}
	return true
}

func (m *BeamModel) solveLU(n int, rhs *[MaxDofs]float64, out *[MaxDofs]float64) {
	for i := 0; i < n; i++ {
		m.TmpB[i] = rhs[m.Piv[i]]
	}
	for i := 0; i < n; i++ {
		sum := m.TmpB[i]
		for j := 0; j < i; j++ {
			sum -= m.LU[i][j] * m.TmpB[j]
		}
		m.TmpB[i] = sum
	}
	for i := n - 1; i >= 0; i-- {
		sum := m.TmpB[i]
		for j := i + 1; j < n; j++ {
			sum -= m.LU[i][j] * out[j]
		}
		out[i] = sum / m.LU[i][i]
	}
}

func (m *BeamModel) postProcess(ne int) {
	for e := 0; e < ne; e++ {
		el := &m.Elements[e]
		off := e * DofPerNode
		L := el.Length
		wy0, tz0 := m.U[off+0], m.U[off+1]
		wz0, ty0 := m.U[off+2], m.U[off+3]
		wy1, tz1 := m.U[off+4], m.U[off+5]
		wz1, ty1 := m.U[off+6], m.U[off+7]

		// Exact nodal equilibrium forces f_int = K_e * u_e - F_dist
		var fInt [8]float64
		for i := 0; i < 8; i++ {
			sum := -m.ElemMats[e].F[i]
			for j := 0; j < 8; j++ {
				sum += m.ElemMats[e].K[i][j] * m.U[off+j]
			}
			fInt[i] = sum
		}

		vy0 := fInt[0]
		mz0 := -fInt[1]
		vz0 := fInt[2]
		my0 := fInt[3]

		c := math.Cos(el.Sec.RollAngle)
		s := math.Sin(el.Sec.RollAngle)

		// Sample 5 interior/endpoint stations per element using exact Hermite deflections
		// and exact equilibrium shear/moment integration for distributed loads.
		for st := 0; st <= 4; st++ {
			xi := float64(st) * 0.25
			x := xi * L
			wy, _, _, _ := EvalHermiteDeflection(wy0, tz0, wy1, tz1, L, xi, false)
			wz, _, _, _ := EvalHermiteDeflection(wz0, ty0, wz1, ty1, L, xi, true)

			if math.Abs(wy) > m.MaxDeflY {
				m.MaxDeflY = math.Abs(wy)
			}
			if math.Abs(wz) > m.MaxDeflZ {
				m.MaxDeflZ = math.Abs(wz)
			}

			dqY := el.Qy1 - el.Qy0
			dqZ := el.Qz1 - el.Qz0
			vyG := vy0 + el.Qy0*x + 0.5*dqY*x*xi
			vzG := vz0 + el.Qz0*x + 0.5*dqZ*x*xi
			mzG := mz0 + vy0*x + 0.5*el.Qy0*x*x + (dqY*x*x*xi)/6.0
			myG := my0 + vz0*x + 0.5*el.Qz0*x*x + (dqZ*x*x*xi)/6.0

			// Rotate moments/shears into principal section axes
			mzP := c*mzG - s*myG
			myP := s*mzG + c*myG
			vyP := c*vyG + s*vzG
			vzP := -s*vyG + c*vzG

			mMag := math.Hypot(mzP, myP)
			vMag := math.Hypot(vyP, vzP)
			if mMag > m.MaxMoment {
				m.MaxMoment = mMag
			}
			if vMag > m.MaxShear {
				m.MaxShear = vMag
			}

			flexStr := math.Abs(mzP)*el.Sec.HeightY/el.Sec.Iz + math.Abs(myP)*el.Sec.HeightZ/el.Sec.Iy
			shearStr := math.Abs(vyP)*el.Sec.ShearFactorY + math.Abs(vzP)*el.Sec.ShearFactorZ
			if flexStr > m.MaxFlexStr {
				m.MaxFlexStr = flexStr
			}
			if shearStr > m.MaxShearStr {
				m.MaxShearStr = shearStr
			}
		}

		vNode1 := math.Hypot(fInt[4], fInt[6])
		mNode1 := math.Hypot(fInt[5], fInt[7])
		if vNode1 > m.MaxShear {
			m.MaxShear = vNode1
		}
		if mNode1 > m.MaxMoment {
			m.MaxMoment = mNode1
		}
	}
}

func (m *BeamModel) computeFundamentalFreq(nd int) float64 {
	for i := 0; i < nd; i++ {
		if !m.Fixed[i] {
			m.TmpVec[i] = 1.0 + 0.1*float64(i%4)
		} else {
			m.TmpVec[i] = 0.0
		}
		m.TmpRhs[i] = 0.0
		m.TmpNext[i] = 0.0
	}
	var lambda float64
	for iter := 0; iter < 24; iter++ {
		// TmpRhs = M * TmpVec
		for i := 0; i < nd; i++ {
			if m.Fixed[i] {
				m.TmpRhs[i] = 0.0
				continue
			}
			var s float64
			for j := 0; j < nd; j++ {
				s += m.M[i][j] * m.TmpVec[j]
			}
			m.TmpRhs[i] = s
		}
		m.solveLU(nd, &m.TmpRhs, &m.TmpNext)

		// Rayleigh quotient: (next^T * K * next) / (next^T * M * next)
		var num, den float64
		for i := 0; i < nd; i++ {
			if m.Fixed[i] {
				continue
			}
			var kn, mn float64
			for j := 0; j < nd; j++ {
				kn += m.K[i][j] * m.TmpNext[j]
				mn += m.M[i][j] * m.TmpNext[j]
			}
			num += m.TmpNext[i] * kn
			den += m.TmpNext[i] * mn
		}
		if den <= 1e-30 {
			return 0.0
		}
		lambda = num / den
		norm := math.Sqrt(den)
		for i := 0; i < nd; i++ {
			m.TmpVec[i] = m.TmpNext[i] / norm
		}
	}
	if lambda <= 0.0 {
		return 0.0
	}
	return math.Sqrt(lambda)
}
