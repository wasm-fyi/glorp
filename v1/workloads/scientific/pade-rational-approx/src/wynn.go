package main

import (
	"math"
	"math/cmplx"
)

const maxWynnTerms = 24

// WynnEpsilonReal applies Wynn's epsilon lozenge algorithm to partial sums s[0..n-1]
// to accelerate convergence of slowly convergent or divergent asymptotic series.
func WynnEpsilonReal(terms []float64) (best float64, lastStep float64) {
	n := len(terms)
	if n == 0 {
		return 0.0, 0.0
	}
	if n > maxWynnTerms {
		n = maxWynnTerms
	}

	var prev [maxWynnTerms + 1]float64
	var cur [maxWynnTerms + 1]float64

	// Column k=0 holds partial sums
	acc := 0.0
	for i := 0; i < n; i++ {
		acc += terms[i]
		cur[i] = acc
	}
	best = cur[n-1]

	for k := 1; k < n; k++ {
		var next [maxWynnTerms + 1]float64
		lim := n - k
		for i := 0; i < lim; i++ {
			diff := cur[i+1] - cur[i]
			if math.Abs(diff) < 1e-15 {
				// Stagnated / converged: return best even-column estimate
				return best, math.Abs(diff)
			}
			next[i] = prev[i+1] + 1.0/diff
		}
		prev = cur
		cur = next
		if (k & 1) == 0 {
			cand := cur[lim-1]
			if !math.IsNaN(cand) && !math.IsInf(cand, 0) {
				lastStep = math.Abs(cand - best)
				best = cand
			}
		}
	}
	return best, lastStep
}

// WynnEpsilonComplex accelerates complex power series partial sums outside the unit circle.
func WynnEpsilonComplex(terms []complex128) complex128 {
	n := len(terms)
	if n == 0 {
		return 0
	}
	if n > maxWynnTerms {
		n = maxWynnTerms
	}

	var prev [maxWynnTerms + 1]complex128
	var cur [maxWynnTerms + 1]complex128

	acc := complex(0, 0)
	for i := 0; i < n; i++ {
		acc += terms[i]
		cur[i] = acc
	}
	best := cur[n-1]

	for k := 1; k < n; k++ {
		var next [maxWynnTerms + 1]complex128
		lim := n - k
		for i := 0; i < lim; i++ {
			diff := cur[i+1] - cur[i]
			if cmplx.Abs(diff) < 1e-15 {
				return best
			}
			next[i] = prev[i+1] + complex(1, 0)/diff
		}
		prev = cur
		cur = next
		if (k & 1) == 0 {
			cand := cur[lim-1]
			if !cmplx.IsNaN(cand) && !cmplx.IsInf(cand) {
				best = cand
			}
		}
	}
	return best
}
