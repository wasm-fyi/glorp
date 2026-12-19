package main

func (l *ThermalLBM) CollideStep() bool {
	invTauF := 1.0 / l.tauF
	invTauG := 1.0 / l.tauG
	forceCoeff := 1.0 - 0.5*invTauF

	for idx := 0; idx < NC; idx++ {
		base := idx * Q

		f0 := l.fCur[base+0]
		f1 := l.fCur[base+1]
		f2 := l.fCur[base+2]
		f3 := l.fCur[base+3]
		f4 := l.fCur[base+4]
		f5 := l.fCur[base+5]
		f6 := l.fCur[base+6]
		f7 := l.fCur[base+7]
		f8 := l.fCur[base+8]

		rho := f0 + f1 + f2 + f3 + f4 + f5 + f6 + f7 + f8
		if rho <= 0.1 || rho != rho {
			return false
		}

		temp := l.gCur[base+0] + l.gCur[base+1] + l.gCur[base+2] +
			l.gCur[base+3] + l.gCur[base+4] + l.gCur[base+5] +
			l.gCur[base+6] + l.gCur[base+7] + l.gCur[base+8]
		if temp != temp {
			return false
		}

		// Boussinesq buoyancy body force in +y direction: Fy = rho * gBeta * (T - T_ref)
		fy := rho * l.gBeta * (temp - l.tRef)

		// Guo force-corrected macroscopic velocity
		invRho := 1.0 / rho
		ux := ((f1 + f5 + f8) - (f3 + f6 + f7)) * invRho
		uy := ((f2 + f5 + f6) - (f4 + f7 + f8) + 0.5*fy) * invRho

		l.rho[idx] = rho
		l.ux[idx] = ux
		l.uy[idx] = uy
		l.tmp[idx] = temp

		u2 := 1.5 * (ux*ux + uy*uy)

		for q := 0; q < Q; q++ {
			cxq := float64(cx[q])
			cyq := float64(cy[q])
			cu := cxq*ux + cyq*uy
			cu3 := 3.0 * cu
			cu9 := 4.5 * cu * cu

			feq := w[q] * rho * (1.0 + cu3 + cu9 - u2)
			geq := w[q] * temp * (1.0 + cu3 + cu9 - u2)

			// Guo forcing source term for Fy (Fx == 0)
			fi := forceCoeff * w[q] * (3.0*(cyq-uy) + 9.0*cu*cyq) * fy

			l.fCur[base+q] += -invTauF*(l.fCur[base+q]-feq) + fi
			l.gCur[base+q] += -invTauG * (l.gCur[base+q] - geq)
		}
	}
	return true
}
