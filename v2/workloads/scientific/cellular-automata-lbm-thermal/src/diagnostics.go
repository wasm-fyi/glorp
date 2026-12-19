package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
)

type LbmMetrics struct {
	TotalMass      float64
	KineticEnergy  float64
	NusseltNumber  float64
	Enstrophy      float64
	MaxTemp        float64
	MinTemp        float64
	FieldDigest    uint64
}

func quantI32(v, scale float64) uint32 {
	s := v * scale
	if s > 2e9 {
		s = 2e9
	} else if s < -2e9 {
		s = -2e9
	}
	return uint32(int32(math.Round(s)))
}

func (l *ThermalLBM) ComputeMetrics(alpha float64) LbmMetrics {
	var m LbmMetrics
	m.MaxTemp = -1e9
	m.MinTemp = 1e9

	var uyTSum float64
	for y := 0; y < NY; y++ {
		for x := 0; x < NX; x++ {
			idx := y*NX + x
			r := l.rho[idx]
			u := l.ux[idx]
			v := l.uy[idx]
			t := l.tmp[idx]

			m.TotalMass += r
			m.KineticEnergy += 0.5 * r * (u*u + v*v)
			uyTSum += v * t
			if t > m.MaxTemp {
				m.MaxTemp = t
			}
			if t < m.MinTemp {
				m.MinTemp = t
			}

			if x > 0 && x < NX-1 && y > 0 && y < NY-1 {
				dvdx := 0.5 * (l.uy[idx+1] - l.uy[idx-1])
				dudy := 0.5 * (l.ux[idx+NX] - l.ux[idx-NX])
				vort := dvdx - dudy
				m.Enstrophy += vort * vort
			}
		}
	}

	meanUyT := uyTSum / float64(NC)
	m.NusseltNumber = 1.0 + float64(NY)*meanUyT/(alpha*(l.tHot-l.tCold))

	h := fnv.New64a()
	var buf [16]byte
	for idx := 0; idx < NC; idx += 3 {
		binary.LittleEndian.PutUint32(buf[0:4], quantI32(l.rho[idx], 100000.0))
		binary.LittleEndian.PutUint32(buf[4:8], quantI32(l.ux[idx], 1000000.0))
		binary.LittleEndian.PutUint32(buf[8:12], quantI32(l.uy[idx], 1000000.0))
		binary.LittleEndian.PutUint32(buf[12:16], quantI32(l.tmp[idx], 100000.0))
		_, _ = h.Write(buf[:])
	}
	m.FieldDigest = h.Sum64()
	return m
}
