package main

import "math"

const (
	numRows = 512
	numCols = 480
	maxNNZ  = 4608
)

type CSRMatrix struct {
	Rows   int
	Cols   int
	NNZ    int
	RowPtr [numRows + 1]int32
	ColIdx [maxNNZ]int32
	Vals   [maxNNZ]float64
}

type CSCMatrix struct {
	Rows   int
	Cols   int
	NNZ    int
	ColPtr [numCols + 1]int32
	RowIdx [maxNNZ]int32
	Vals   [maxNNZ]float64
}

func buildProceduralCSR(csr *CSRMatrix) {
	csr.Rows = numRows
	csr.Cols = numCols

	pos := 0
	for r := 0; r < numRows; r++ {
		csr.RowPtr[r] = int32(pos)
		// Generate 8 sorted distinct columns per row using modular stride + deterministic jitter
		baseCol := (r * numCols) / numRows
		var cols [8]int32
		cols[0] = int32((baseCol + 0) % numCols)
		cols[1] = int32((baseCol + 1) % numCols)
		cols[2] = int32((baseCol + 5 + (r & 3)) % numCols)
		cols[3] = int32((baseCol + 17 + ((r * 3) & 7)) % numCols)
		cols[4] = int32((baseCol + 53 + ((r * 5) & 15)) % numCols)
		cols[5] = int32((baseCol + 113 + ((r * 7) & 15)) % numCols)
		cols[6] = int32((baseCol + 229 + ((r * 11) & 31)) % numCols)
		cols[7] = int32((baseCol + 347 + ((r * 13) & 31)) % numCols)

		// Insertion sort and deduplicate
		for i := 1; i < 8; i++ {
			k := cols[i]
			j := i - 1
			for j >= 0 && cols[j] > k {
				cols[j+1] = cols[j]
				j--
			}
			cols[j+1] = k
		}

		prev := int32(-1)
		for i := 0; i < 8; i++ {
			c := cols[i]
			if c == prev {
				continue
			}
			prev = c
			csr.ColIdx[pos] = c
			diagBoost := 0.0
			if int(c) == r {
				diagBoost = 2.5
			}
			v := diagBoost + 0.45*math.Sin(0.13*float64(r+1)+0.07*float64(c+1)) + 0.25*math.Cos(0.19*float64(int(c)-r))
			csr.Vals[pos] = v
			pos++
		}
	}
	csr.RowPtr[numRows] = int32(pos)
	csr.NNZ = pos
}

// Linear-time half-count CSR -> CSC transpose using scatter workspace.
func csrToCSC(csr *CSRMatrix, csc *CSCMatrix, scatterNext []int32) {
	csc.Rows = csr.Rows
	csc.Cols = csr.Cols
	csc.NNZ = csr.NNZ

	for c := 0; c <= csc.Cols; c++ {
		csc.ColPtr[c] = 0
	}
	for k := 0; k < csr.NNZ; k++ {
		csc.ColPtr[csr.ColIdx[k]+1]++
	}
	for c := 0; c < csc.Cols; c++ {
		csc.ColPtr[c+1] += csc.ColPtr[c]
	}

	copy(scatterNext[:csc.Cols], csc.ColPtr[:csc.Cols])

	for r := 0; r < csr.Rows; r++ {
		start := int(csr.RowPtr[r])
		end := int(csr.RowPtr[r+1])
		for k := start; k < end; k++ {
			c := csr.ColIdx[k]
			dst := scatterNext[c]
			scatterNext[c] = dst + 1
			csc.RowIdx[dst] = int32(r)
			csc.Vals[dst] = csr.Vals[k]
		}
	}
}

// Linear-time half-count CSC -> CSR transpose for round-trip verification.
func cscToCSR(csc *CSCMatrix, csr *CSRMatrix, scatterNext []int32) {
	csr.Rows = csc.Rows
	csr.Cols = csc.Cols
	csr.NNZ = csc.NNZ

	for r := 0; r <= csr.Rows; r++ {
		csr.RowPtr[r] = 0
	}
	for k := 0; k < csc.NNZ; k++ {
		csr.RowPtr[csc.RowIdx[k]+1]++
	}
	for r := 0; r < csr.Rows; r++ {
		csr.RowPtr[r+1] += csr.RowPtr[r]
	}

	copy(scatterNext[:csr.Rows], csr.RowPtr[:csr.Rows])

	for c := 0; c < csc.Cols; c++ {
		start := int(csc.ColPtr[c])
		end := int(csc.ColPtr[c+1])
		for k := start; k < end; k++ {
			r := csc.RowIdx[k]
			dst := scatterNext[r]
			scatterNext[r] = dst + 1
			csr.ColIdx[dst] = int32(c)
			csr.Vals[dst] = csc.Vals[k]
		}
	}
}

// Column-oriented CSC SpMV: y = alpha * A * x + beta * y
func cscSpMV(csc *CSCMatrix, alpha float64, x []float64, beta float64, y []float64) {
	if beta == 0.0 {
		for r := 0; r < csc.Rows; r++ {
			y[r] = 0.0
		}
	} else if beta != 1.0 {
		for r := 0; r < csc.Rows; r++ {
			y[r] *= beta
		}
	}

	for c := 0; c < csc.Cols; c++ {
		ax := alpha * x[c]
		if ax == 0.0 {
			continue
		}
		start := int(csc.ColPtr[c])
		end := int(csc.ColPtr[c+1])
		for k := start; k < end; k++ {
			y[csc.RowIdx[k]] += ax * csc.Vals[k]
		}
	}
}

// Transposed CSC SpMV: z = A^T * w (computed via column dot products in CSC)
func cscSpMVTranspose(csc *CSCMatrix, w []float64, z []float64) {
	for c := 0; c < csc.Cols; c++ {
		start := int(csc.ColPtr[c])
		end := int(csc.ColPtr[c+1])
		sum := 0.0
		for k := start; k < end; k++ {
			sum += csc.Vals[k] * w[csc.RowIdx[k]]
		}
		z[c] = sum
	}
}
