package main

import "math"

const (
	GridW    = 128
	GridH    = 128
	GridSize = GridW * GridH
)

var (
	gNoise [GridSize]float64
	gVx    [GridSize]float64
	gVy    [GridSize]float64
	gLic1  [GridSize]float64
	gLic2  [GridSize]float64
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

// initNoiseAndField generates a high-contrast white-noise texture and a
// multi-vortex + saddle + Taylor-Green 2D incompressible-like vector field.
func initNoiseAndField() {
	rng := uint64(0x243f6a8885a308d3)
	for i := 0; i < GridSize; i++ {
		r := splitmix64(&rng)
		// High-contrast quasi-binary + gray noise enhances LIC streak definition
		val := float64(r&0xffff) / 65535.0
		if val < 0.35 {
			gNoise[i] = 0.08
		} else if val > 0.65 {
			gNoise[i] = 0.92
		} else {
			gNoise[i] = val
		}
	}

	// Vortex centers in [0, 1]^2
	cx := [4]float64{0.28, 0.72, 0.35, 0.70}
	cy := [4]float64{0.32, 0.28, 0.74, 0.72}
	gamma := [4]float64{1.2, -1.0, -0.9, 1.35}

	for y := 0; y < GridH; y++ {
		ny := (float64(y) + 0.5) / float64(GridH)
		for x := 0; x < GridW; x++ {
			nx := (float64(x) + 0.5) / float64(GridW)

			// Base Taylor-Green + shear background
			vx := 0.35*math.Sin(math.Pi*nx*2.0)*math.Cos(math.Pi*ny*2.0) + 0.15*(ny-0.5)
			vy := -0.35*math.Cos(math.Pi*nx*2.0)*math.Sin(math.Pi*ny*2.0) + 0.12*math.Sin(math.Pi*nx)

			// Superpose Rankine-like vortices
			for k := 0; k < 4; k++ {
				dx := nx - cx[k]
				dy := ny - cy[k]
				r2 := dx*dx + dy*dy + 0.008
				vx += -gamma[k] * dy / (r2 * 18.0)
				vy += gamma[k] * dx / (r2 * 18.0)
			}

			idx := y*GridW + x
			gVx[idx] = vx
			gVy[idx] = vy
		}
	}
}

func sampleBilinear(buf *[GridSize]float64, x, y float64) float64 {
	if x < 0.0 {
		x = 0.0
	} else if x > float64(GridW-1) {
		x = float64(GridW - 1)
	}
	if y < 0.0 {
		y = 0.0
	} else if y > float64(GridH-1) {
		y = float64(GridH - 1)
	}

	x0 := int(x)
	y0 := int(y)
	x1 := x0 + 1
	y1 := y0 + 1
	if x1 >= GridW {
		x1 = GridW - 1
	}
	if y1 >= GridH {
		y1 = GridH - 1
	}

	fx := x - float64(x0)
	fy := y - float64(y0)
	i00 := y0*GridW + x0
	i10 := y0*GridW + x1
	i01 := y1*GridW + x0
	i11 := y1*GridW + x1

	top := buf[i00]*(1.0-fx) + buf[i10]*fx
	bot := buf[i01]*(1.0-fx) + buf[i11]*fx
	return top*(1.0-fy) + bot*fy
}

func sampleUnitDir(x, y, sign float64) (float64, float64, bool) {
	vx := sampleBilinear(&gVx, x, y) * sign
	vy := sampleBilinear(&gVy, x, y) * sign
	mag2 := vx*vx + vy*vy
	if mag2 < 1e-12 {
		return 0.0, 0.0, false
	}
	inv := 1.0 / math.Sqrt(mag2)
	return vx * inv, vy * inv, true
}
