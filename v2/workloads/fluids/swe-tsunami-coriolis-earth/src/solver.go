package main

import "math"

// TsunamiModel holds the staggered Arakawa C-grid state and diagnostic buffers.
type TsunamiModel struct {
	DLambda    float64
	DPhi       float64
	LonMin     float64
	LatMin     float64
	Metrics    SphericalMetrics
	Bathymetry [NCells]float64
	WetMask    [NCells]uint8

	// Prognostic fields on Arakawa C-grid
	Eta     [NCells]float64
	EtaNext [NCells]float64
	U       [NCells]float64 // zonal velocity at east face (i+1/2, j)
	UNext   [NCells]float64
	V       [NCells]float64 // meridional velocity at north face (i, j+1/2)
	VNext   [NCells]float64

	// Precomputed face depths and fluxes
	FluxX  [NCells]float64
	FluxY  [NCells]float64
	EtaMax [NCells]float64

	// Station hydrographs & arrival tracking
	Hydrograph [NumStations][NumSteps]float64
	ArrivalSec [NumStations]float64
	EnergyPE   [NumSteps]float64
	EnergyKE   [NumSteps]float64
}

var gTsunami TsunamiModel

func (m *TsunamiModel) Reset() {
	for i := 0; i < NCells; i++ {
		m.Eta[i] = 0
		m.EtaNext[i] = 0
		m.U[i] = 0
		m.UNext[i] = 0
		m.V[i] = 0
		m.VNext[i] = 0
		m.FluxX[i] = 0
		m.FluxY[i] = 0
		m.EtaMax[i] = 0
	}
	for s := 0; s < NumStations; s++ {
		m.ArrivalSec[s] = -1.0
		for t := 0; t < NumSteps; t++ {
			m.Hydrograph[s][t] = 0
		}
	}
	for t := 0; t < NumSteps; t++ {
		m.EnergyPE[t] = 0
		m.EnergyKE[t] = 0
	}
	m.buildBathymetry()
	m.initSphericalMetrics()
	m.initOkadaTsunamiSource()
}

