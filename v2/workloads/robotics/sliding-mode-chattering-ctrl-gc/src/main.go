package main

import "math"

const (
	dtSim    = 0.002 // 500 Hz control loop
	simTicks = 1500
)

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func quantize(x float64) uint64 {
	c := clampF64(x, -250.0, 250.0)
	return uint64(int64(c * 65536.0))
}

func desiredTraj(t float64) (q1, q2, qd1, qd2, qdd1, qdd2 float64) {
	w1 := 1.8
	w2 := 2.7
	a1 := 0.75
	a2 := 0.55
	q1 = 0.4 + a1*math.Sin(w1*t)
	q2 = -0.3 + a2*math.Cos(w2*t)
	qd1 = a1 * w1 * math.Cos(w1*t)
	qd2 = -a2 * w2 * math.Sin(w2*t)
	qdd1 = -a1 * w1 * w1 * math.Sin(w1*t)
	qdd2 = -a2 * w2 * w2 * math.Cos(w2*t)
	return
}

func runEpisode(trueArm, nomArm ArmParams, cfg SmcConfig, h uint64) (newH uint64, tvU, finalErr float64) {
	st := ArmState{q1: 0.15, q2: 0.05, qd1: 0.0, qd2: 0.0}
	prevU1, prevU2 := 0.0, 0.0
	tvU = 0.0

	for tick := 0; tick < simTicks; tick++ {
		t := float64(tick) * dtSim
		r1, r2, rd1, rd2, rdd1, rdd2 := desiredTraj(t)
		u1, u2, s1, s2 := computeSmcControl(nomArm, cfg, st, r1, r2, rd1, rd2, rdd1, rdd2)

		if tick > 0 {
			tvU += math.Abs(u1-prevU1) + math.Abs(u2-prevU2)
		}
		prevU1, prevU2 = u1, u2

		// Bounded time-varying external disturbance torque
		dist1 := 1.8 * math.Sin(5.0*t)
		dist2 := 0.9 * math.Cos(7.5*t)
		if tick >= 500 && tick < 700 {
			dist1 += 2.5
			dist2 -= 1.4
		}

		st = rk4ArmStep(trueArm, st, u1, u2, dist1, dist2, dtSim)

		if (tick & 7) == 0 {
			h = mix64(h, quantize(st.q1))
			h = mix64(h, quantize(st.q2))
			h = mix64(h, quantize(s1))
			h = mix64(h, quantize(s2))
			h = mix64(h, quantize(u1))
			h = mix64(h, quantize(u2))
		}
	}

	r1End, r2End, _, _, _, _ := desiredTraj(float64(simTicks) * dtSim)
	finalErr = math.Hypot(st.q1-r1End, st.q2-r2End)
	newH = mix64(h, quantize(tvU))
	newH = mix64(newH, quantize(finalErr))
	return
}

//go:wasmexport benchmark
func benchmark() uint64 {
	nom := nominalArm()
	cfgSmooth := SmcConfig{
		lam1: 8.0, lam2: 9.0,
		k1: 12.0, k2: 6.0,
		phi1: 0.40, phi2: 0.35,
		uMax: 75.0,
		useSign: false,
	}

	// Verify boundary-layer tanh reduces chattering total variation vs discontinuous sign(s)
	heavy := nom
	heavy.m2 = nom.m2 * 1.35
	heavy.i2 = nom.i2 * 1.35
	heavy.b1 = nom.b1 * 1.25

	cfgSign := cfgSmooth
	cfgSign.useSign = true

	var h uint64 = 0xcbf29ce484222325
	_, tvSign, errSign := runEpisode(heavy, nom, cfgSign, h)
	var tvSmooth, errSmooth float64
	h, tvSmooth, errSmooth = runEpisode(heavy, nom, cfgSmooth, h)

	if tvSmooth >= 0.3*tvSign || errSmooth > 0.08 || errSign > 0.08 {
		return 0xDEAD000400000001
	}

	// Nominal payload episode
	var errNom float64
	h, _, errNom = runEpisode(nom, nom, cfgSmooth, h)
	if errNom > 0.05 {
		return 0xDEAD000400000002
	}

	// Light payload (-30% payload mass) with tighter boundary layer
	light := nom
	light.m2 = nom.m2 * 0.70
	light.i2 = nom.i2 * 0.70
	cfgTight := cfgSmooth
	cfgTight.phi1 = 0.25
	cfgTight.phi2 = 0.22
	var errLight float64
	h, _, errLight = runEpisode(light, nom, cfgTight, h)
	if errLight > 0.06 {
		return 0xDEAD000400000003
	}

	return h
}

func main() {}
