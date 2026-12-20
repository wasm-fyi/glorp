package main

import "math"

// State layout: [x, y, z, vx, vy, vz, spin]
type BallisticState [7]float64

type ProjectileSpec struct {
	MassKg       float64
	DiameterM    float64
	FormFactor   float64
	MagnusCoeff  float64
	SpinDecay    float64
	InitSpeed    float64
	ElevRad      float64
	AzimRad      float64
	InitSpinRadS float64
	WindX        float64
	WindZ        float64
	WindShear    float64
	DragEnabled  bool
}

type TrajectorySummary struct {
	ID            int
	RangeM        float64
	CrossrangeM   float64
	ApogeeM       float64
	FlightTimeS   float64
	ImpactSpeedMS float64
	ImpactMach    float64
	AcceptedSteps uint32
	RejectedSteps uint32
}

// Dormand-Prince RK45 Butcher tableau coefficients
const (
	dpC2 = 1.0 / 5.0
	dpC3 = 3.0 / 10.0
	dpC4 = 4.0 / 5.0
	dpC5 = 8.0 / 9.0

	dpA21 = 1.0 / 5.0

	dpA31 = 3.0 / 40.0
	dpA32 = 9.0 / 40.0

	dpA41 = 44.0 / 45.0
	dpA42 = -56.0 / 15.0
	dpA43 = 32.0 / 9.0

	dpA51 = 19372.0 / 6561.0
	dpA52 = -25360.0 / 2187.0
	dpA53 = 64448.0 / 6561.0
	dpA54 = -212.0 / 729.0

	dpA61 = 9017.0 / 3168.0
	dpA62 = -355.0 / 33.0
	dpA63 = 46732.0 / 5247.0
	dpA64 = 49.0 / 176.0
	dpA65 = -5103.0 / 18656.0

	dpA71 = 35.0 / 384.0
	dpA73 = 500.0 / 1113.0
	dpA74 = 125.0 / 192.0
	dpA75 = -2187.0 / 6784.0
	dpA76 = 11.0 / 84.0

	// 5th-order weights minus 4th-order weights (E = b - b_hat)
	dpE1 = 71.0 / 57600.0
	dpE3 = -71.0 / 16695.0
	dpE4 = 71.0 / 1920.0
	dpE5 = -17253.0 / 339200.0
	dpE6 = 22.0 / 525.0
	dpE7 = -1.0 / 40.0
)

func evalRHS(s *BallisticState, spec *ProjectileSpec) BallisticState {
	var ds BallisticState
	y := s[1]
	vx, vy, vz := s[3], s[4], s[5]
	spin := s[6]

	ds[0] = vx
	ds[1] = vy
	ds[2] = vz

	// Gravity with altitude inverse-square correction
	rRatio := earthRad / (earthRad + math.Max(y, 0.0))
	g := isaG0 * rRatio * rRatio

	if !spec.DragEnabled {
		ds[3] = 0.0
		ds[4] = -g
		ds[5] = 0.0
		ds[6] = 0.0
		return ds
	}

	air := SampleISA(y)
	wx, wy, wz := WindAtAltitude(y, spec.WindX, spec.WindZ, spec.WindShear)
	rvx := vx - wx
	rvy := vy - wy
	rvz := vz - wz
	vRelSq := rvx*rvx + rvy*rvy + rvz*rvz
	vRel := math.Sqrt(vRelSq)

	area := 0.25 * math.Pi * spec.DiameterM * spec.DiameterM
	var ax, ay, az float64

	if vRel > 1e-6 {
		mach := vRel / air.SpeedSound
		cd := LookupMachCd(mach) * spec.FormFactor
		dragFactor := 0.5 * air.Density * area * cd * vRel / spec.MassKg
		ax -= dragFactor * rvx
		ay -= dragFactor * rvy
		az -= dragFactor * rvz

		// Magnus force aligned with (spinAxis x v_rel) where spinAxis ≈ unit velocity vector
		// Lateral drift proportional to cross-product with local up/spin nutation
		vMag := math.Sqrt(vx*vx + vy*vy + vz*vz)
		if vMag > 1e-6 && math.Abs(spin) > 1e-4 {
			ux, uy, uz := vx/vMag, vy/vMag, vz/vMag
			// Cross product u x v_rel plus small gravity-induced yaw of repose
			cx := uy*rvz - uz*rvy
			cy := uz*rvx - ux*rvz
			cz := ux*rvy - uy*rvx
			// Add steady yaw-of-repose Magnus drift perpendicular to trajectory plane
			magScale := 0.5 * air.Density * area * spec.DiameterM * spec.MagnusCoeff * spin / spec.MassKg
			ax += magScale * (cx - uz*0.08*vRel)
			ay += magScale * cy
			az += magScale * (cz + ux*0.08*vRel)
		}
	}

	ds[3] = ax
	ds[4] = ay - g
	ds[5] = az
	ds[6] = -spec.SpinDecay * air.Density * spin
	return ds
}

