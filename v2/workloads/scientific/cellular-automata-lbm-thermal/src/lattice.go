package main

import "math"

const (
	NX = 84
	NY = 42
	NC = NX * NY
	Q  = 9
)

var (
	cx  = [Q]int{0, 1, 0, -1, 0, 1, -1, -1, 1}
	cy  = [Q]int{0, 0, 1, 0, -1, 1, 1, -1, -1}
	opp = [Q]int{0, 3, 4, 1, 2, 7, 8, 5, 6}
	w   = [Q]float64{
		4.0 / 9.0,
		1.0 / 9.0, 1.0 / 9.0, 1.0 / 9.0, 1.0 / 9.0,
		1.0 / 36.0, 1.0 / 36.0, 1.0 / 36.0, 1.0 / 36.0,
	}
)

type ThermalLBM struct {
	fCur [NC * Q]float64
	fNxt [NC * Q]float64
	gCur [NC * Q]float64
	gNxt [NC * Q]float64

	rho [NC]float64
	ux  [NC]float64
	uy  [NC]float64
	tmp [NC]float64

	tauF  float64
	tauG  float64
	gBeta float64
	tRef  float64
	tHot  float64
	tCold float64
}

func (l *ThermalLBM) Init(ra, pr float64) {
	l.tHot = 1.0
	l.tCold = 0.0
	l.tRef = 0.5
	deltaT := l.tHot - l.tCold

	// Characteristic buoyancy speed u0 kept low-Mach (u0 = 0.075)
	u0 := 0.075
	h := float64(NY)
	l.gBeta = (u0 * u0) / (deltaT * h)

	nu := u0 * h / math.Sqrt(ra/pr)
	alpha := nu / pr
	l.tauF = 3.0*nu + 0.5
	l.tauG = 3.0*alpha + 0.5

	for y := 0; y < NY; y++ {
		yn := float64(y) / float64(NY-1)
		for x := 0; x < NX; x++ {
			idx := y*NX + x
			// Conductive linear profile + multi-mode sinusoidal thermal plume perturbation
			xn := 2.0 * math.Pi * float64(x) / float64(NX)
			pert := 0.06 * math.Sin(2.0*xn) * math.Sin(math.Pi*yn)
			pert += 0.025 * math.Cos(3.0*xn+0.4) * math.Sin(2.0*math.Pi*yn)
			temp := l.tHot*(1.0-yn) + l.tCold*yn + pert
			if temp < l.tCold {
				temp = l.tCold
			}
			if temp > l.tHot {
				temp = l.tHot
			}

			l.rho[idx] = 1.0
			l.ux[idx] = 0.0
			l.uy[idx] = 0.0
			l.tmp[idx] = temp

			base := idx * Q
			for q := 0; q < Q; q++ {
				l.fCur[base+q] = w[q]
				l.fNxt[base+q] = w[q]
				l.gCur[base+q] = w[q] * temp
				l.gNxt[base+q] = w[q] * temp
			}
		}
	}
}

func (l *ThermalLBM) StreamAndBoundaries() {
	for y := 0; y < NY; y++ {
		for x := 0; x < NX; x++ {
			src := (y*NX + x) * Q
			for q := 0; q < Q; q++ {
				nx := x + cx[q]
				if nx < 0 {
					nx += NX
				} else if nx >= NX {
					nx -= NX
				}
				ny := y + cy[q]

				if ny < 0 {
					// Bottom wall (y=0): bounce-back for f, hot isothermal anti-bounce-back for g
					op := opp[q]
					l.fNxt[src+op] = l.fCur[src+q]
					l.gNxt[src+op] = -l.gCur[src+q] + 2.0*w[q]*l.tHot
				} else if ny >= NY {
					// Top wall (y=NY-1): bounce-back for f, cold isothermal anti-bounce-back for g
					op := opp[q]
					l.fNxt[src+op] = l.fCur[src+q]
					l.gNxt[src+op] = -l.gCur[src+q] + 2.0*w[q]*l.tCold
				} else {
					dst := (ny*NX + nx) * Q
					l.fNxt[dst+q] = l.fCur[src+q]
					l.gNxt[dst+q] = l.gCur[src+q]
				}
			}
		}
	}

	// Copy streamed buffer back into active arrays
	copy(l.fCur[:], l.fNxt[:])
	copy(l.gCur[:], l.gNxt[:])
}
