package main

import "math"

func (m *TsunamiModel) recordDiagnostics(step int, dt float64) {
	sm := &m.Metrics
	pe := 0.0
	ke := 0.0

	for j := 0; j < NY; j++ {
		area := sm.CellArea[j]
		for i := 0; i < NX; i++ {
			idx := cellIdx(i, j)
			if m.WetMask[idx] == 0 {
				continue
			}
			eta := m.Eta[idx]
			pe += 0.5 * RhoWater * Gravity * area * eta * eta

			d := m.Bathymetry[idx] + eta
			if d > DryThresh {
				uW := 0.0
				if i > 0 {
					uW = m.U[idx-1]
				}
				vS := 0.0
				if j > 0 {
					vS = m.V[idx-NX]
				}
				uc := 0.5 * (uW + m.U[idx])
				vc := 0.5 * (vS + m.V[idx])
				ke += 0.5 * RhoWater * area * d * (uc*uc + vc*vc)
			}
		}
	}

	m.EnergyPE[step] = pe
	m.EnergyKE[step] = ke

	tSec := float64(step+1) * dt
	for s := 0; s < NumStations; s++ {
		st := Stations[s]
		idx := cellIdx(st.IX, st.IY)
		eta := m.Eta[idx]
		m.Hydrograph[s][step] = eta
		if m.ArrivalSec[s] < 0 && math.Abs(eta) >= 0.02 {
			m.ArrivalSec[s] = tSec
		}
	}
}

func (m *TsunamiModel) ComputeWaveChecksum() uint64 {
	h := uint64(14695981039346656037)
	mix := func(v uint64) {
		h ^= v
		h *= 1099511628211
	}

	for t := 0; t < NumSteps; t++ {
		mix(math.Float64bits(m.EnergyPE[t]))
		mix(math.Float64bits(m.EnergyKE[t]))
	}
	for s := 0; s < NumStations; s++ {
		mix(math.Float64bits(m.ArrivalSec[s]))
		for t := 0; t < NumSteps; t += 4 {
			mix(math.Float64bits(m.Hydrograph[s][t]))
		}
	}
	for i := 0; i < NCells; i += 3 {
		mix(math.Float64bits(m.EtaMax[i]))
		mix(math.Float64bits(m.Eta[i]))
	}
	return h
}
