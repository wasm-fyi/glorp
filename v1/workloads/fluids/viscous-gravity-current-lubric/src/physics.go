package main

import "math"

type FilmMetrics struct {
	TotalMass  float64
	MaxHeight  float64
	MinHeight  float64
	CenterX    float64
	CenterY    float64
	RmsRadius  float64
	WettedArea int
}

func (g *FilmGrid) Measure(dx, wetThreshold float64) FilmMetrics {
	var m FilmMetrics
	m.MinHeight = g.H[0]
	m.MaxHeight = g.H[0]

	cellArea := dx * dx
	sumH := 0.0
	sumX := 0.0
	sumY := 0.0

	for y := 0; y < GridN; y++ {
		fy := (float64(y) + 0.5) * dx
		for x := 0; x < GridN; x++ {
			fx := (float64(x) + 0.5) * dx
			h := g.H[idx(x, y)]
			if h < m.MinHeight {
				m.MinHeight = h
			}
			if h > m.MaxHeight {
				m.MaxHeight = h
			}
			if h > wetThreshold {
				m.WettedArea++
			}
			sumH += h
			sumX += h * fx
			sumY += h * fy
		}
	}

	m.TotalMass = sumH * cellArea
	if sumH > 0.0 {
		m.CenterX = sumX / sumH
		m.CenterY = sumY / sumH
	}

	sumR2 := 0.0
	for y := 0; y < GridN; y++ {
		dy := (float64(y)+0.5)*dx - m.CenterY
		for x := 0; x < GridN; x++ {
			dxp := (float64(x)+0.5)*dx - m.CenterX
			h := g.H[idx(x, y)]
			sumR2 += h * (dxp*dxp + dy*dy)
		}
	}
	if sumH > 0.0 {
		m.RmsRadius = math.Sqrt(sumR2 / sumH)
	}
	return m
}
