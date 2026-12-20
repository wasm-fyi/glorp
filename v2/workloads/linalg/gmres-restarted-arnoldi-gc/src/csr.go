package main

import "math"

const (
	maxN   = 640
	maxNNZ = 5120
)

type CSRMatrix struct {
	N       int
	NNZ     int
	RowPtr  [maxN + 1]int
	ColIdx  [maxNNZ]int
	Values  [maxNNZ]float64
	DiagIdx [maxN]int
}

type ILU0Precond struct {
	N       int
	Vals    [maxNNZ]float64
	DiagInv [maxN]float64
}

func dotVec(a, b []float64, n int) float64 {
	var s0, s1, s2, s3 float64
	i := 0
	for ; i+3 < n; i += 4 {
		s0 += a[i] * b[i]
		s1 += a[i+1] * b[i+1]
		s2 += a[i+2] * b[i+2]
		s3 += a[i+3] * b[i+3]
	}
	sum := (s0 + s1) + (s2 + s3)
	for ; i < n; i++ {
		sum += a[i] * b[i]
	}
	return sum
}

func norm2Vec(a []float64, n int) float64 {
	return math.Sqrt(dotVec(a, a, n))
}

func axpyVec(alpha float64, x, y []float64, n int) {
	for i := 0; i < n; i++ {
		y[i] += alpha * x[i]
	}
}

func scaleCopyVec(alpha float64, src, dst []float64, n int) {
	for i := 0; i < n; i++ {
		dst[i] = alpha * src[i]
	}
}

func zeroVec(x []float64, n int) {
	for i := 0; i < n; i++ {
		x[i] = 0.0
	}
}

func (a *CSRMatrix) SpMV(x, y []float64) {
	n := a.N
	for i := 0; i < n; i++ {
		start := a.RowPtr[i]
		end := a.RowPtr[i+1]
		sum := 0.0
		for k := start; k < end; k++ {
			sum += a.Values[k] * x[a.ColIdx[k]]
		}
		y[i] = sum
	}
}

func (a *CSRMatrix) Residual(b, x, r []float64) float64 {
	n := a.N
	for i := 0; i < n; i++ {
		start := a.RowPtr[i]
		end := a.RowPtr[i+1]
		ax := 0.0
		for k := start; k < end; k++ {
			ax += a.Values[k] * x[a.ColIdx[k]]
		}
		r[i] = b[i] - ax
	}
	return norm2Vec(r, n)
}

func (p *ILU0Precond) Build(a *CSRMatrix, colWork []int) {
	n := a.N
	p.N = n
	copy(p.Vals[:a.NNZ], a.Values[:a.NNZ])

	for i := 0; i < n; i++ {
		colWork[i] = -1
	}

	for i := 0; i < n; i++ {
		start := a.RowPtr[i]
		end := a.RowPtr[i+1]
		for k := start; k < end; k++ {
			colWork[a.ColIdx[k]] = k
		}

		dIdx := a.DiagIdx[i]
		for k := start; k < dIdx; k++ {
			j := a.ColIdx[k]
			dj := p.Vals[a.DiagIdx[j]]
			if math.Abs(dj) < 1e-14 {
				continue
			}
			mult := p.Vals[k] / dj
			p.Vals[k] = mult

			jStart := a.DiagIdx[j] + 1
			jEnd := a.RowPtr[j+1]
			for m := jStart; m < jEnd; m++ {
				pos := colWork[a.ColIdx[m]]
				if pos >= 0 {
					p.Vals[pos] -= mult * p.Vals[m]
				}
			}
		}

		diag := p.Vals[dIdx]
		if math.Abs(diag) < 1e-14 {
			p.DiagInv[i] = 1.0
		} else {
			p.DiagInv[i] = 1.0 / diag
		}

		for k := start; k < end; k++ {
			colWork[a.ColIdx[k]] = -1
		}
	}
}

func (p *ILU0Precond) Apply(a *CSRMatrix, rhs, z []float64) {
	n := p.N
	for i := 0; i < n; i++ {
		sum := rhs[i]
		start := a.RowPtr[i]
		dIdx := a.DiagIdx[i]
		for k := start; k < dIdx; k++ {
			sum -= p.Vals[k] * z[a.ColIdx[k]]
		}
		z[i] = sum
	}
	for i := n - 1; i >= 0; i-- {
		sum := z[i]
		dIdx := a.DiagIdx[i]
		end := a.RowPtr[i+1]
		for k := dIdx + 1; k < end; k++ {
			sum -= p.Vals[k] * z[a.ColIdx[k]]
		}
		z[i] = sum * p.DiagInv[i]
	}
}

