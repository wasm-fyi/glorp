package main

import "math"

// MpcPlant models a 2D coupled linear dynamic system (x, vx, y, vy) with acceleration inputs (ax, ay).
type MpcPlant struct {
	Ad [Nx * Nx]float64
	Bd [Nx * Nu]float64
	Q  [Nx]float64
	Qf [Nx]float64
	R  [Nu]float64
}

func defaultMpcPlant() MpcPlant {
	dt := 0.05
	// Slight velocity damping + cross-axis Coriolis/spring coupling
	return MpcPlant{
		Ad: [Nx * Nx]float64{
			1.0, dt, 0.0, 0.002,
			-0.04 * dt, 1.0 - 0.12*dt, 0.02 * dt, 0.03 * dt,
			0.0, -0.002, 1.0, dt,
			-0.02 * dt, -0.03 * dt, -0.04 * dt, 1.0 - 0.12*dt,
		},
		Bd: [Nx * Nu]float64{
			0.5 * dt * dt, 0.0,
			dt, 0.04 * dt,
			0.0, 0.5 * dt * dt,
			-0.04 * dt, dt,
		},
		Q:  [Nx]float64{18.0, 1.8, 18.0, 1.8},
		Qf: [Nx]float64{36.0, 4.0, 36.0, 4.0},
		R:  [Nu]float64{0.35, 0.35},
	}
}

func stepPlant(p *MpcPlant, x [Nx]float64, u [Nu]float64, dist [Nx]float64) [Nx]float64 {
	var next [Nx]float64
	for i := 0; i < Nx; i++ {
		s := dist[i]
		for j := 0; j < Nx; j++ {
			s += p.Ad[i*Nx+j] * x[j]
		}
		for j := 0; j < Nu; j++ {
			s += p.Bd[i*Nu+j] * u[j]
		}
		next[i] = s
	}
	return next
}

// OsqpSolver holds pre-allocated problem data, sparse KKT LDL^T factor, and ADMM state.
type OsqpSolver struct {
	pDiag   [NVars]float64
	q       [NVars]float64
	aMat    [NConstr * NVars]float64
	lBound  [NConstr]float64
	uBound  [NConstr]float64
	rho     [NConstr]float64
	rhoInv  [NConstr]float64
	sigma   float64
	alpha   float64
	x       [NVars]float64
	z       [NConstr]float64
	y       [NConstr]float64
	xPrev   [NVars]float64
	zPrev   [NConstr]float64
	zTilde  [NConstr]float64
	axVec   [NConstr]float64
	atyVec  [NVars]float64
	kktDense [KktDim * KktDim]float64
	rhs     [KktDim]float64
	sol     [KktDim]float64
	ldlt    SparseLDLT
}

func zStateOffset(k int) int {
	return k * (Nx + Nu)
}

func zInputOffset(k int) int {
	return k*(Nx+Nu) + Nx
}

