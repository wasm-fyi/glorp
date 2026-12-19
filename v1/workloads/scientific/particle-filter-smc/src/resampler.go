package main

import "math"

// NormalizeLogWeights stabilizes particle log-weights via log-sum-exp, updates
// normalized weights w[0..n-1], and returns (logMarginalInc, neff).
func NormalizeLogWeights(logW []float64, w []float64, n int) (float64, float64) {
	maxLW := logW[0]
	for i := 1; i < n; i++ {
		if logW[i] > maxLW {
			maxLW = logW[i]
		}
	}
	if math.IsInf(maxLW, -1) || math.IsNaN(maxLW) {
		inv := 1.0 / float64(n)
		for i := 0; i < n; i++ {
			w[i] = inv
			logW[i] = -math.Log(float64(n))
		}
		return -50.0, float64(n)
	}

	sumExp := 0.0
	for i := 0; i < n; i++ {
		ew := math.Exp(logW[i] - maxLW)
		w[i] = ew
		sumExp += ew
	}
	if sumExp <= 0.0 {
		inv := 1.0 / float64(n)
		for i := 0; i < n; i++ {
			w[i] = inv
			logW[i] = -math.Log(float64(n))
		}
		return -50.0, float64(n)
	}

	logNorm := maxLW + math.Log(sumExp)
	invSum := 1.0 / sumExp
	sumSq := 0.0
	for i := 0; i < n; i++ {
		wi := w[i] * invSum
		w[i] = wi
		logW[i] -= logNorm
		sumSq += wi * wi
	}
	neff := 1.0 / sumSq
	// Marginal likelihood increment log(mean(exp(logW_unnorm)))
	logMargInc := logNorm - math.Log(float64(n))
	return logMargInc, neff
}

// SystematicResample performs O(N) low-variance systematic resampling of indices.
func SystematicResample(w []float64, n int, u0 float64, ancestors []int) {
	invN := 1.0 / float64(n)
	u := u0 * invN
	cdf := w[0]
	i := 0
	for m := 0; m < n; m++ {
		target := u + float64(m)*invN
		for target > cdf && i < n-1 {
			i++
			cdf += w[i]
		}
		ancestors[m] = i
	}
}
