package main

import "math"

const maxM = 24

type ArnoldiBasis struct {
	V [maxM + 1][maxN]float64
	H [maxM + 1][maxM]float64
	W [maxN]float64
	Z [maxN]float64
}

// ArnoldiStep performs step j of the Arnoldi process with Modified Gram-Schmidt
// and DGKS selective reorthogonalization. If usePrecond is true, applies right
// ILU(0) preconditioning z = M^{-1} v_j before computing w = A * z.
func (ab *ArnoldiBasis) ArnoldiStep(a *CSRMatrix, precond *ILU0Precond, j int, usePrecond bool) (float64, float64) {
	n := a.N
	if usePrecond {
		precond.Apply(a, ab.V[j][:n], ab.Z[:n])
		a.SpMV(ab.Z[:n], ab.W[:n])
	} else {
		a.SpMV(ab.V[j][:n], ab.W[:n])
	}

	wInit := norm2Vec(ab.W[:n], n)

	for i := 0; i <= j; i++ {
		hij := dotVec(ab.W[:n], ab.V[i][:n], n)
		ab.H[i][j] = hij
		axpyVec(-hij, ab.V[i][:n], ab.W[:n], n)
	}

	hNext := norm2Vec(ab.W[:n], n)
	if hNext < 0.5*wInit {
		for i := 0; i <= j; i++ {
			corr := dotVec(ab.W[:n], ab.V[i][:n], n)
			ab.H[i][j] += corr
			axpyVec(-corr, ab.V[i][:n], ab.W[:n], n)
		}
		hNext = norm2Vec(ab.W[:n], n)
	}

	ab.H[j+1][j] = hNext
	orthoDefect := 0.0
	if hNext > 1e-14 {
		scaleCopyVec(1.0/hNext, ab.W[:n], ab.V[j+1][:n], n)
		d0 := math.Abs(dotVec(ab.V[j+1][:n], ab.V[0][:n], n))
		dj := math.Abs(dotVec(ab.V[j+1][:n], ab.V[j][:n], n))
		if d0 > orthoDefect {
			orthoDefect = d0
		}
		if dj > orthoDefect {
			orthoDefect = dj
		}
	}
	return hNext, orthoDefect
}
