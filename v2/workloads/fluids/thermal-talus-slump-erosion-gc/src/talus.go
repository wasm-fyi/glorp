package main

import "math"

var (
	nbDX   = [8]int{1, -1, 0, 0, 1, -1, 1, -1}
	nbDY   = [8]int{0, 0, 1, -1, 1, 1, -1, -1}
	nbDist = [8]float64{1.0, 1.0, 1.0, 1.0, math.Sqrt2, math.Sqrt2, math.Sqrt2, math.Sqrt2}
)

// ThermalSlumpStep applies one synchronous 8-neighbor angle-of-repose slumping pass.
// Returns the maximum excess slope gradient observed before the update.
func (tf *TerrainField) ThermalSlumpStep(reposeTan float64, rate float64) float64 {
	for i := 0; i < GridCells; i++ {
		tf.FluxBuf[i] = 0.0
		tf.SlopeDiff[i] = 0.0
	}

	maxExcess := 0.0
	var excess [8]float64

	for y := 0; y < GridN; y++ {
		for x := 0; x < GridN; x++ {
			c := y*GridN + x
			hc := tf.Height[c]

			sumExcess := 0.0
			peakExcess := 0.0
			for k := 0; k < 8; k++ {
				nx := x + nbDX[k]
				ny := y + nbDY[k]
				if nx < 0 || nx >= GridN || ny < 0 || ny >= GridN {
					excess[k] = 0.0
					continue
				}
				nIdx := ny*GridN + nx
				dh := hc - tf.Height[nIdx]
				thresh := reposeTan * nbDist[k]
				if dh > thresh {
					ex := (dh - thresh) / nbDist[k]
					excess[k] = ex
					sumExcess += ex
					if ex > peakExcess {
						peakExcess = ex
					}
				} else {
					excess[k] = 0.0
				}
			}

			tf.SlopeDiff[c] = peakExcess
			if peakExcess > maxExcess {
				maxExcess = peakExcess
			}

			if sumExcess > 0.0 {
				// Cap total slump amount so cell never drops below repose equilibrium in one step
				moveTotal := rate * (peakExcess * 0.5)
				invSum := moveTotal / sumExcess
				tf.FluxBuf[c] -= moveTotal
				for k := 0; k < 8; k++ {
					if excess[k] > 0.0 {
						nIdx := (y+nbDY[k])*GridN + (x + nbDX[k])
						tf.FluxBuf[nIdx] += excess[k] * invSum
					}
				}
			}
		}
	}

	for i := 0; i < GridCells; i++ {
		tf.Height[i] += tf.FluxBuf[i]
	}

	return maxExcess
}
