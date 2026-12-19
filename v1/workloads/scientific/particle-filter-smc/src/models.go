package main

import "math"

type ModelKind int

const (
	ModelKitagawa1D ModelKind = iota
	ModelBearingsOnly2D
	ModelStochVol1D
)

const (
	maxSteps     = 128
	maxParticles = 512
	maxStateDim  = 4
	maxObsDim    = 2
)

type StateSpaceData struct {
	Kind      ModelKind
	Dim       int
	ObsDim    int
	Steps     int
	NPart     int
	Truth     [maxSteps][maxStateDim]float64
	Obs       [maxSteps][maxObsDim]float64
	SensorX   [2]float64
	SensorY   [2]float64
}

var gData StateSpaceData

func GenerateStateSpaceData(kind ModelKind, seed uint64) *StateSpaceData {
	gData = StateSpaceData{}
	d := &gData
	d.Kind = kind
	var rng SMCPRNG
	rng.Seed(seed)

	switch kind {
	case ModelKitagawa1D:
		d.Dim = 1
		d.ObsDim = 1
		d.Steps = 120
		d.NPart = 512
		x := 0.1
		for t := 0; t < d.Steps; t++ {
			if t > 0 {
				x = 0.5*x + 25.0*x/(1.0+x*x) + 8.0*math.Cos(1.2*float64(t)) + math.Sqrt(10.0)*rng.Normal01()
			}
			y := (x*x)/20.0 + 1.0*rng.Normal01()
			d.Truth[t][0] = x
			d.Obs[t][0] = y
		}
	case ModelBearingsOnly2D:
		d.Dim = 4 // [x, y, vx, vy]
		d.ObsDim = 2
		d.Steps = 100
		d.NPart = 384
		d.SensorX = [2]float64{-30.0, 35.0}
		d.SensorY = [2]float64{-10.0, -15.0}
		state := [4]float64{-12.0, 18.0, 0.45, 0.18}
		dt := 1.0
		for t := 0; t < d.Steps; t++ {
			if t > 0 {
				ax := 0.03 * math.Sin(0.08*float64(t)) + 0.025*rng.Normal01()
				ay := -0.02 * math.Cos(0.06*float64(t)) + 0.025*rng.Normal01()
				state[0] += state[2]*dt + 0.5*ax*dt*dt
				state[1] += state[3]*dt + 0.5*ay*dt*dt
				state[2] += ax * dt
				state[3] += ay * dt
			}
			for j := 0; j < 4; j++ {
				d.Truth[t][j] = state[j]
			}
			for s := 0; s < 2; s++ {
				ang := math.Atan2(state[1]-d.SensorY[s], state[0]-d.SensorX[s])
				d.Obs[t][s] = ang + 0.035*rng.Normal01()
			}
		}
	case ModelStochVol1D:
		d.Dim = 1
		d.ObsDim = 1
		d.Steps = 120
		d.NPart = 512
		mu := -0.6
		phi := 0.96
		sigEta := 0.22
		h := mu + sigEta*rng.Normal01()
		for t := 0; t < d.Steps; t++ {
			if t > 0 {
				h = mu + phi*(h-mu) + sigEta*rng.Normal01()
			}
			// Heavy-tailed Student-t(nu=5) noise via Normal / sqrt(chi2/nu)
			chi2 := 0.0
			for k := 0; k < 5; k++ {
				z := rng.Normal01()
				chi2 += z * z
			}
			tNoise := rng.Normal01() / math.Sqrt(chi2/5.0)
			y := math.Exp(0.5*h) * tNoise
			d.Truth[t][0] = h
			d.Obs[t][0] = y
		}
	}
	return d
}

func wrapAngle(a float64) float64 {
	for a > math.Pi {
		a -= 2.0 * math.Pi
	}
	for a < -math.Pi {
		a += 2.0 * math.Pi
	}
	return a
}

func PropagateParticle(d *StateSpaceData, t int, x *[maxStateDim]float64, rng *SMCPRNG) {
	switch d.Kind {
	case ModelKitagawa1D:
		prev := x[0]
		x[0] = 0.5*prev + 25.0*prev/(1.0+prev*prev) + 8.0*math.Cos(1.2*float64(t)) + math.Sqrt(10.0)*rng.Normal01()
	case ModelBearingsOnly2D:
		dt := 1.0
		ax := 0.03*math.Sin(0.08*float64(t)) + 0.032*rng.Normal01()
		ay := -0.02*math.Cos(0.06*float64(t)) + 0.032*rng.Normal01()
		x[0] += x[2]*dt + 0.5*ax*dt*dt
		x[1] += x[3]*dt + 0.5*ay*dt*dt
		x[2] += ax * dt
		x[3] += ay * dt
	case ModelStochVol1D:
		mu := -0.6
		phi := 0.96
		sigEta := 0.22
		x[0] = mu + phi*(x[0]-mu) + sigEta*rng.Normal01()
	}
}

func LogLikelihoodParticle(d *StateSpaceData, t int, x *[maxStateDim]float64) float64 {
	switch d.Kind {
	case ModelKitagawa1D:
		pred := (x[0] * x[0]) / 20.0
		diff := d.Obs[t][0] - pred
		return -0.5 * diff * diff
	case ModelBearingsOnly2D:
		ll := 0.0
		invVar := 1.0 / (0.04 * 0.04)
		for s := 0; s < 2; s++ {
			ang := math.Atan2(x[1]-d.SensorY[s], x[0]-d.SensorX[s])
			diff := wrapAngle(d.Obs[t][s] - ang)
			ll -= 0.5 * diff * diff * invVar
		}
		return ll
	case ModelStochVol1D:
		// Student-t(nu=5) log-likelihood with scale exp(h/2)
		h := x[0]
		if h > 10.0 {
			h = 10.0
		} else if h < -10.0 {
			h = -10.0
		}
		scale2 := math.Exp(h)
		y2 := d.Obs[t][0] * d.Obs[t][0]
		return -0.5*h - 3.0*math.Log(1.0+y2/(5.0*scale2))
	}
	return 0.0
}
