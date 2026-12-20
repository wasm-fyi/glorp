package main

import (
	"encoding/binary"
	"math"
)

var gModel BeamModel

func makeRectSection(E, width, height, rho, roll float64) BeamSection {
	area := width * height
	iz := (width * height * height * height) / 12.0
	iy := (height * width * width * width) / 12.0
	return BeamSection{
		YoungModulus: E,
		Area:         area,
		Iy:           iy,
		Iz:           iz,
		HeightY:      0.5 * height,
		HeightZ:      0.5 * width,
		ShearFactorY: 1.5 / area,
		ShearFactorZ: 1.5 / area,
		Density:      rho,
		RollAngle:    roll,
	}
}

func hashFloat64(h *uint64, v float64, scale float64) {
	q := uint64(int64(math.Round(v * scale)))
	*h ^= q
	*h *= 1099511628211
	*h ^= *h >> 33
}

func verifyAnalyticalBenchmarks() uint64 {
	// 1. Cantilever beam with tip point load P in -Y:
	//    w(L) = -P*L^3 / (3*E*Iz), theta_z(L) = -P*L^2 / (2*E*Iz), omega1 = 1.875104^2 * sqrt(E*Iz/(rho*A*L^4))
	E := 210e9
	rho := 7850.0
	sec := makeRectSection(E, 0.08, 0.16, rho, 0.0)
	L := 4.0
	nElem := 12
	dx := L / float64(nElem)
	P := 12000.0

	gModel.Reset(nElem + 1)
	for e := 0; e < nElem; e++ {
		gModel.Elements[e] = BeamElement{Length: dx, Sec: sec}
	}
	gModel.FixClamp(0)
	gModel.PointLoads[nElem*DofPerNode+0] = -P
	if !gModel.AssembleAndSolve() {
		return 0xDEAD000200000010
	}

	expTipW := -P * L * L * L / (3.0 * E * sec.Iz)
	expTipTheta := -P * L * L / (2.0 * E * sec.Iz)
	gotTipW := gModel.U[nElem*DofPerNode+0]
	gotTipTheta := gModel.U[nElem*DofPerNode+1]
	if math.Abs(gotTipW-expTipW)/math.Abs(expTipW) > 1e-6 {
		return 0xDEAD000200000011
	}
	if math.Abs(gotTipTheta-expTipTheta)/math.Abs(expTipTheta) > 1e-6 {
		return 0xDEAD000200000012
	}
	if math.Abs(gModel.MaxMoment-P*L)/(P*L) > 1e-4 {
		return 0xDEAD000200000013
	}
	expOmega1 := (1.8751040687 * 1.8751040687) * math.Sqrt((E*sec.Iy)/(rho*sec.Area*L*L*L*L))
	if math.Abs(gModel.FundOmega1-expOmega1)/expOmega1 > 1e-3 {
		return 0xDEAD000200000014
	}

	// 2. Simply-supported beam under uniform distributed load q in -Z:
	//    w_mid = -5*q*L^4 / (384*E*Iy), M_mid = q*L^2 / 8
	nElem2 := 16
	L2 := 6.0
	dx2 := L2 / float64(nElem2)
	q := 8500.0
	gModel.Reset(nElem2 + 1)
	for e := 0; e < nElem2; e++ {
		gModel.Elements[e] = BeamElement{Length: dx2, Sec: sec, Qz0: -q, Qz1: -q}
	}
	gModel.FixPin(0)
	gModel.FixPin(nElem2)
	if !gModel.AssembleAndSolve() {
		return 0xDEAD000200000020
	}
	midNode := nElem2 / 2
	expMidW := -5.0 * q * math.Pow(L2, 4.0) / (384.0 * E * sec.Iy)
	gotMidW := gModel.U[midNode*DofPerNode+2]
	if math.Abs(gotMidW-expMidW)/math.Abs(expMidW) > 1e-5 {
		return 0xDEAD000200000021
	}
	expMidM := q * L2 * L2 / 8.0
	if math.Abs(gModel.MaxMoment-expMidM)/expMidM > 1e-3 {
		return 0xDEAD000200000022
	}
	return 0
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if errCode := verifyAnalyticalBenchmarks(); errCode != 0 {
		return errCode
	}

	var acc uint64 = 0xcbf29ce484222325

	// Run 12 multi-span continuous biaxial beam configurations (bridge decks, crane booms, skewed I-beams)
	for cfg := 0; cfg < 12; cfg++ {
		nElem := 16 + (cfg%3)*4 // 16, 20, or 24 elements (up to 100 DOFs)
		totalLen := 8.0 + 1.5*float64(cfg%4)
		dx := totalLen / float64(nElem)

		E := 69e9 + 35e9*float64(cfg%5)
		rho := 2700.0 + 1250.0*float64(cfg%4)
		roll := 0.12 * float64((cfg%5)-2)

		gModel.Reset(nElem + 1)
		for e := 0; e < nElem; e++ {
			taper := 1.0 - 0.25*(float64(e)/float64(nElem))
			w := (0.12 + 0.02*float64(cfg%3)) * taper
			ht := (0.24 + 0.03*float64((cfg+1)%4)) * taper
			sec := makeRectSection(E, w, ht, rho, roll)

			xFrac := float64(e) / float64(nElem)
			qy0 := -4200.0 * (1.0 + 0.4*math.Sin(3.14159*xFrac+float64(cfg)))
			qy1 := -4200.0 * (1.0 + 0.4*math.Sin(3.14159*(xFrac+1.0/float64(nElem))+float64(cfg)))
			qz0 := 1100.0 * math.Cos(2.0*xFrac+0.5*float64(cfg))
			qz1 := 1100.0 * math.Cos(2.0*(xFrac+1.0/float64(nElem))+0.5*float64(cfg))

			gModel.Elements[e] = BeamElement{
				Length: dx,
				Sec:    sec,
				Qy0:    qy0,
				Qy1:    qy1,
				Qz0:    qz0,
				Qz1:    qz1,
			}
		}

		// Boundary conditions: clamped or pinned left, intermediate roller/spring supports, right pin/free
		if cfg%3 == 0 {
			gModel.FixClamp(0)
			gModel.FixPin(nElem / 2)
			gModel.SpringK[(nElem)*DofPerNode+0] = 2.5e6
		} else if cfg%3 == 1 {
			gModel.FixPin(0)
			gModel.FixPin(nElem / 3)
			gModel.FixPin((2 * nElem) / 3)
			gModel.FixPin(nElem)
		} else {
			gModel.FixClamp(0)
			gModel.SpringK[(nElem/2)*DofPerNode+0] = 5.0e6
			gModel.SpringK[(nElem/2)*DofPerNode+2] = 5.0e6
		}

		// Concentrated loads & moments
		gModel.PointLoads[(nElem/2)*DofPerNode+0] -= 9500.0
		gModel.PointLoads[(nElem/2)*DofPerNode+3] += 1800.0
		gModel.PointLoads[(3*nElem/4)*DofPerNode+2] += 4200.0

		if !gModel.AssembleAndSolve() {
			return 0xDEAD000200000002 + uint64(cfg)
		}

		hashFloat64(&acc, gModel.MaxDeflY, 1e8)
		hashFloat64(&acc, gModel.MaxDeflZ, 1e8)
		hashFloat64(&acc, gModel.MaxMoment, 1e3)
		hashFloat64(&acc, gModel.MaxShear, 1e3)
		hashFloat64(&acc, gModel.MaxFlexStr, 1e-1)
		hashFloat64(&acc, gModel.MaxShearStr, 1e-1)
		hashFloat64(&acc, gModel.FundOmega1, 1e4)

		for n := 0; n <= nElem; n += 2 {
			base := n * DofPerNode
			hashFloat64(&acc, gModel.U[base+0], 1e8)
			hashFloat64(&acc, gModel.U[base+1], 1e8)
			hashFloat64(&acc, gModel.U[base+2], 1e8)
			hashFloat64(&acc, gModel.U[base+3], 1e8)
		}
	}

	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], acc)
	var finalHash uint64 = 0xcbf29ce484222325
	for i := 0; i < 8; i++ {
		finalHash ^= uint64(buf[i])
		finalHash *= 1099511628211
	}
	return finalHash
}