// InitMpcQP constructs the sparse-structured MPC equality & box constraints and factorizes KKT once.
func (s *OsqpSolver) InitMpcQP(plant *MpcPlant) bool {
	s.sigma = 1e-6
	s.alpha = 1.6

	for i := 0; i < len(s.aMat); i++ {
		s.aMat[i] = 0
	}
	for i := 0; i < len(s.kktDense); i++ {
		s.kktDense[i] = 0
	}

	// Build diagonal cost P
	for k := 0; k < Horizon; k++ {
		xo := zStateOffset(k)
		for i := 0; i < Nx; i++ {
			s.pDiag[xo+i] = plant.Q[i]
		}
		uo := zInputOffset(k)
		for i := 0; i < Nu; i++ {
			s.pDiag[uo+i] = plant.R[i]
		}
	}
	xN := zStateOffset(Horizon)
	for i := 0; i < Nx; i++ {
		s.pDiag[xN+i] = plant.Qf[i]
	}

	// Equality row 0..Nx-1: x_0 = x_init
	for i := 0; i < Nx; i++ {
		s.aMat[i*NVars+i] = 1.0
	}
	// Equality rows for dynamics: x_{k+1} - Ad*x_k - Bd*u_k = 0
	for k := 0; k < Horizon; k++ {
		rowBase := (k + 1) * Nx
		xkOff := zStateOffset(k)
		ukOff := zInputOffset(k)
		xNextOff := zStateOffset(k + 1)
		for i := 0; i < Nx; i++ {
			row := (rowBase + i) * NVars
			s.aMat[row+xNextOff+i] = 1.0
			for j := 0; j < Nx; j++ {
				s.aMat[row+xkOff+j] = -plant.Ad[i*Nx+j]
			}
			for j := 0; j < Nu; j++ {
				s.aMat[row+ukOff+j] = -plant.Bd[i*Nu+j]
			}
		}
	}
	// Inequality box rows: I * z = z_box
	for j := 0; j < NVars; j++ {
		row := (NEq + j) * NVars
		s.aMat[row+j] = 1.0
	}

	// Set fixed box bounds on states & inputs (equality bounds updated per step)
	for i := 0; i < NEq; i++ {
		s.lBound[i] = 0
		s.uBound[i] = 0
		s.rho[i] = 100.0
		s.rhoInv[i] = 1.0 / 100.0
	}
	for k := 0; k <= Horizon; k++ {
		xo := zStateOffset(k)
		// Position bounds [-2.5, 2.5], velocity bounds [-1.4, 1.4]
		s.lBound[NEq+xo+0] = -2.5
		s.uBound[NEq+xo+0] = 2.5
		s.lBound[NEq+xo+1] = -1.4
		s.uBound[NEq+xo+1] = 1.4
		s.lBound[NEq+xo+2] = -2.5
		s.uBound[NEq+xo+2] = 2.5
		s.lBound[NEq+xo+3] = -1.4
		s.uBound[NEq+xo+3] = 1.4
		if k < Horizon {
			uo := zInputOffset(k)
			// Input saturation |ax| <= 2.2, |ay| <= 1.8
			s.lBound[NEq+uo+0] = -2.2
			s.uBound[NEq+uo+0] = 2.2
			s.lBound[NEq+uo+1] = -1.8
			s.uBound[NEq+uo+1] = 1.8
		}
	}
	for i := NEq; i < NConstr; i++ {
		s.rho[i] = 0.25
		s.rhoInv[i] = 4.0
	}

	// Assemble symmetric KKT matrix K = [[P + sigma*I, A^T], [A, -rho^{-1}*I]]
	for i := 0; i < NVars; i++ {
		s.kktDense[i*KktDim+i] = s.pDiag[i] + s.sigma
	}
	for r := 0; r < NConstr; r++ {
		kRow := NVars + r
		s.kktDense[kRow*KktDim+kRow] = -s.rhoInv[r]
		aRow := r * NVars
		for c := 0; c < NVars; c++ {
			v := s.aMat[aRow+c]
			if v != 0 {
				s.kktDense[kRow*KktDim+c] = v
				s.kktDense[c*KktDim+kRow] = v
			}
		}
	}

	return s.ldlt.FactorizeDense(&s.kktDense, KktDim)
}

// ResetState clears primal/dual iterates for deterministic idempotent invocation.
func (s *OsqpSolver) ResetState() {
	for i := 0; i < NVars; i++ {
		s.x[i] = 0
		s.xPrev[i] = 0
	}
	for i := 0; i < NConstr; i++ {
		s.z[i] = 0
		s.zPrev[i] = 0
		s.y[i] = 0
	}
}

// WarmStartShift shifts the previous MPC solution forward by one horizon step.
func (s *OsqpSolver) WarmStartShift() {
	for k := 0; k < Horizon-1; k++ {
		dstX := zStateOffset(k)
		srcX := zStateOffset(k + 1)
		for i := 0; i < Nx; i++ {
			s.x[dstX+i] = s.x[srcX+i]
		}
		dstU := zInputOffset(k)
		srcU := zInputOffset(k + 1)
		for i := 0; i < Nu; i++ {
			s.x[dstU+i] = s.x[srcU+i]
		}
	}
	// Repeat final state for last stage
	lastX := zStateOffset(Horizon)
	prevX := zStateOffset(Horizon - 1)
	for i := 0; i < Nx; i++ {
		s.x[prevX+i] = s.x[lastX+i]
	}
	// Recompute z = A*x
	for r := 0; r < NConstr; r++ {
		sum := 0.0
		aRow := r * NVars
		for c := 0; c < NVars; c++ {
			sum += s.aMat[aRow+c] * s.x[c]
		}
		if sum < s.lBound[r] {
			sum = s.lBound[r]
		} else if sum > s.uBound[r] {
			sum = s.uBound[r]
		}
		s.z[r] = sum
	}
}

