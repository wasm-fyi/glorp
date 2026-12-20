package main

type GMRESStats struct {
	Restarts       int
	TotalIters     int
	InitResNorm    float64
	FinalResNorm   float64
	RelRes         float64
	MaxOrthoDefect float64
	Converged      bool
}

type GMRESWorkspace struct {
	Basis   ArnoldiBasis
	Givens  GivensHessenberg
	Precond ILU0Precond
	R       [maxN]float64
	Update  [maxN]float64
	TmpZ    [maxN]float64
	ColWork [maxN]int
}

func SolveGMRES(
	ws *GMRESWorkspace,
	a *CSRMatrix,
	b, x []float64,
	restartM int,
	maxIters int,
	relTol float64,
	usePrecond bool,
) GMRESStats {
	n := a.N
	m := restartM
	if m > maxM {
		m = maxM
	}

	var stats GMRESStats
	if usePrecond {
		ws.Precond.Build(a, ws.ColWork[:n])
	}

	bNorm := norm2Vec(b, n)
	if bNorm < 1e-30 {
		bNorm = 1.0
	}

	rNorm := a.Residual(b, x, ws.R[:n])
	stats.InitResNorm = rNorm
	stats.FinalResNorm = rNorm
	stats.RelRes = rNorm / bNorm
	if stats.RelRes <= relTol {
		stats.Converged = true
		return stats
	}

	for stats.TotalIters < maxIters {
		stats.Restarts++
		scaleCopyVec(1.0/rNorm, ws.R[:n], ws.Basis.V[0][:n], n)

		for i := 0; i <= m; i++ {
			for j := 0; j < m; j++ {
				ws.Basis.H[i][j] = 0.0
			}
		}
		ws.Givens.Reset(rNorm, m)

		jDone := 0
		for j := 0; j < m && stats.TotalIters < maxIters; j++ {
			stats.TotalIters++
			hNext, ortho := ws.Basis.ArnoldiStep(a, &ws.Precond, j, usePrecond)
			if ortho > stats.MaxOrthoDefect {
				stats.MaxOrthoDefect = ortho
			}

			estRes := ws.Givens.ApplyColumnRotations(&ws.Basis.H, j)
			jDone = j + 1
			if estRes/bNorm <= relTol || hNext <= 1e-14 {
				break
			}
		}

		ws.Givens.BackSubstituteR(&ws.Basis.H, jDone)

		zeroVec(ws.Update[:n], n)
		for j := 0; j < jDone; j++ {
			axpyVec(ws.Givens.Y[j], ws.Basis.V[j][:n], ws.Update[:n], n)
		}

		if usePrecond {
			ws.Precond.Apply(a, ws.Update[:n], ws.TmpZ[:n])
			axpyVec(1.0, ws.TmpZ[:n], x, n)
		} else {
			axpyVec(1.0, ws.Update[:n], x, n)
		}

		rNorm = a.Residual(b, x, ws.R[:n])
		stats.FinalResNorm = rNorm
		stats.RelRes = rNorm / bNorm
		if stats.RelRes <= relTol || rNorm < 1e-30 {
			stats.Converged = true
			break
		}
	}
	return stats
}
