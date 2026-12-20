package main

import "math"

type MotionCase struct {
	q0, q1         float64
	v0, v1         float64
	vMax, aMax, jMax float64
}

var (
	gProf SCurveProfile
	gMv   MultiAxisMove
)

func verifyProfileBounds(p *SCurveProfile, q1, v1, vMax, aMax, jMax float64) bool {
	if !p.valid {
		return false
	}
	const samples = 200
	var prevV, prevA float64
	for i := 0; i <= samples; i++ {
		t := p.totalT * float64(i) / float64(samples)
		st := p.Eval(t)
		if math.Abs(st.Vel) > vMax+1e-6 {
			return false
		}
		if math.Abs(st.Acc) > aMax+1e-6 {
			return false
		}
		if math.Abs(st.Jerk) > jMax+1e-6 {
			return false
		}
		if i > 0 {
			dt := p.totalT / float64(samples)
			if dt > 1e-9 {
				// Velocity/acceleration continuity check
				if math.Abs(st.Vel-prevV) > (aMax*dt + 1e-4) {
					return false
				}
				if math.Abs(st.Acc-prevA) > (jMax*dt + 1e-4) {
					return false
				}
			}
		}
		prevV = st.Vel
		prevA = st.Acc
	}
	endSt := p.Eval(p.totalT)
	if math.Abs(endSt.Pos-q1) > 1e-5 {
		return false
	}
	if math.Abs(endSt.Vel-v1) > 1e-5 {
		return false
	}
	if math.Abs(endSt.Acc) > 1e-5 {
		return false
	}
	return true
}

func verifySCurveInvariants() bool {
	cases := [5]MotionCase{
		// 1. Classic 7-segment full cruise + full accel
		{0.0, 2.5, 0.0, 0.0, 1.2, 3.0, 18.0},
		// 2. Short move without cruise or full accel (triangular accel)
		{0.0, 0.08, 0.0, 0.0, 1.5, 4.0, 24.0},
		// 3. Asymmetric non-zero initial & final velocities
		{-1.2, 3.8, 0.4, 0.85, 1.6, 3.5, 20.0},
		// 4. Reverse direction move
		{4.2, -1.6, -0.2, -0.5, 2.0, 5.0, 30.0},
		// 5. High-jerk wafer stage step
		{0.0, 0.45, 0.0, 0.0, 0.8, 6.0, 80.0},
	}

	for i := 0; i < len(cases); i++ {
		c := cases[i]
		PlanSCurve(&gProf, c.q0, c.q1, c.v0, c.v1, c.vMax, c.aMax, c.jMax)
		if !verifyProfileBounds(&gProf, c.q1, c.v1, c.vMax, c.aMax, c.jMax) {
			return false
		}
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifySCurveInvariants() {
		return 0xDEAD000100000001
	}

	checksum := uint64(0xcbf29ce484222325)

	// 1. Single-axis CNC / robotic joint segment suite (diverse regimes)
	suite := [8]MotionCase{
		{0.0, 3.2, 0.0, 0.0, 1.4, 3.6, 22.0},
		{3.2, 0.4, 0.0, 0.0, 1.8, 4.2, 28.0},
		{0.4, 0.52, 0.0, 0.0, 1.5, 4.0, 30.0},
		{0.0, 5.0, 0.3, 0.9, 2.2, 5.0, 25.0},
		{5.0, -2.5, -0.4, 0.0, 2.4, 6.0, 36.0},
		{-2.5, -2.35, 0.0, 0.0, 1.0, 2.5, 16.0},
		{0.0, 1.75, 0.5, 0.2, 1.6, 4.5, 45.0},
		{1.75, 0.0, 0.0, 0.0, 1.1, 2.8, 14.0},
	}

	for idx := 0; idx < len(suite); idx++ {
		c := suite[idx]
		PlanSCurve(&gProf, c.q0, c.q1, c.v0, c.v1, c.vMax, c.aMax, c.jMax)
		if !verifyProfileBounds(&gProf, c.q1, c.v1, c.vMax, c.aMax, c.jMax) {
			return 0xDEAD000200000000 | uint64(idx)
		}
		checksum = mix64(checksum, quantizeF64(gProf.totalT, 65536.0))
		const steps = 128
		for s := 0; s <= steps; s++ {
			t := gProf.totalT * float64(s) / float64(steps)
			st := gProf.Eval(t)
			checksum = hashKinematicState(checksum, st)
		}
	}

	// 2. Synchronized 3-axis Cartesian gantry pick-and-place waypoints
	waypoints := [5][3]float64{
		{0.0, 0.0, 0.0},
		{1.45, -0.82, 0.36},
		{1.45, -0.82, 0.04},
		{-0.65, 1.25, 0.42},
		{0.0, 0.0, 0.15},
	}
	vLimits := [3]float64{1.6, 1.4, 0.9}
	aLimits := [3]float64{4.2, 3.8, 3.2}
	jLimits := [3]float64{28.0, 24.0, 22.0}

	for w := 0; w+1 < len(waypoints); w++ {
		PlanSynchronized3Axis(&gMv, waypoints[w], waypoints[w+1], vLimits, aLimits, jLimits)
		if !gMv.valid {
			return 0xDEAD000300000000 | uint64(w)
		}
		checksum = mix64(checksum, quantizeF64(gMv.syncT, 65536.0))
		const steps = 96
		for s := 0; s <= steps; s++ {
			t := gMv.syncT * float64(s) / float64(steps)
			for a := 0; a < 3; a++ {
				st := gMv.axes[a].Eval(t)
				checksum = hashKinematicState(checksum, st)
			}
		}
	}

	return checksum
}

func main() {}