func addScaled2(a, k1 *BallisticState, s1 float64) BallisticState {
	var out BallisticState
	for i := 0; i < 7; i++ {
		out[i] = a[i] + s1*k1[i]
	}
	return out
}

func SolveTrajectoryDOPRI45(id int, spec *ProjectileSpec) TrajectorySummary {
	ce := math.Cos(spec.ElevRad)
	se := math.Sin(spec.ElevRad)
	ca := math.Cos(spec.AzimRad)
	sa := math.Sin(spec.AzimRad)

	state := BallisticState{
		0.0,
		0.01, // 1 cm above muzzle datum so y>0 at t=0
		0.0,
		spec.InitSpeed * ce * ca,
		spec.InitSpeed * se,
		spec.InitSpeed * ce * sa,
		spec.InitSpinRadS,
	}

	t := 0.0
	h := 0.05
	const tMax = 450.0
	const rTol = 1e-7
	const aTol = 1e-9
	const hMin = 1e-5
	const hMax = 2.0

	apogee := state[1]
	var accepted, rejected uint32

	k1 := evalRHS(&state, spec)
	prevState := state
	prevT := t

	for t < tMax && accepted < 20000 {
		if t+h > tMax {
			h = tMax - t
		}

		// Stage 2
		s2 := addScaled2(&state, &k1, h*dpA21)
		k2 := evalRHS(&s2, spec)

		// Stage 3
		var s3 BallisticState
		for i := 0; i < 7; i++ {
			s3[i] = state[i] + h*(dpA31*k1[i]+dpA32*k2[i])
		}
		k3 := evalRHS(&s3, spec)

		// Stage 4
		var s4 BallisticState
		for i := 0; i < 7; i++ {
			s4[i] = state[i] + h*(dpA41*k1[i]+dpA42*k2[i]+dpA43*k3[i])
		}
		k4 := evalRHS(&s4, spec)

		// Stage 5
		var s5 BallisticState
		for i := 0; i < 7; i++ {
			s5[i] = state[i] + h*(dpA51*k1[i]+dpA52*k2[i]+dpA53*k3[i]+dpA54*k4[i])
		}
		k5 := evalRHS(&s5, spec)

		// Stage 6
		var s6 BallisticState
		for i := 0; i < 7; i++ {
			s6[i] = state[i] + h*(dpA61*k1[i]+dpA62*k2[i]+dpA63*k3[i]+dpA64*k4[i]+dpA65*k5[i])
		}
		k6 := evalRHS(&s6, spec)

		// 5th-order candidate state (FSAL node)
		var nextState BallisticState
		for i := 0; i < 7; i++ {
			nextState[i] = state[i] + h*(dpA71*k1[i]+dpA73*k3[i]+dpA74*k4[i]+dpA75*k5[i]+dpA76*k6[i])
		}
		k7 := evalRHS(&nextState, spec)

		// Error norm
		var errSq float64
		for i := 0; i < 7; i++ {
			ei := h * (dpE1*k1[i] + dpE3*k3[i] + dpE4*k4[i] + dpE5*k5[i] + dpE6*k6[i] + dpE7*k7[i])
			sc := aTol + rTol*math.Max(math.Abs(state[i]), math.Abs(nextState[i]))
			ratio := ei / sc
			errSq += ratio * ratio
		}
		errNorm := math.Sqrt(errSq / 7.0)

		if errNorm <= 1.0 || h <= hMin {
			accepted++
			prevState = state
			prevT = t
			state = nextState
			t += h
			k1 = k7 // FSAL reuse!

			if state[1] > apogee {
				apogee = state[1]
			}

			// Check ground crossing y <= 0 after ascent/descent
			if state[1] <= 0.0 && t > 0.05 {
				// Refine exact ground impact tHit in [0, dtStep] via safeguarded Newton-Raphson + RK4
				dtStep := t - prevT
				lo := 0.0
				hi := dtStep
				dtHit := dtStep * (prevState[1] / (prevState[1] - state[1]))
				if dtHit < 0.0 || dtHit > dtStep {
					dtHit = 0.5 * dtStep
				}
				hitState := rk4Step(&prevState, spec, dtHit)
				for iter := 0; iter < 8; iter++ {
					yErr := hitState[1]
					if math.Abs(yErr) < 1e-7 {
						break
					}
					if yErr > 0.0 {
						lo = dtHit
					} else {
						hi = dtHit
					}
					vy := hitState[4]
					nextDt := dtHit - yErr/vy
					if !(nextDt > lo && nextDt < hi) || math.Abs(vy) < 1e-6 {
						nextDt = 0.5 * (lo + hi)
					}
					dtHit = nextDt
					hitState = rk4Step(&prevState, spec, dtHit)
				}
				tHit := prevT + dtHit
				air := SampleISA(0.0)
				spd := math.Sqrt(hitState[3]*hitState[3] + hitState[4]*hitState[4] + hitState[5]*hitState[5])
				rng := math.Hypot(hitState[0], hitState[2])
				return TrajectorySummary{
					ID:            id,
					RangeM:        rng,
					CrossrangeM:   hitState[2],
					ApogeeM:       apogee,
					FlightTimeS:   tHit,
					ImpactSpeedMS: spd,
					ImpactMach:    spd / air.SpeedSound,
					AcceptedSteps: accepted,
					RejectedSteps: rejected,
				}
			}

			// Adaptive step grow
			var fac float64
			if errNorm < 1e-12 {
				fac = 5.0
			} else {
				fac = 0.9 * math.Pow(errNorm, -0.2)
				if fac > 5.0 {
					fac = 5.0
				} else if fac < 0.2 {
					fac = 0.2
				}
			}
			h *= fac
			if h > hMax {
				h = hMax
			} else if h < hMin {
				h = hMin
			}
		} else {
			rejected++
			fac := 0.9 * math.Pow(errNorm, -0.25)
			if fac < 0.1 {
				fac = 0.1
			} else if fac > 0.5 {
				fac = 0.5
			}
			h *= fac
			if h < hMin {
				h = hMin
			}
		}
	}

	air := SampleISA(math.Max(state[1], 0.0))
	spd := math.Sqrt(state[3]*state[3] + state[4]*state[4] + state[5]*state[5])
	return TrajectorySummary{
		ID:            id,
		RangeM:        math.Hypot(state[0], state[2]),
		CrossrangeM:   state[2],
		ApogeeM:       apogee,
		FlightTimeS:   t,
		ImpactSpeedMS: spd,
		ImpactMach:    spd / air.SpeedSound,
		AcceptedSteps: accepted,
		RejectedSteps: rejected,
	}
}

func rk4Step(s *BallisticState, spec *ProjectileSpec, dt float64) BallisticState {
	k1 := evalRHS(s, spec)
	var s2 BallisticState
	for i := 0; i < 7; i++ {
		s2[i] = s[i] + 0.5*dt*k1[i]
	}
	k2 := evalRHS(&s2, spec)
	var s3 BallisticState
	for i := 0; i < 7; i++ {
		s3[i] = s[i] + 0.5*dt*k2[i]
	}
	k3 := evalRHS(&s3, spec)
	var s4 BallisticState
	for i := 0; i < 7; i++ {
		s4[i] = s[i] + dt*k3[i]
	}
	k4 := evalRHS(&s4, spec)
	var out BallisticState
	for i := 0; i < 7; i++ {
		out[i] = s[i] + (dt/6.0)*(k1[i]+2.0*k2[i]+2.0*k3[i]+k4[i])
	}
	return out
}
