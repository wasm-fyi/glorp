package main

import "math"

const (
	GridN     = 48
	GridCells = GridN * GridN
)

type TerrainField struct {
	Height    [GridCells]float64
	InitH     [GridCells]float64
	SlopeDiff [GridCells]float64
	FluxBuf   [GridCells]float64
}

func (tf *TerrainField) InitMesaCliff() {
	cx := 0.5 * float64(GridN-1)
	cy := 0.5 * float64(GridN-1)
	for y := 0; y < GridN; y++ {
		for x := 0; x < GridN; x++ {
			dx := float64(x) - cx
			dy := float64(y) - cy
			r := math.Sqrt(dx*dx + dy*dy)
			ang := math.Atan2(dy, dx)
			rim := 11.5 + 2.2*math.Cos(3.0*ang) + 1.1*math.Sin(5.0*ang)

			var h float64
			if r < rim {
				h = 26.0 + 1.8*math.Sin(0.35*float64(x))*math.Cos(0.35*float64(y))
			} else if r < rim+3.0 {
				t := (r - rim) / 3.0
				h = 26.0*(1.0-t) + 4.0*t
			} else {
				h = 4.0 + 0.6*math.Sin(0.25*float64(x)+0.2*float64(y))
			}
			id := y*GridN + x
			tf.Height[id] = h
			tf.InitH[id] = h
			tf.SlopeDiff[id] = 0
			tf.FluxBuf[id] = 0
		}
	}
}

func (tf *TerrainField) InitFaultRidge() {
	for y := 0; y < GridN; y++ {
		for x := 0; x < GridN; x++ {
			fx := float64(x)
			fy := float64(y)
			ridge := 24.0 + 4.0*math.Sin(0.18*fx)
			var h float64
			if fy < ridge-1.5 {
				h = 22.0 + 2.5*math.Cos(0.25*fx)*math.Sin(0.2*fy)
			} else if fy < ridge+1.5 {
				t := (fy - (ridge - 1.5)) / 3.0
				h = 22.0*(1.0-t) + 3.5*t
			} else {
				h = 3.5 + 0.9*math.Sin(0.3*fx)*math.Cos(0.25*fy)
			}
			id := y*GridN + x
			tf.Height[id] = h
			tf.InitH[id] = h
			tf.SlopeDiff[id] = 0
			tf.FluxBuf[id] = 0
		}
	}
}

func (tf *TerrainField) TotalMass() float64 {
	sum := 0.0
	for i := 0; i < GridCells; i++ {
		sum += tf.Height[i]
	}
	return sum
}
