package main

import "math"

// MultiAxisMove synchronizes 3 independent Cartesian/joint axes to arrive simultaneously
// at the slowest axis duration using velocity-bound bisection.
type MultiAxisMove struct {
	axes   [3]SCurveProfile
	syncT  float64
	valid  bool
}

var gCand SCurveProfile

func PlanSynchronized3Axis(
	mv *MultiAxisMove,
	q0, q1 [3]float64,
	vMax, aMax, jMax [3]float64,
) {
	mv.valid = false
	maxT := 0.0
	for a := 0; a < 3; a++ {
		PlanSCurve(&mv.axes[a], q0[a], q1[a], 0.0, 0.0, vMax[a], aMax[a], jMax[a])
		if !mv.axes[a].valid {
			return
		}
		if mv.axes[a].totalT > maxT {
			maxT = mv.axes[a].totalT
		}
	}
	mv.syncT = maxT

	// Stretch faster axes cleanly by scaling down their vMax until totalT matches maxT
	for a := 0; a < 3; a++ {
		dq := math.Abs(q1[a] - q0[a])
		if dq < 1e-12 || math.Abs(mv.axes[a].totalT-maxT) < 1e-7 {
			continue
		}
		lo := 1e-5
		hi := vMax[a]
		for iter := 0; iter < 48; iter++ {
			mid := 0.5 * (lo + hi)
			PlanSCurve(&gCand, q0[a], q1[a], 0.0, 0.0, mid, aMax[a], jMax[a])
			if gCand.valid && gCand.totalT > maxT {
				lo = mid
			} else {
				hi = mid
			}
		}
		PlanSCurve(&gCand, q0[a], q1[a], 0.0, 0.0, 0.5*(lo+hi), aMax[a], jMax[a])
		if gCand.valid {
			mv.axes[a] = gCand
		}
	}

	mv.valid = true
}

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func quantizeF64(x, scale float64) uint64 {
	if x > 1e6 {
		x = 1e6
	} else if x < -1e6 {
		x = -1e6
	}
	return uint64(int64(math.Round(x * scale)))
}

func hashKinematicState(h uint64, s KinematicState) uint64 {
	h = mix64(h, quantizeF64(s.Pos, 65536.0))
	h = mix64(h, quantizeF64(s.Vel, 65536.0))
	h = mix64(h, quantizeF64(s.Acc, 16384.0))
	h = mix64(h, quantizeF64(s.Jerk, 1024.0))
	return h
}