// stepPropagator advances the spherical shallow-water system by dt using
// forward-backward Arakawa C-grid integration with semi-implicit Coriolis rotation,
// spherical metric curvature, and Manning nonlinear bottom friction.
func (m *TsunamiModel) stepPropagator(step int, dt float64) {
	sm := &m.Metrics

	// 1. Compute staggered face volume fluxes D*u and D*v*cos(phi)
	for j := 0; j < NY; j++ {
		cosV := sm.CosPhiV[j]
		for i := 0; i < NX; i++ {
			idx := cellIdx(i, j)

			// East face (i+1/2, j)
			if i < NX-1 {
				idxR := idx + 1
				if m.WetMask[idx] != 0 && m.WetMask[idxR] != 0 {
					u := m.U[idx]
					// Upwind total depth reconstruction
					var dFace float64
					if u >= 0 {
						dFace = m.Bathymetry[idx] + m.Eta[idx]
					} else {
						dFace = m.Bathymetry[idxR] + m.Eta[idxR]
					}
					if dFace < DryThresh {
						dFace = 0.0
					}
					m.FluxX[idx] = dFace * u
				} else {
					m.FluxX[idx] = 0.0
				}
			} else {
				m.FluxX[idx] = 0.0
			}

			// North face (i, j+1/2)
			if j < NY-1 {
				idxN := idx + NX
				if m.WetMask[idx] != 0 && m.WetMask[idxN] != 0 {
					v := m.V[idx]
					var dFace float64
					if v >= 0 {
						dFace = m.Bathymetry[idx] + m.Eta[idx]
					} else {
						dFace = m.Bathymetry[idxN] + m.Eta[idxN]
					}
					if dFace < DryThresh {
						dFace = 0.0
					}
					m.FluxY[idx] = dFace * v * cosV
				} else {
					m.FluxY[idx] = 0.0
				}
			} else {
				m.FluxY[idx] = 0.0
			}
		}
	}

	// 2. Continuity equation in spherical flux form + sponge damping
	for j := 0; j < NY; j++ {
		invDx := sm.InvDxC[j]
		invCosDy := sm.InvDy / sm.CosPhiC[j]
		for i := 0; i < NX; i++ {
			idx := cellIdx(i, j)
			if m.WetMask[idx] == 0 {
				m.EtaNext[idx] = 0.0
				continue
			}

			fxW := 0.0
			if i > 0 {
				fxW = m.FluxX[idx-1]
			}
			fxE := m.FluxX[idx]

			fyS := 0.0
			if j > 0 {
				fyS = m.FluxY[idx-NX]
			}
			fyN := m.FluxY[idx]

			div := (fxE-fxW)*invDx + (fyN-fyS)*invCosDy
			etaNew := m.Eta[idx] - dt*div

			// Clamp drying cells safely
			if m.Bathymetry[idx]+etaNew < DryThresh {
				etaNew = DryThresh - m.Bathymetry[idx]
			}

			// Sponge boundary absorption
			etaNew *= (1.0 - sm.Sponge[idx])
			m.EtaNext[idx] = etaNew

			absEta := math.Abs(etaNew)
			if absEta > m.EtaMax[idx] {
				m.EtaMax[idx] = absEta
			}
		}
	}

	// Commit EtaNext -> Eta (forward-backward scheme uses updated eta for pressure gradient!)
	copy(m.Eta[:], m.EtaNext[:])

	// 3. Momentum equations with Coriolis deflection, spherical curvature, and Manning friction
	const eddyNu = 4500.0 // subgrid horizontal eddy viscosity (m^2/s)
	gn2 := Gravity * ManningN * ManningN

	for j := 1; j < NY-1; j++ {
		invDx := sm.InvDxC[j]
		fU := sm.CoriU[j]
		fV := sm.CoriV[j]
		tanR := sm.TanOverR[j]
		cosC := sm.CosPhiC[j]

		for i := 1; i < NX-1; i++ {
			idx := cellIdx(i, j)

			// --- Zonal velocity u at (i+1/2, j) ---
			idxR := idx + 1
			if m.WetMask[idx] != 0 && m.WetMask[idxR] != 0 {
				dU := 0.5*(m.Bathymetry[idx]+m.Eta[idx]+m.Bathymetry[idxR]+m.Eta[idxR])
				if dU > DryThresh {
					// 4-point Arakawa average of meridional velocity at u-point
					vAvg := 0.25 * (m.V[idx] + m.V[idxR] + m.V[idx-NX] + m.V[idxR-NX])
					uCur := m.U[idx]

					// Pressure gradient force
					pgx := -Gravity * (m.Eta[idxR] - m.Eta[idx]) * invDx

					// Nonlinear advection (centered) + spherical metric curvature (+u*v*tan(phi)/R)
					dudx := 0.5 * (m.U[idxR] - m.U[idx-1]) * invDx
					dudy := 0.5 * (m.U[idx+NX] - m.U[idx-NX]) * sm.InvDy
					advU := -uCur*dudx - vAvg*dudy + uCur*vAvg*tanR

					// Horizontal biharmonic/Laplacian diffusion for grid-scale dispersion control
					lapU := (m.U[idxR]-2.0*uCur+m.U[idx-1])*(invDx*invDx) +
						(m.U[idx+NX]-2.0*uCur+m.U[idx-NX])*(sm.InvDy*sm.InvDy)

					// Semi-implicit Coriolis rotation + explicit forcing
					rhsU := uCur + dt*(pgx+advU+eddyNu*lapU+0.5*fU*vAvg)
					// Bottom Manning friction denominator
					speed := math.Sqrt(uCur*uCur + vAvg*vAvg)
					fric := dt * gn2 * speed / math.Pow(dU, 4.0/3.0)
					uNew := rhsU / (1.0 + fric)
					uNew += dt * 0.5 * fU * vAvg
					uNew *= (1.0 - sm.Sponge[idx])
					m.UNext[idx] = uNew
				} else {
					m.UNext[idx] = 0.0
				}
			} else {
				m.UNext[idx] = 0.0
			}

			// --- Meridional velocity v at (i, j+1/2) ---
			idxN := idx + NX
			if m.WetMask[idx] != 0 && m.WetMask[idxN] != 0 {
				dV := 0.5 * (m.Bathymetry[idx] + m.Eta[idx] + m.Bathymetry[idxN] + m.Eta[idxN])
				if dV > DryThresh {
					// 4-point average of zonal velocity at v-point
					uAvg := 0.25 * (m.U[idx] + m.U[idx-1] + m.U[idxN] + m.U[idxN-1])
					vCur := m.V[idx]

					pgy := -Gravity * (m.Eta[idxN] - m.Eta[idx]) * sm.InvDy

					dvdx := 0.5 * (m.V[idx+1] - m.V[idx-1]) * invDx / cosC
					dvdy := 0.5 * (m.V[idxN] - m.V[idx-NX]) * sm.InvDy
					advV := -uAvg*dvdx - vCur*dvdy - uAvg*uAvg*tanR

					lapV := (m.V[idx+1]-2.0*vCur+m.V[idx-1])*(invDx*invDx) +
						(m.V[idxN]-2.0*vCur+m.V[idx-NX])*(sm.InvDy*sm.InvDy)

					rhsV := vCur + dt*(pgy+advV+eddyNu*lapV-fV*uAvg)
					speed := math.Sqrt(uAvg*uAvg + vCur*vCur)
					fric := dt * gn2 * speed / math.Pow(dV, 4.0/3.0)
					vNew := rhsV / (1.0 + fric)
					vNew *= (1.0 - sm.Sponge[idx])
					m.VNext[idx] = vNew
				} else {
					m.VNext[idx] = 0.0
				}
			} else {
				m.VNext[idx] = 0.0
			}
		}
	}

	copy(m.U[:], m.UNext[:])
	copy(m.V[:], m.VNext[:])

	m.recordDiagnostics(step, dt)
}
