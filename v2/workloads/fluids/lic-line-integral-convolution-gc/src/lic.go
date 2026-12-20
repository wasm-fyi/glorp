package main

import "math"

const (
	LicSteps1 = 14
	LicSteps2 = 8
	StepSize  = 0.72
)

var gHanningWeights1 [LicSteps1 + 1]float64
var gHanningWeights2 [LicSteps2 + 1]float64

func initKernels() {
	for i := 0; i <= LicSteps1; i++ {
		u := float64(i) / float64(LicSteps1+1)
		gHanningWeights1[i] = 0.5 * (1.0 + math.Cos(math.Pi*u))
	}
	for i := 0; i <= LicSteps2; i++ {
		u := float64(i) / float64(LicSteps2+1)
		gHanningWeights2[i] = 0.5 * (1.0 + math.Cos(math.Pi*u))
	}
}

func traceStreamline(src *[GridSize]float64, startX, startY, sign float64, steps int, weights []float64) (float64, float64) {
	px := startX
	py := startY
	acc := 0.0
	wSum := 0.0

	for s := 1; s <= steps; s++ {
		ux, uy, ok := sampleUnitDir(px, py, sign)
		if !ok {
			break
		}
		// RK2 midpoint integration along vector field
		mx := px + 0.5*StepSize*ux
		my := py + 0.5*StepSize*uy
		mux, muy, okMid := sampleUnitDir(mx, my, sign)
		if !okMid {
			break
		}
		px += StepSize * mux
		py += StepSize * muy

		if px < 0.0 || px >= float64(GridW) || py < 0.0 || py >= float64(GridH) {
			break
		}

		w := weights[s]
		acc += w * sampleBilinear(src, px, py)
		wSum += w
	}
	return acc, wSum
}

func runLICPass(src, dst *[GridSize]float64, steps int, weights []float64) {
	for y := 0; y < GridH; y++ {
		py := float64(y)
		for x := 0; x < GridW; x++ {
			px := float64(x)
			idx := y*GridW + x

			w0 := weights[0]
			acc := w0 * src[idx]
			wSum := w0

			fAcc, fW := traceStreamline(src, px, py, 1.0, steps, weights)
			bAcc, bW := traceStreamline(src, px, py, -1.0, steps, weights)
			acc += fAcc + bAcc
			wSum += fW + bW

			dst[idx] = acc / wSum
		}
	}
}

// contrastStretch sharpens LIC streaks and normalizes intensity to [0, 1].
func contrastStretch(buf *[GridSize]float64) {
	mean := 0.0
	for i := 0; i < GridSize; i++ {
		mean += buf[i]
	}
	mean /= float64(GridSize)

	varSq := 0.0
	for i := 0; i < GridSize; i++ {
		d := buf[i] - mean
		varSq += d * d
	}
	stdDev := math.Sqrt(varSq / float64(GridSize))
	if stdDev < 1e-6 {
		stdDev = 1e-6
	}

	gain := 0.22 / stdDev
	for i := 0; i < GridSize; i++ {
		v := 0.5 + (buf[i]-mean)*gain
		if v < 0.0 {
			v = 0.0
		} else if v > 1.0 {
			v = 1.0
		}
		buf[i] = v
	}
}
