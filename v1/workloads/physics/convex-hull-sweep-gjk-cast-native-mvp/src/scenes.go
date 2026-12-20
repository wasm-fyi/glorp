package main

import "math"

const (
	NumHulls = 8
	NumCases = 120
)

type SweepCase struct {
	HullA  int
	HullB  int
	PoseA  Pose
	DeltaA Vec3
	PoseB  Pose
	DeltaB Vec3
}

var (
	gHulls     [NumHulls]ConvexHull
	gCases     [NumCases]SweepCase
	gCasesWork [NumCases]SweepCase
	gResults   [NumCases]SweepResult
)

func initScene() {
	initBoxHull(&gHulls[0], 0.5, 0.5, 0.5)
	initBoxHull(&gHulls[1], 0.15, 1.2, 1.2)
	initFibonacciPolyHull(&gHulls[2], 24, 0.55, 0.45, 0.65)
	initFibonacciPolyHull(&gHulls[3], 30, 0.35, 0.85, 0.35)
	initFrustumHull(&gHulls[4], 0.7, 0.25, 0.6, 8)
	initFrustumHull(&gHulls[5], 0.5, 0.5, 0.9, 6)
	initSkewedTetraHull(&gHulls[6], 0.75)
	initBoxHull(&gHulls[7], 0.9, 0.2, 0.3)

	// Deterministic LCG
	seed := uint32(0x9E3779B9)
	randF := func() float64 {
		seed = seed*1664525 + 1013904223
		return float64(seed>>8) / 16777216.0
	}

	// Case 0: Exact analytical box-vs-box sweep (distance 3.0, deltaA = +6.0 -> lambda = 0.5)
	gCases[0] = SweepCase{
		HullA:  0,
		HullB:  0,
		PoseA:  Pose{Pos: Vec3{-3.0, 0, 0}, Rot: Quat{0, 0, 0, 1}},
		DeltaA: Vec3{6.0, 0, 0},
		PoseB:  Pose{Pos: Vec3{1.0, 0, 0}, Rot: Quat{0, 0, 0, 1}},
		DeltaB: Vec3{0, 0, 0},
	}

	// Case 1: Guaranteed parallel miss
	gCases[1] = SweepCase{
		HullA:  0,
		HullB:  0,
		PoseA:  Pose{Pos: Vec3{-3.0, 2.5, 0}, Rot: Quat{0, 0, 0, 1}},
		DeltaA: Vec3{8.0, 0, 0},
		PoseB:  Pose{Pos: Vec3{1.0, 0, 0}, Rot: Quat{0, 0, 0, 1}},
		DeltaB: Vec3{0, 0, 0},
	}

	// Case 2: Initial overlap (lambda = 0)
	gCases[2] = SweepCase{
		HullA:  2,
		HullB:  3,
		PoseA:  Pose{Pos: Vec3{0.1, 0.1, 0}, Rot: QuatFromAxisAngle(Vec3{0, 1, 0}, 0.4)},
		DeltaA: Vec3{2.0, -1.0, 0.5},
		PoseB:  Pose{Pos: Vec3{0.2, 0.0, 0.1}, Rot: QuatFromAxisAngle(Vec3{1, 0, 1}, 0.7)},
		DeltaB: Vec3{-0.5, 0.2, 0},
	}

	for i := 3; i < NumCases; i++ {
		hA := i % NumHulls
		hB := (i*5 + 3) % NumHulls
		miss := (i % 5) == 4
		yOff := (randF() - 0.5) * 0.7
		if miss {
			yOff = 2.6 + randF()*1.2
		}
		ax1 := Vec3{randF() - 0.5, randF() - 0.5, randF() - 0.5}
		if ax1.LenSq() < 1e-6 {
			ax1 = Vec3{0, 1, 0}
		}
		ax2 := Vec3{randF() - 0.5, randF() - 0.5, randF() - 0.5}
		if ax2.LenSq() < 1e-6 {
			ax2 = Vec3{1, 0, 0}
		}
		gCases[i] = SweepCase{
			HullA: hA,
			HullB: hB,
			PoseA: Pose{
				Pos: Vec3{-2.2 - randF()*2.5, yOff, (randF() - 0.5) * 0.6},
				Rot: QuatFromAxisAngle(ax1, randF()*math.Pi*2.0),
			},
			DeltaA: Vec3{4.5 + randF()*5.0, (randF() - 0.5) * 0.8, (randF() - 0.5) * 0.8},
			PoseB: Pose{
				Pos: Vec3{0.8 + randF()*1.2, (randF() - 0.5) * 0.3, (randF() - 0.5) * 0.3},
				Rot: QuatFromAxisAngle(ax2, randF()*math.Pi*2.0),
			},
			DeltaB: Vec3{-randF() * 1.5, (randF() - 0.5) * 0.5, (randF() - 0.5) * 0.5},
		}
	}
}
