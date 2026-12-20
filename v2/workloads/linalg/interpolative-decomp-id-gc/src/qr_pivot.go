package main

import "math"

const (
	maxM = 64
	maxN = 64
)

type PivotedQRWorkspace struct {
	R        [maxN * maxM]float64 // column-major m x n copy transformed into R
	ColNorm2 [maxN]float64
	InitNorm [maxN]float64
	Perm     [maxN]int
	HouseV   [maxM]float64
}

// ColumnPivotedQR computes A * Pi = Q * R using Householder reflections with
// Businger-Golub column pivoting and norm downdating.
// A is column-major m x n. Returns numerical rank k <= maxRank.
func ColumnPivotedQR(a []float64, m, n int, relTol float64, maxRank int, ws *PivotedQRWorkspace) int {
	if maxRank > m {
		maxRank = m
	}
	if maxRank > n {
		maxRank = n
	}

	copy(ws.R[:m*n], a[:m*n])

	maxNorm2 := 0.0
	for j := 0; j < n; j++ {
		ws.Perm[j] = j
		s := 0.0
		base := j * m
		for i := 0; i < m; i++ {
			v := ws.R[base+i]
			s += v * v
		}
		ws.ColNorm2[j] = s
		ws.InitNorm[j] = s
		if s > maxNorm2 {
			maxNorm2 = s
		}
	}

	if maxNorm2 <= 1e-30 {
		return 0
	}
	tol2 := (relTol * relTol) * maxNorm2

	rank := 0
	for k := 0; k < maxRank; k++ {
		// Select pivot column with maximum remaining norm^2
		bestCol := k
		bestNorm2 := ws.ColNorm2[k]
		for j := k + 1; j < n; j++ {
			if ws.ColNorm2[j] > bestNorm2 {
				bestNorm2 = ws.ColNorm2[j]
				bestCol = j
			}
		}

		// Recompute exact norm^2 of candidate pivot if downdating drifted
		if bestNorm2 < 1e-6*ws.InitNorm[bestCol] {
			s := 0.0
			base := bestCol * m
			for i := k; i < m; i++ {
				v := ws.R[base+i]
				s += v * v
			}
			ws.ColNorm2[bestCol] = s
			bestNorm2 = s
			for j := k; j < n; j++ {
				if ws.ColNorm2[j] > bestNorm2 {
					bestNorm2 = ws.ColNorm2[j]
					bestCol = j
				}
			}
		}

		if bestNorm2 <= tol2 || bestNorm2 <= 1e-28 {
			break
		}

		// Swap columns k and bestCol
		if bestCol != k {
			baseK := k * m
			baseB := bestCol * m
			for i := 0; i < m; i++ {
				ws.R[baseK+i], ws.R[baseB+i] = ws.R[baseB+i], ws.R[baseK+i]
			}
			ws.Perm[k], ws.Perm[bestCol] = ws.Perm[bestCol], ws.Perm[k]
			ws.ColNorm2[k], ws.ColNorm2[bestCol] = ws.ColNorm2[bestCol], ws.ColNorm2[k]
			ws.InitNorm[k], ws.InitNorm[bestCol] = ws.InitNorm[bestCol], ws.InitNorm[k]
		}

		// Construct Householder vector v on R[k:m, k]
		baseK := k * m
		normX2 := 0.0
		for i := k; i < m; i++ {
			val := ws.R[baseK+i]
			ws.HouseV[i] = val
			normX2 += val * val
		}
		normX := math.Sqrt(normX2)
		if normX <= 1e-30 {
			break
		}

		alpha := normX
		if ws.HouseV[k] >= 0.0 {
			alpha = -normX
		}
		ws.HouseV[k] -= alpha

		vNorm2 := 0.0
		for i := k; i < m; i++ {
			v := ws.HouseV[i]
			vNorm2 += v * v
		}
		if vNorm2 <= 1e-30 {
			rank++
			continue
		}
		beta := 2.0 / vNorm2

		// Set column k explicitly
		ws.R[baseK+k] = alpha
		for i := k + 1; i < m; i++ {
			ws.R[baseK+i] = 0.0
		}

		// Apply Householder reflection to columns k+1 .. n-1 and downdate norms
		for j := k + 1; j < n; j++ {
			baseJ := j * m
			dot := 0.0
			for i := k; i < m; i++ {
				dot += ws.HouseV[i] * ws.R[baseJ+i]
			}
			scale := beta * dot
			for i := k; i < m; i++ {
				ws.R[baseJ+i] -= scale * ws.HouseV[i]
			}
			rki := ws.R[baseJ+k]
			nd := ws.ColNorm2[j] - rki*rki
			if nd < 0.0 {
				nd = 0.0
			}
			ws.ColNorm2[j] = nd
		}

		rank++
	}

	return rank
}
