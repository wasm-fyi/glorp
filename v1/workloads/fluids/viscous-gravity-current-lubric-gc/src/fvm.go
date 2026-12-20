package main

import "math"

const (
	GridN     = 48
	GridCells = GridN * GridN
)

type FilmParams struct {
	Dx         float64
	Dt         float64
	Precursor  float64
	Capillary  float64
	SlopeDrive float64
}

type FilmGrid struct {
	H      [GridCells]float64
	HNext  [GridCells]float64
	LapH   [GridCells]float64
	Press  [GridCells]float64
	FluxX  [(GridN + 1) * GridN]float64
	FluxY  [GridN * (GridN + 1)]float64
}

func idx(x, y int) int {
	return y*GridN + x
}

func (g *FilmGrid) InitMound(cx, cy, radius, height, baseFilm float64) {
	r2 := radius * radius
	for y := 0; y < GridN; y++ {
		dy := float64(y) - cy
		for x := 0; x < GridN; x++ {
			dx := float64(x) - cx
			d2 := dx*dx + dy*dy
			val := baseFilm
			if d2 < r2 {
				// Parabolic droplet cap profile
				val += height * (1.0 - d2/r2)
			}
			g.H[idx(x, y)] = val
		}
	}
}

func (g *FilmGrid) AddMound(cx, cy, radius, height float64) {
	r2 := radius * radius
	for y := 0; y < GridN; y++ {
		dy := float64(y) - cy
		for x := 0; x < GridN; x++ {
			dx := float64(x) - cx
			d2 := dx*dx + dy*dy
			if d2 < r2 {
				s := 1.0 - d2/r2
				g.H[idx(x, y)] += height * s * s
			}
		}
	}
}

// faceMobility computes positivity-preserving h^3 diffusivity at cell faces
// using Zhornitskaya-Bertozzi symmetric harmonic-cubic weighting plus precursor.
func faceMobility(hl, hr, eps float64) float64 {
	if hl < 0.0 {
		hl = 0.0
	}
	if hr < 0.0 {
		hr = 0.0
	}
	hl2 := hl * hl
	hr2 := hr * hr
	denom := hl2 + hr2 + 1e-12
	mob := (2.0 * hl2 * hr2) / denom
	// Convert h^2-harmonic proxy into h^3-order mobility: M = mob * 0.5*(hl + hr) + eps^3
	return mob*0.5*(hl+hr) + eps*eps*eps
}

func (g *FilmGrid) Step(p FilmParams) {
	invDx := 1.0 / p.Dx
	invDx2 := invDx * invDx

	// 1. Compute discrete Laplacian of h (zero-flux Neumann boundaries) for capillary pressure
	for y := 0; y < GridN; y++ {
		ym := y - 1
		if ym < 0 {
			ym = 0
		}
		yp := y + 1
		if yp >= GridN {
			yp = GridN - 1
		}
		for x := 0; x < GridN; x++ {
			xm := x - 1
			if xm < 0 {
				xm = 0
			}
			xp := x + 1
			if xp >= GridN {
				xp = GridN - 1
			}
			hc := g.H[idx(x, y)]
			lap := (g.H[idx(xm, y)] + g.H[idx(xp, y)] + g.H[idx(x, ym)] + g.H[idx(x, yp)] - 4.0*hc) * invDx2
			g.LapH[idx(x, y)] = lap
			// Hydrostatic + capillary pressure: P = h - Ca * lap(h)
			g.Press[idx(x, y)] = hc - p.Capillary*lap
		}
	}

	// 2. X-direction face fluxes F_{i+1/2, j} = -M * dP/dx + slopeDrive * M
	// Boundary faces x=0 and x=GridN have zero flux (impermeable walls).
	for y := 0; y < GridN; y++ {
		g.FluxX[y*(GridN+1)+0] = 0.0
		g.FluxX[y*(GridN+1)+GridN] = 0.0
		for x := 1; x < GridN; x++ {
			hl := g.H[idx(x-1, y)]
			hr := g.H[idx(x, y)]
			m := faceMobility(hl, hr, p.Precursor)
			gradP := (g.Press[idx(x, y)] - g.Press[idx(x-1, y)]) * invDx
			g.FluxX[y*(GridN+1)+x] = -m*gradP + p.SlopeDrive*m
		}
	}

	// 3. Y-direction face fluxes G_{i, j+1/2} = -M * dP/dy
	for x := 0; x < GridN; x++ {
		g.FluxY[0*GridN+x] = 0.0
		g.FluxY[GridN*GridN+x] = 0.0
	}
	for y := 1; y < GridN; y++ {
		for x := 0; x < GridN; x++ {
			hb := g.H[idx(x, y-1)]
			ht := g.H[idx(x, y)]
			m := faceMobility(hb, ht, p.Precursor)
			gradP := (g.Press[idx(x, y)] - g.Press[idx(x, y-1)]) * invDx
			g.FluxY[y*GridN+x] = -m * gradP
		}
	}

	// 4. Conservative finite-volume update: h^{n+1} = h^n - dt/dx * div(Flux)
	dtOverDx := p.Dt * invDx
	for y := 0; y < GridN; y++ {
		for x := 0; x < GridN; x++ {
			fxL := g.FluxX[y*(GridN+1)+x]
			fxR := g.FluxX[y*(GridN+1)+x+1]
			fyB := g.FluxY[y*GridN+x]
			fyT := g.FluxY[(y+1)*GridN+x]
			hNew := g.H[idx(x, y)] - dtOverDx*((fxR-fxL)+(fyT-fyB))
			if hNew < 0.0 || math.IsNaN(hNew) {
				hNew = 0.0
			}
			g.HNext[idx(x, y)] = hNew
		}
	}

	for i := 0; i < GridCells; i++ {
		g.H[i] = g.HNext[i]
	}
}