func buildAdvectionDiffusionCSR(a *CSRMatrix, nx, ny int, kx, ky, vx, vy, react float64, b, xTrue []float64) {
	n := nx * ny
	a.N = n
	ptr := 0
	for j := 0; j < ny; j++ {
		for i := 0; i < nx; i++ {
			row := j*nx + i
			a.RowPtr[row] = ptr

			dx := kx * (1.0 + 0.30*float64((i*3+j*5)&7)/7.0)
			dy := ky * (1.0 + 0.25*float64((i*7+j*2)&7)/7.0)
			cx := vx * (1.0 + 0.2*float64(j)/float64(ny))
			cy := vy * (1.0 - 0.15*float64(i)/float64(nx))
			diag := 2.0*dx + 2.0*dy + react + math.Abs(cx) + math.Abs(cy)

			if j > 0 {
				a.ColIdx[ptr] = row - nx
				a.Values[ptr] = -dy - math.Max(cy, 0.0)
				ptr++
			}
			if i > 0 {
				a.ColIdx[ptr] = row - 1
				a.Values[ptr] = -dx - math.Max(cx, 0.0)
				ptr++
			}
			a.DiagIdx[row] = ptr
			a.ColIdx[ptr] = row
			a.Values[ptr] = diag
			ptr++
			if i+1 < nx {
				a.ColIdx[ptr] = row + 1
				a.Values[ptr] = -dx + math.Min(cx, 0.0)
				ptr++
			}
			if j+1 < ny {
				a.ColIdx[ptr] = row + nx
				a.Values[ptr] = -dy + math.Min(cy, 0.0)
				ptr++
			}
		}
	}
	a.RowPtr[n] = ptr
	a.NNZ = ptr

	for r := 0; r < n; r++ {
		ix := float64(r%nx+1) / float64(nx+1)
		iy := float64(r/nx+1) / float64(ny+1)
		xTrue[r] = math.Sin(math.Pi*ix)*math.Sin(math.Pi*iy) + 0.2*ix*(1.0-iy)
	}
	a.SpMV(xTrue, b)
}

// buildGyratorNetworkCSR builds a nonsymmetric MNA-like conductance + gyrator +
// long-range asymmetric bridge sparse system of dimension N = 2*pairs.
func buildGyratorNetworkCSR(a *CSRMatrix, pairs int, b, xTrue []float64) {
	n := 2 * pairs
	a.N = n
	ptr := 0
	for k := 0; k < pairs; k++ {
		for p := 0; p < 2; p++ {
			row := 2*k + p
			a.RowPtr[row] = ptr

			hasPrev := k > 0
			hasBridgePrev := k >= 4 && (k%4 == p)
			hasNext := k+1 < pairs
			hasBridgeNext := k+4 < pairs && ((k+4)%4 == p)

			if hasBridgePrev {
				a.ColIdx[ptr] = 2*(k-4) + p
				a.Values[ptr] = -0.35
				ptr++
			}
			if hasPrev {
				a.ColIdx[ptr] = 2*(k-1) + p
				a.Values[ptr] = -0.95 + 0.12*float64(p)
				ptr++
			}
			if p == 1 {
				// Skew gyrator coupling (row 2k+1 depends negatively on 2k)
				a.ColIdx[ptr] = 2 * k
				a.Values[ptr] = -0.85
				ptr++
			}
			a.DiagIdx[row] = ptr
			a.ColIdx[ptr] = row
			a.Values[ptr] = 3.25 + 0.25*float64(k%5)
			ptr++
			if p == 0 {
				// Opposite-sign gyrator coupling (row 2k depends positively on 2k+1)
				a.ColIdx[ptr] = 2*k + 1
				a.Values[ptr] = 0.85
				ptr++
			}
			if hasNext {
				a.ColIdx[ptr] = 2*(k+1) + p
				a.Values[ptr] = -0.75 - 0.10*float64(p)
				ptr++
			}
			if hasBridgeNext {
				a.ColIdx[ptr] = 2*(k+4) + p
				a.Values[ptr] = -0.25
				ptr++
			}
		}
	}
	a.RowPtr[n] = ptr
	a.NNZ = ptr

	for r := 0; r < n; r++ {
		sign := 1.0
		if (r & 1) == 1 {
			sign = -0.75
		}
		xTrue[r] = sign * (0.4 + 0.6*float64((r*19+3)%29)/29.0)
	}
	a.SpMV(xTrue, b)
}
