package main

import "math"

type FlowKind int

const (
	FlowSolidRotation FlowKind = iota
	FlowSwirlingVortex
)

// evalVelocity evaluates divergence-free 2D velocity (u, v) on [0, 1]^2.
func evalVelocity(x, y, t, period float64, flow FlowKind) (float64, float64) {
	if flow == FlowSolidRotation {
		// Solid-body counter-clockwise rotation around (0.5, 0.5)
		const omega = 2.0 * math.Pi
		return -omega * (y - 0.5), omega * (x - 0.5)
	}
	// LeVeque (1996) time-reversing swirling deformational vortex
	sx := math.Sin(math.Pi * x)
	sy := math.Sin(math.Pi * y)
	s2x := math.Sin(2.0 * math.Pi * x)
	s2y := math.Sin(2.0 * math.Pi * y)
	cosT := math.Cos(math.Pi * t / period)
	u := -sx * sx * s2y * cosT
	v := sy * sy * s2x * cosT
	return u, v
}
