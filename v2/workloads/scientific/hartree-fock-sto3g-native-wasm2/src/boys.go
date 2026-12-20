package main

import "math"

// boysArray evaluates the Boys function F_m(T) = int_0^1 t^(2m) exp(-T t^2) dt
// for m = 0..maxM (with maxM <= 6).
// Uses unconditionally stable downward recursion for T < 18 and exact erf + upward
// recursion for T >= 18.
func boysArray(maxM int, T float64, out *[7]float64) {
	if T < 1.0e-10 {
		for m := 0; m <= maxM; m++ {
			fm := float64(2*m + 1)
			out[m] = 1.0/fm - T/float64(2*m+3) + 0.5*T*T/float64(2*m+5)
		}
		return
	}

	if T < 18.0 {
		// Compute F_{maxM}(T) via convergent Kummer series:
		// F_m(T) = exp(-T) * sum_{k=0}^inf (2T)^k / ((2m+1)(2m+3)...(2m+2k+1))
		expNegT := math.Exp(-T)
		denom := float64(2*maxM + 1)
		term := 1.0 / denom
		sum := term
		twoT := 2.0 * T
		for k := 1; k < 80; k++ {
			denom += 2.0
			term *= twoT / denom
			sum += term
			if term < 1.0e-16*sum {
				break
			}
		}
		out[maxM] = expNegT * sum

		// Downward recursion: F_{m-1}(T) = (2*T*F_m(T) + exp(-T)) / (2*m - 1)
		for m := maxM; m >= 1; m-- {
			out[m-1] = (twoT*out[m] + expNegT) / float64(2*m-1)
		}
		return
	}

	// Large T >= 18: upward recursion from F_0(T) = 0.5 * sqrt(pi/T) * erf(sqrt(T))
	sqrtT := math.Sqrt(T)
	expNegT := math.Exp(-T)
	inv2T := 0.5 / T
	out[0] = 0.5 * math.Sqrt(math.Pi/T) * math.Erf(sqrtT)
	for m := 0; m < maxM; m++ {
		out[m+1] = (float64(2*m+1)*out[m] - expNegT) * inv2T
	}
}
