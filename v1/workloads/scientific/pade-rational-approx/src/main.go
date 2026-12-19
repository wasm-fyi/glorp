package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
	"math/cmplx"
)

func mixFloat(h interface{ Write([]byte) (int, error) }, v float64) {
	if v == 0.0 {
		v = 0.0
	}
	var b [8]byte
	binary.LittleEndian.PutUint64(b[:], math.Float64bits(v))
	_, _ = h.Write(b[:])
}

func runPadeBench() uint64 {
	h := fnv.New64a()

	// 1. Analytic continuation of ln(1+z) beyond |z|=1 using [7/7] Pade & Wynn-epsilon
	var logCoeffs [15]float64
	for k := 1; k <= 14; k++ {
		sign := 1.0
		if (k & 1) == 0 {
			sign = -1.0
		}
		logCoeffs[k] = sign / float64(k)
	}
	padeLog, okLog := BuildPade(logCoeffs[:], 7, 7)
	if !okLog {
		return 0xDEAD0001
	}

	realXs := [5]float64{0.8, 1.8, 3.5, 6.0, 10.0}
	for _, x := range realXs {
		approx := padeLog.EvalReal(x)
		exact := math.Log(1.0 + x)
		errAbs := math.Abs(approx - exact)
		if x <= 6.0 && errAbs > 1e-4 {
			return 0xDEAD0002
		}
		var terms [15]float64
		xp := 1.0
		for k := 1; k <= 14; k++ {
			xp *= x
			terms[k] = logCoeffs[k] * xp
		}
		wVal, wStep := WynnEpsilonReal(terms[:])
		mixFloat(h, approx)
		mixFloat(h, errAbs)
		mixFloat(h, wVal)
		mixFloat(h, wStep)
	}

	// Complex analytic continuation for ln(1+z) outside unit circle
	complexZs := [3]complex128{complex(2.0, 1.5), complex(-0.4, 2.2), complex(3.0, -2.5)}
	for _, z := range complexZs {
		pz := padeLog.EvalComplex(z)
		var cterms [15]complex128
		zp := complex(1, 0)
		for k := 1; k <= 14; k++ {
			zp *= z
			cterms[k] = complex(logCoeffs[k], 0) * zp
		}
		wz := WynnEpsilonComplex(cterms[:])
		exact := cmplx.Log(complex(1, 0) + z)
		mixFloat(h, real(pz))
		mixFloat(h, imag(pz))
		mixFloat(h, cmplx.Abs(pz-exact))
		mixFloat(h, real(wz))
		mixFloat(h, imag(wz))
	}

	// 2. Divergent Euler-Stieltjes asymptotic series: sum (-1)^n n! x^n (R=0)
	var eulerCoeffs [17]float64
	fact := 1.0
	for n := 0; n <= 16; n++ {
		if n > 0 {
			fact *= float64(n)
		}
		sign := 1.0
		if (n & 1) == 1 {
			sign = -1.0
		}
		eulerCoeffs[n] = sign * fact
	}
	padeEuler, okEuler := BuildPade(eulerCoeffs[:], 8, 8)
	if !okEuler {
		return 0xDEAD0003
	}
	for _, x := range [4]float64{0.1, 0.25, 0.5, 1.0} {
		val := padeEuler.EvalReal(x)
		var terms [17]float64
		xp := 1.0
		for n := 0; n <= 16; n++ {
			terms[n] = eulerCoeffs[n] * xp
			xp *= x
		}
		wVal, _ := WynnEpsilonReal(terms[:])
		mixFloat(h, val)
		mixFloat(h, wVal)
	}

	// 3. Analytic continuation of arctan(x) for |x| > 1 across [L/M] Pade table
	var atanCoeffs [16]float64
	for k := 0; k < 8; k++ {
		deg := 2*k + 1
		sign := 1.0
		if (k & 1) == 1 {
			sign = -1.0
		}
		atanCoeffs[deg] = sign / float64(deg)
	}
	padeAtan, okAtan := BuildPade(atanCoeffs[:], 7, 8)
	if !okAtan {
		return 0xDEAD0004
	}
	for _, x := range [4]float64{1.2, 2.5, 5.0, 12.0} {
		approx := padeAtan.EvalReal(x)
		exact := math.Atan(x)
		mixFloat(h, approx)
		mixFloat(h, math.Abs(approx-exact))
	}

	// 4. Diagonal [5/5] and super-diagonal [6/4] Pade for exp(x)
	var expCoeffs [13]float64
	invF := 1.0
	for n := 0; n <= 12; n++ {
		if n > 0 {
			invF /= float64(n)
		}
		expCoeffs[n] = invF
	}
	for m := 3; m <= 6; m++ {
		pExp, ok := BuildPade(expCoeffs[:], 12-m, m)
		if !ok {
			return 0xDEAD0005
		}
		for _, x := range [3]float64{-2.5, 1.5, 3.0} {
			v := pExp.EvalReal(x)
			mixFloat(h, v)
			mixFloat(h, math.Abs(v-math.Exp(x)))
		}
	}

	return h.Sum64()
}

//export benchmark
func benchmark() uint64 {
	return runPadeBench()
}

func main() {}
