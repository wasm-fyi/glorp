package main

import "math"

var gPlanner VfhPlanner

func mix64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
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

func setupScenario(kind int) (sx, sy, stheta, gx, gy float64) {
	gPlanner.InitDefaults()
	// Outer boundary walls
	gPlanner.FillBox(0.0, 0.0, 9.6, 0.25, 1.0)
	gPlanner.FillBox(0.0, 9.35, 9.6, 9.6, 1.0)
	gPlanner.FillBox(0.0, 0.0, 0.25, 9.6, 1.0)
	gPlanner.FillBox(9.35, 0.0, 9.6, 9.6, 1.0)

	if kind == 0 {
		// Narrow doorway (1.05 m opening at y in [4.15, 5.20]) + scattered obstacles
		gPlanner.FillBox(4.4, 0.25, 4.75, 4.10, 1.0)
		gPlanner.FillBox(4.4, 5.25, 4.75, 9.35, 1.0)
		gPlanner.FillBox(2.2, 3.3, 2.75, 4.2, 0.9)
		gPlanner.FillBox(6.4, 4.8, 7.0, 5.8, 0.9)
		return 1.2, 2.0, 0.35, 8.1, 7.2
	} else if kind == 1 {
		// S-bend chicane corridor with staggered doorway baffles
		gPlanner.FillBox(3.1, 0.25, 3.45, 4.4, 1.0)
		gPlanner.FillBox(6.0, 4.1, 6.35, 9.35, 1.0)
		gPlanner.FillBox(1.8, 5.4, 2.3, 6.0, 0.85)
		gPlanner.FillBox(4.3, 2.3, 4.8, 2.9, 0.85)
		return 1.3, 1.5, 0.9, 8.0, 1.8
	}

	// Cluttered pillar hall
	pillars := [6][4]float64{
		{2.6, 2.4, 3.2, 3.0},
		{2.8, 5.5, 3.4, 6.2},
		{4.6, 3.8, 5.3, 4.6},
		{5.0, 6.6, 5.6, 7.2},
		{6.5, 2.1, 7.2, 2.9},
		{6.7, 5.0, 7.4, 5.7},
	}
	for i := 0; i < len(pillars); i++ {
		gPlanner.FillBox(pillars[i][0], pillars[i][1], pillars[i][2], pillars[i][3], 0.95)
	}
	return 1.1, 1.1, 0.5, 8.2, 8.0
}

//go:wasmexport benchmark
func benchmark() uint64 {
	checksum := uint64(14695981039346656037)

	const dt = 0.1
	const speed = 0.85
	const maxSteerRate = 1.65

	for sc := 0; sc < 3; sc++ {
		x, y, theta, gx, gy := setupScenario(sc)
		reached := false

		for step := 0; step < 260; step++ {
			distGoal := math.Hypot(gx-x, gy-y)
			if distGoal < 0.45 {
				reached = true
				break
			}

			targetAngle := math.Atan2(gy-y, gx-x)
			minClear := gPlanner.UpdateHistograms(x, y, theta)
			if minClear < gPlanner.robotRadius*0.85 {
				return 0xDEAD000100000000 | uint64(sc<<16) | uint64(step)
			}

			sec, steerDes, nCand := gPlanner.SelectSteering(theta, targetAngle)
			dTheta := steerDes - theta
			for dTheta > math.Pi {
				dTheta -= 2.0 * math.Pi
			}
			for dTheta < -math.Pi {
				dTheta += 2.0 * math.Pi
			}
			maxStepTurn := maxSteerRate * dt
			if dTheta > maxStepTurn {
				dTheta = maxStepTurn
			} else if dTheta < -maxStepTurn {
				dTheta = -maxStepTurn
			}
			theta = wrapAngle(theta + dTheta)
			x += speed * math.Cos(theta) * dt
			y += speed * math.Sin(theta) * dt

			checksum = mix64(checksum, uint64(sec))
			checksum = mix64(checksum, uint64(nCand))
			checksum = mix64(checksum, quantizeF64(x, 65536.0))
			checksum = mix64(checksum, quantizeF64(y, 65536.0))
			checksum = mix64(checksum, quantizeF64(theta, 65536.0))
			if step%8 == 0 {
				for s := 0; s < NumSectors; s += 6 {
					checksum = mix64(checksum, quantizeF64(gPlanner.primary[s], 1024.0))
					checksum = mix64(checksum, uint64(gPlanner.masked[s]))
				}
			}
		}

		if !reached {
			return 0xDEAD000200000000 | uint64(sc)
		}
	}

	return checksum
}

func main() {}
