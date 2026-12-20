package main

import "math"

type LimiterKind int

const (
	LimiterVanLeer LimiterKind = iota
	LimiterMC
	LimiterMinmod
)

// tvdSlope computes the TVD-limited cell difference dq given left diff dl = q_i - q_{i-1}
// and right diff dr = q_{i+1} - q_i.
func tvdSlope(dl, dr float64, kind LimiterKind) float64 {
	if dl*dr <= 0.0 {
		return 0.0
	}
	switch kind {
	case LimiterVanLeer:
		return (2.0 * dl * dr) / (dl + dr)
	case LimiterMC:
		dc := 0.5 * (dl + dr)
		if dl > 0.0 {
			m := 2.0 * math.Min(dl, dr)
			return math.Min(dc, m)
		}
		m := 2.0 * math.Max(dl, dr)
		return math.Max(dc, m)
	default:
		if dl > 0.0 {
			return math.Min(dl, dr)
		}
		return math.Max(dl, dr)
	}
}