// SolveStep solves one MPC QP instance via OSQP ADMM and returns iterations executed.
func (s *OsqpSolver) SolveStep(
	plant *MpcPlant,
	x0 [Nx]float64,
	xRef [Horizon + 1][Nx]float64,
	maxIters int,
) int {
	for i := 0; i < Nx; i++ {
		s.lBound[i] = x0[i]
		s.uBound[i] = x0[i]
	}
	for k := 0; k < Horizon; k++ {
		xo := zStateOffset(k)
		for i := 0; i < Nx; i++ {
			s.q[xo+i] = -plant.Q[i] * xRef[k][i]
		}
		uo := zInputOffset(k)
		for i := 0; i < Nu; i++ {
			s.q[uo+i] = 0
		}
	}
	xN := zStateOffset(Horizon)
	for i := 0; i < Nx; i++ {
		s.q[xN+i] = -plant.Qf[i] * xRef[Horizon][i]
	}

	iters := 0
	oneMinusAlpha := 1.0 - s.alpha

	for iter := 0; iter < maxIters; iter++ {
		iters++
		// Save previous primal iterates (4-wide unrolled for SIMD vectorization)
		i := 0
		for ; i+3 < NVars; i += 4 {
			for k := 0; k < 4; k++ {
				idx := i + k
				xp := s.x[idx]
				s.xPrev[idx] = xp
				s.rhs[idx] = s.sigma*xp - s.q[idx]
			}
		}
		for ; i < NVars; i++ {
			xp := s.x[i]
			s.xPrev[i] = xp
			s.rhs[i] = s.sigma*xp - s.q[i]
		}

		r := 0
		for ; r+3 < NConstr; r += 4 {
			for k := 0; k < 4; k++ {
				idx := r + k
				zp := s.z[idx]
				s.zPrev[idx] = zp
				s.rhs[NVars+idx] = zp - s.rhoInv[idx]*s.y[idx]
			}
		}
		for ; r < NConstr; r++ {
			zp := s.z[r]
			s.zPrev[r] = zp
			s.rhs[NVars+r] = zp - s.rhoInv[r]*s.y[r]
		}

		// Solve KKT linear system
		s.ldlt.Solve(&s.rhs, &s.sol)

		// Update z_tilde and over-relaxed x
		for j := 0; j < NVars; j++ {
			s.x[j] = s.alpha*s.sol[j] + oneMinusAlpha*s.xPrev[j]
		}
		for r := 0; r < NConstr; r++ {
			zTildeR := s.zPrev[r] + s.rhoInv[r]*(s.sol[NVars+r]-s.y[r])
			zRel := s.alpha*zTildeR + oneMinusAlpha*s.zPrev[r]
			zProj := zRel + s.rhoInv[r]*s.y[r]
			lb := s.lBound[r]
			ub := s.uBound[r]
			if zProj < lb {
				zProj = lb
			} else if zProj > ub {
				zProj = ub
			}
			s.z[r] = zProj
			s.y[r] += s.rho[r] * (zRel - zProj)
		}

		// Check primal & dual convergence every 5 iterations after iter >= 10
		if iter >= 10 && (iter%5) == 4 {
			primRes := 0.0
			for j := 0; j < NVars; j++ {
				s.atyVec[j] = 0
			}
			for r := 0; r < NConstr; r++ {
				sum := 0.0
				aRow := r * NVars
				yr := s.y[r]
				for c := 0; c < NVars; c++ {
					av := s.aMat[aRow+c]
					if av != 0 {
						sum += av * s.x[c]
						s.atyVec[c] += av * yr
					}
				}
				diff := math.Abs(sum - s.z[r])
				if diff > primRes {
					primRes = diff
				}
			}
			dualRes := 0.0
			for j := 0; j < NVars; j++ {
				d := math.Abs(s.pDiag[j]*s.x[j] + s.q[j] + s.atyVec[j])
				if d > dualRes {
					dualRes = d
				}
			}
			if primRes < 1e-4 && dualRes < 1e-4 {
				break
			}
		}
	}

	return iters
}
