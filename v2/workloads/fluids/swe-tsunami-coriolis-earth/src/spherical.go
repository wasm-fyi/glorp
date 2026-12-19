package main

import "math"

// SphericalMetrics stores latitude-dependent curved-Earth metric factors,
// Coriolis parameters, cell areas, and open-boundary sponge damping weights.
type SphericalMetrics struct {
	CosPhiC  [NY]float64 // cos(phi) at cell center j
	CosPhiV  [NY]float64 // cos(phi) at north face j+1/2
	InvDxC   [NY]float64 // 1 / (R * cos(phi_j) * dLambda)
	InvDy    float64     // 1 / (R * dPhi)
	CoriU    [NY]float64 // f = 2 * Omega * sin(phi) at u-point (same lat as center)
	CoriV    [NY]float64 // f = 2 * Omega * sin(phi) at v-point (north face)
	TanOverR [NY]float64 // tan(phi_j) / R for spherical curvature metric term
	CellArea [NY]float64 // R^2 * cos(phi_j) * dLambda * dPhi
	Sponge   [NCells]float64
}

func (m *TsunamiModel) initSphericalMetrics() {
	sm := &m.Metrics
	sm.InvDy = 1.0 / (EarthRadius * m.DPhi)

	for j := 0; j < NY; j++ {
		phiC := m.LatMin + (float64(j)+0.5)*m.DPhi
		phiV := m.LatMin + float64(j+1)*m.DPhi

		cosC := math.Cos(phiC)
		sinC := math.Sin(phiC)
		cosV := math.Cos(phiV)
		sinV := math.Sin(phiV)

		sm.CosPhiC[j] = cosC
		sm.CosPhiV[j] = cosV
		sm.InvDxC[j] = 1.0 / (EarthRadius * cosC * m.DLambda)
		sm.CoriU[j] = 2.0 * EarthOmega * sinC
		sm.CoriV[j] = 2.0 * EarthOmega * sinV
		sm.TanOverR[j] = (sinC / cosC) / EarthRadius
		sm.CellArea[j] = EarthRadius * EarthRadius * cosC * m.DLambda * m.DPhi
	}

	// Open-boundary sponge damping on top/bottom/east/west ocean borders (width 5 cells)
	const spongeW = 5
	for j := 0; j < NY; j++ {
		for i := 0; i < NX; i++ {
			dEdge := i
			if NX-1-i < dEdge {
				dEdge = NX - 1 - i
			}
			if j < dEdge {
				dEdge = j
			}
			if NY-1-j < dEdge {
				dEdge = NY - 1 - j
			}
			w := 0.0
			if dEdge < spongeW {
				r := float64(spongeW-dEdge) / float64(spongeW)
				w = 0.035 * r * r
			}
			sm.Sponge[cellIdx(i, j)] = w
		}
	}
}
