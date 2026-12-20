package main

import "math"

const (
	GridW      = 48
	GridH      = 32
	CellSize   = float32(0.14)
	DomainW    = float32(GridW) * CellSize
	DomainH    = float32(GridH) * CellSize
	SmoothH    = float32(0.28) // 2 * CellSize
	NumFluid   = 384
	RestDens   = float32(10.5)
	Stiffness  = float32(18.0)
	ViscCoeff  = float32(0.12)
	GravityY   = float32(-9.81)
	Dt         = float32(0.0085)
)

type FluidParticle struct {
	X, Y   float32
	Vx, Vy float32
	Ax, Ay float32
	Nx, Ny float32
	Dens   float32
	Press  float32
	Curv   float32
	ColorF float32
}

type FluidWorld struct {
	Particles [NumFluid]FluidParticle
	CellHead  [GridW * GridH]int32
	PartNext  [NumFluid]int32
	BedHeight [GridW]float32
}

func clampF32(v, lo, hi float32) float32 {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func sqrtF32(x float32) float32 {
	if x <= 0 {
		return 0
	}
	return float32(math.Sqrt(float64(x)))
}

// Ihmsen symmetric attenuation kernel W(r, h) = 1 - r/h for r < h
func ihmsenWeight(dist, h float32) float32 {
	if dist >= h || dist < 0 {
		return 0
	}
	return 1.0 - dist/h
}

func seabedElevation(x float32) float32 {
	// Gently sloping shoaling beach starting around x = 2.6
	if x <= 2.4 {
		return 0.14
	}
	t := (x - 2.4) / (DomainW - 2.4)
	return 0.14 + 1.15*t*t
}

func (w *FluidWorld) InitWave() {
	for c := 0; c < GridW; c++ {
		xc := (float32(c) + 0.5) * CellSize
		w.BedHeight[c] = seabedElevation(xc)
	}

	// Build a steep plunging wave packet moving right (+x) onto the shoaling slope
	cols := 32
	rows := NumFluid / cols // 12 layers
	idx := 0
	for c := 0; c < cols; c++ {
		fx := float32(c) / float32(cols-1)
		xBase := 0.25 + fx*3.65
		bed := seabedElevation(xBase)

		// Solitary-like asymmetric steep wave crest centered near x = 1.85
		dx := xBase - 1.85
		crest := float32(math.Exp(float64(-dx * dx * 1.45)))
		// Asymmetric forward steepening
		skew := float32(0.0)
		if dx > 0 {
			skew = -0.22 * dx * crest
		}
		surfH := bed + 0.95 + 1.05*crest + skew

		for r := 0; r < rows; r++ {
			fy := (float32(r) + 0.5) / float32(rows)
			py := bed + 0.05 + fy*(surfH-bed-0.05)
			px := xBase + 0.16*crest*fy // forward-tilted crest

			// Plunging orbital velocity: faster near crest top
			vx := 1.45 + 2.65*crest*(0.45+0.85*fy)
			vy := -0.45 * dx * crest * fy

			w.Particles[idx] = FluidParticle{
				X: px, Y: py,
				Vx: vx, Vy: vy,
			}
			idx++
		}
	}
}

func (w *FluidWorld) RebuildSpatialHash() {
	for i := range w.CellHead {
		w.CellHead[i] = -1
	}
	invCell := 1.0 / CellSize
	for i := 0; i < NumFluid; i++ {
		cx := int32(w.Particles[i].X * invCell)
		cy := int32(w.Particles[i].Y * invCell)
		if cx < 0 {
			cx = 0
		} else if cx >= GridW {
			cx = GridW - 1
		}
		if cy < 0 {
			cy = 0
		} else if cy >= GridH {
			cy = GridH - 1
		}
		cell := cy*GridW + cx
		w.PartNext[i] = w.CellHead[cell]
		w.CellHead[cell] = int32(i)
	}
}

func (w *FluidWorld) StepFluid() {
	w.RebuildSpatialHash()
	invCell := 1.0 / CellSize
	h := SmoothH
	h2 := h * h

	// 1. Compute local SPH density, pressure, and smoothed color-field gradient (surface normal)
	for i := 0; i < NumFluid; i++ {
		pi := &w.Particles[i]
		cx := int32(pi.X * invCell)
		cy := int32(pi.Y * invCell)

		dens := float32(0)
		gx := float32(0)
		gy := float32(0)

		for oy := int32(-2); oy <= 2; oy++ {
			ny := cy + oy
			if ny < 0 || ny >= GridH {
				continue
			}
			for ox := int32(-2); ox <= 2; ox++ {
				nx := cx + ox
				if nx < 0 || nx >= GridW {
					continue
				}
				j := w.CellHead[ny*GridW+nx]
				for j >= 0 {
					pj := &w.Particles[j]
					dx := pi.X - pj.X
					dy := pi.Y - pj.Y
					r2 := dx*dx + dy*dy
					if r2 < h2 {
						r := sqrtF32(r2)
						q := 1.0 - r/h
						dens += q * q
						if r > 1e-5 {
							// Gradient points away from neighbors -> outward surface normal
							wGrad := q / r
							gx += dx * wGrad
							gy += dy * wGrad
						}
					}
					j = w.PartNext[j]
				}
			}
		}

		pi.Dens = dens
		if dens > RestDens {
			pi.Press = Stiffness * (dens - RestDens)
		} else {
			pi.Press = 0
		}
		nLen := sqrtF32(gx*gx + gy*gy)
		if nLen > 1e-4 {
			pi.Nx = gx / nLen
			pi.Ny = gy / nLen
		} else {
			pi.Nx = 0
			pi.Ny = 1
		}
		pi.ColorF = nLen
	}

	// 2. Pressure + viscosity acceleration + surface curvature estimation
	for i := 0; i < NumFluid; i++ {
		pi := &w.Particles[i]
		cx := int32(pi.X * invCell)
		cy := int32(pi.Y * invCell)

		ax := float32(0)
		ay := GravityY
		curv := float32(0)

		for oy := int32(-2); oy <= 2; oy++ {
			ny := cy + oy
			if ny < 0 || ny >= GridH {
				continue
			}
			for ox := int32(-2); ox <= 2; ox++ {
				nx := cx + ox
				if nx < 0 || nx >= GridW {
					continue
				}
				j := w.CellHead[ny*GridW+nx]
				for j >= 0 {
					if int(j) != i {
						pj := &w.Particles[j]
						dx := pi.X - pj.X
						dy := pi.Y - pj.Y
						r2 := dx*dx + dy*dy
						if r2 < h2 && r2 > 1e-8 {
							r := sqrtF32(r2)
							q := 1.0 - r/h
							invR := 1.0 / r
							// Pressure force
							pTerm := 0.5 * (pi.Press + pj.Press) * q * invR
							ax += dx * pTerm
							ay += dy * pTerm
							// Viscosity
							vTerm := ViscCoeff * q
							ax += (pj.Vx - pi.Vx) * vTerm
							ay += (pj.Vy - pi.Vy) * vTerm
							// Surface curvature metric (Ihmsen eq. 4):
							// (1 - n_i . n_j) * W_ij when (x_j - x_i) . n_i < 0 (convex crest)
							proj := (-dx)*pi.Nx + (-dy)*pi.Ny
							if proj <= 0.05*h {
								ndot := pi.Nx*pj.Nx + pi.Ny*pj.Ny
								curv += (1.0 - ndot) * q
							}
						}
					}
					j = w.PartNext[j]
				}
			}
		}

		pi.Ax = ax
		pi.Ay = ay
		pi.Curv = curv
	}

	// 3. Symplectic Euler integrate & seabed / wall collisions
	for i := 0; i < NumFluid; i++ {
		pi := &w.Particles[i]
		pi.Vx = clampF32(pi.Vx+pi.Ax*Dt, -12.0, 12.0)
		pi.Vy = clampF32(pi.Vy+pi.Ay*Dt, -12.0, 12.0)
		pi.X += pi.Vx * Dt
		pi.Y += pi.Vy * Dt

		if pi.X < 0.08 {
			pi.X = 0.08
			if pi.Vx < 0 {
				pi.Vx = -0.35 * pi.Vx
			}
		} else if pi.X > DomainW-0.08 {
			pi.X = DomainW - 0.08
			if pi.Vx > 0 {
				pi.Vx = -0.35 * pi.Vx
			}
		}

		bed := seabedElevation(pi.X) + 0.04
		if pi.Y < bed {
			pi.Y = bed
			if pi.Vy < 0 {
				pi.Vy = -0.22 * pi.Vy
			}
			pi.Vx *= 0.96
		} else if pi.Y > DomainH-0.08 {
			pi.Y = DomainH - 0.08
			if pi.Vy > 0 {
				pi.Vy = 0
			}
		}
	}
}
