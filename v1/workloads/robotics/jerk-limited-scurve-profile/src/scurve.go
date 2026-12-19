package main

import "math"

// SegmentKnot stores the exact C^2 continuous boundary state at the start of one
// of the 7 jerk-limited cubic segments.
type SegmentKnot struct {
	t0   float64
	dt   float64
	q0   float64
	v0   float64
	a0   float64
	j    float64
}

// SCurveProfile represents a complete 7-segment time-optimal jerk-limited trajectory.
type SCurveProfile struct {
	segments [7]SegmentKnot
	totalT   float64
	qStart   float64
	qEnd     float64
	vStart   float64
	vEnd     float64
	vMax     float64
	aMax     float64
	jMax     float64
	sign     float64
	valid    bool
}

type KinematicState struct {
	Pos  float64
	Vel  float64
	Acc  float64
	Jerk float64
}

func phaseTimesAndDisp(v0, v1, vLim, aMax, jMax float64) (tj1, ta, tj2, td, dq float64) {
	dv1 := vLim - v0
	if dv1 < 0.0 {
		dv1 = 0.0
	}
	if dv1*jMax < aMax*aMax {
		tj1 = math.Sqrt(dv1 / jMax)
		ta = 2.0 * tj1
	} else {
		tj1 = aMax / jMax
		ta = tj1 + dv1/aMax
	}

	dv2 := vLim - v1
	if dv2 < 0.0 {
		dv2 = 0.0
	}
	if dv2*jMax < aMax*aMax {
		tj2 = math.Sqrt(dv2 / jMax)
		td = 2.0 * tj2
	} else {
		tj2 = aMax / jMax
		td = tj2 + dv2/aMax
	}

	dq = 0.5*(v0+vLim)*ta + 0.5*(vLim+v1)*td
	return
}

// PlanSCurve solves the 7-segment time-optimal jerk-limited trajectory from (q0, v0)
// to (q1, v1) subject to |v| <= vMax, |a| <= aMax, |j| <= jMax.
func PlanSCurve(prof *SCurveProfile, q0, q1, v0, v1, vMax, aMax, jMax float64) {
	*prof = SCurveProfile{
		qStart: q0,
		qEnd:   q1,
		vStart: v0,
		vEnd:   v1,
		vMax:   vMax,
		aMax:   aMax,
		jMax:   jMax,
	}

	if vMax <= 0.0 || aMax <= 0.0 || jMax <= 0.0 {
		return
	}

	sigma := 1.0
	if q1 < q0 {
		sigma = -1.0
	}
	prof.sign = sigma

	// Transform into canonical positive-displacement frame
	sq0 := sigma * q0
	sq1 := sigma * q1
	sv0 := sigma * v0
	sv1 := sigma * v1
	dqTarget := sq1 - sq0

	if dqTarget < 1e-12 && math.Abs(sv0-sv1) < 1e-12 && math.Abs(sv0) < 1e-12 {
		prof.valid = true
		for i := 0; i < 7; i++ {
			prof.segments[i].q0 = q0
		}
		return
	}

	vMinPeak := sv0
	if sv1 > vMinPeak {
		vMinPeak = sv1
	}

	tj1, ta, tj2, td, dqNoCruise := phaseTimesAndDisp(sv0, sv1, vMax, aMax, jMax)
	var tv float64
	vLim := vMax

	if dqNoCruise <= dqTarget {
		tv = (dqTarget - dqNoCruise) / vMax
	} else {
		tv = 0.0
		// Check if feasible at vMinPeak (if not, scale down if initial velocities are tiny/consistent)
		_, _, _, _, dqMin := phaseTimesAndDisp(sv0, sv1, vMinPeak, aMax, jMax)
		if dqMin > dqTarget+1e-9 {
			return
		}
		lo := vMinPeak
		hi := vMax
		for iter := 0; iter < 60; iter++ {
			mid := 0.5 * (lo + hi)
			_, _, _, _, dMid := phaseTimesAndDisp(sv0, sv1, mid, aMax, jMax)
			if dMid <= dqTarget {
				lo = mid
			} else {
				hi = mid
			}
		}
		vLim = 0.5 * (lo + hi)
		tj1, ta, tj2, td, _ = phaseTimesAndDisp(sv0, sv1, vLim, aMax, jMax)
	}

	// Build exact 7 segment durations and jerk values in canonical frame, then apply sigma
	var dts [7]float64
	var jerks [7]float64

	dts[0] = tj1
	dts[1] = math.Max(0.0, ta-2.0*tj1)
	dts[2] = tj1
	dts[3] = tv
	dts[4] = tj2
	dts[5] = math.Max(0.0, td-2.0*tj2)
	dts[6] = tj2

	jerks[0] = sigma * jMax
	jerks[1] = 0.0
	jerks[2] = -sigma * jMax
	jerks[3] = 0.0
	jerks[4] = -sigma * jMax
	jerks[5] = 0.0
	jerks[6] = sigma * jMax

	t := 0.0
	q := q0
	v := v0
	a := 0.0

	for i := 0; i < 7; i++ {
		dt := dts[i]
		j := jerks[i]
		prof.segments[i] = SegmentKnot{
			t0: t,
			dt: dt,
			q0: q,
			v0: v,
			a0: a,
			j:  j,
		}
		// Exact cubic integration to end of segment
		dt2 := dt * dt
		dt3 := dt2 * dt
		q = q + v*dt + 0.5*a*dt2 + (1.0/6.0)*j*dt3
		v = v + a*dt + 0.5*j*dt2
		a = a + j*dt
		t += dt
	}

	prof.totalT = t
	prof.valid = true
}

// Eval evaluates exact C^2 position, velocity, acceleration, and jerk at time t.
func (p *SCurveProfile) Eval(t float64) KinematicState {
	if !p.valid {
		return KinematicState{}
	}
	if t <= 0.0 {
		return KinematicState{Pos: p.qStart, Vel: p.vStart, Acc: 0.0, Jerk: p.segments[0].j}
	}
	if t >= p.totalT {
		return KinematicState{Pos: p.qEnd, Vel: p.vEnd, Acc: 0.0, Jerk: 0.0}
	}

	idx := 6
	for i := 0; i < 6; i++ {
		if t < p.segments[i+1].t0 {
			idx = i
			break
		}
	}
	seg := p.segments[idx]
	tau := t - seg.t0
	if tau < 0.0 {
		tau = 0.0
	} else if tau > seg.dt {
		tau = seg.dt
	}
	tau2 := tau * tau
	tau3 := tau2 * tau

	return KinematicState{
		Pos:  seg.q0 + seg.v0*tau + 0.5*seg.a0*tau2 + (1.0/6.0)*seg.j*tau3,
		Vel:  seg.v0 + seg.a0*tau + 0.5*seg.j*tau2,
		Acc:  seg.a0 + seg.j*tau,
		Jerk: seg.j,
	}
}
