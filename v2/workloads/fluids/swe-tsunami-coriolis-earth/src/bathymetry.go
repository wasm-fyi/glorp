package main

import "math"

const (
	NX     = 96
	NY     = 64
	NCells = NX * NY

	EarthRadius = 6371000.0        // meters
	EarthOmega  = 7.2921159e-5     // rad/s
	Gravity     = 9.80665          // m/s^2
	RhoWater    = 1025.0           // kg/m^3
	DryThresh   = 0.05             // wetting/drying threshold (m)
	ManningN    = 0.025            // bottom roughness
	TimeStep    = 60.0             // seconds (CFL ~ 0.29)
	NumSteps    = 120              // 2 hours of trans-oceanic propagation
	NumStations = 8
)

type Station struct {
	Name string
	IX   int
	IY   int
}

var Stations = [NumStations]Station{
	{Name: "Kuril-Trench", IX: 16, IY: 44},
	{Name: "Mid-Pacific-DART", IX: 42, IY: 36},
	{Name: "Hawaiian-Ridge", IX: 54, IY: 34},
	{Name: "Equatorial-Buoy", IX: 48, IY: 26},
	{Name: "Cascadia-Shelf", IX: 82, IY: 46},
	{Name: "Chile-Trench", IX: 86, IY: 12},
	{Name: "Coral-Sea", IX: 14, IY: 14},
	{Name: "Aleutian-Arc", IX: 36, IY: 54},
}

func cellIdx(i, j int) int {
	return j*NX + i
}

// buildBathymetry constructs synthetic curved-Earth Pacific bathymetry (depth > 0 is ocean, <= 0 is land)
// including a western subduction trench, mid-ocean volcanic ridge, seamounts, and continental shelves.
func (m *TsunamiModel) buildBathymetry() {
	lonMin := 135.0 * math.Pi / 180.0
	lonMax := 255.0 * math.Pi / 180.0
	latMin := -45.0 * math.Pi / 180.0
	latMax := 55.0 * math.Pi / 180.0

	m.DLambda = (lonMax - lonMin) / float64(NX)
	m.DPhi = (latMax - latMin) / float64(NY)
	m.LonMin = lonMin
	m.LatMin = latMin

	for j := 0; j < NY; j++ {
		lat := latMin + (float64(j)+0.5)*m.DPhi
		latDeg := lat * 180.0 / math.Pi
		for i := 0; i < NX; i++ {
			lon := lonMin + (float64(i)+0.5)*m.DLambda
			lonDeg := lon * 180.0 / math.Pi

			// Base abyssal ocean floor ~4500m with smooth planetary basin modulation
			depth := 4400.0 + 350.0*math.Sin(0.07*lonDeg)*math.Cos(0.08*latDeg)

			// Western subduction trench along lon ~ 146 + 0.25*lat (Kuril/Japan/Mariana arc)
			trenchLon := 146.0 + 0.22*(latDeg-25.0)
			dTrench := lonDeg - trenchLon
			if latDeg > -10.0 && latDeg < 52.0 {
				depth += 3100.0 * math.Exp(-(dTrench*dTrench)/18.0)
			}

			// Western Eurasian/Australian continental landmass (dry land: depth <= 0)
			coastW := 139.0 + 4.5*math.Sin(0.11*latDeg)
			if lonDeg < coastW {
				shelf := coastW - lonDeg
				depth = 120.0 - 180.0*shelf
			}

			// Eastern Americas coastline shelf & landmass
			coastE := 248.0 - 0.14*(latDeg-10.0) + 3.0*math.Cos(0.09*latDeg)
			if lonDeg > coastE {
				shelf := lonDeg - coastE
				depth = 160.0 - 170.0*shelf
			}

			// Mid-ocean Hawaiian-Emperor seamount chain (refractive lens)
			ridgeDist := (lonDeg - (195.0 - 0.35*(latDeg-20.0)))
			if latDeg > 10.0 && latDeg < 45.0 {
				depth -= 2600.0 * math.Exp(-(ridgeDist*ridgeDist)/22.0)
			}

			// Scattered volcanic islands / atolls
			dx1 := lonDeg - 172.0
			dy1 := latDeg + 15.0
			depth -= 4100.0 * math.Exp(-(dx1*dx1+dy1*dy1)/14.0)

			dx2 := lonDeg - 210.0
			dy2 := latDeg - 21.0
			depth -= 4600.0 * math.Exp(-(dx2*dx2+dy2*dy2)/9.0) // Hawaiian island peak

			idx := cellIdx(i, j)
			m.Bathymetry[idx] = depth
			if depth > DryThresh {
				m.WetMask[idx] = 1
			} else {
				m.WetMask[idx] = 0
			}
		}
	}
}

// initOkadaTsunamiSource injects a dipole co-seismic seafloor uplift/subsidence
// tsunami initial surface along the northwestern subduction trench.
func (m *TsunamiModel) initOkadaTsunamiSource() {
	srcLon := 148.5
	srcLat := 37.5
	strike := 32.0 * math.Pi / 180.0
	cosS := math.Cos(strike)
	sinS := math.Sin(strike)

	for j := 0; j < NY; j++ {
		latDeg := (m.LatMin + (float64(j)+0.5)*m.DPhi) * 180.0 / math.Pi
		for i := 0; i < NX; i++ {
			idx := cellIdx(i, j)
			if m.WetMask[idx] == 0 {
				m.Eta[idx] = 0
				continue
			}
			lonDeg := (m.LonMin + (float64(i)+0.5)*m.DLambda) * 180.0 / math.Pi
			dx := (lonDeg - srcLon) * math.Cos(srcLat*math.Pi/180.0)
			dy := latDeg - srcLat

			// Rotate into fault-aligned (along-strike s, dip-normal n) coordinates
			s := dx*sinS + dy*cosS
			n := dx*cosS - dy*sinS

			// Okada-like asymmetric uplift (seaward) + subsidence (landward)
			uplift := 4.8 * math.Exp(-(s*s)/28.0) * math.Exp(-((n-1.4)*(n-1.4))/4.2)
			subsid := -1.6 * math.Exp(-(s*s)/28.0) * math.Exp(-((n+1.8)*(n+1.8))/5.0)
			eta0 := uplift + subsid
			m.Eta[idx] = eta0
			m.EtaMax[idx] = math.Abs(eta0)
		}
	}
}
