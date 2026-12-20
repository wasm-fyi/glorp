package main

import "math"

const (
	Nx      = 4
	Nu      = 2
	Horizon = 12
	NVars   = (Horizon+1)*Nx + Horizon*Nu // 52 + 24 = 76
	NEq     = (Horizon + 1) * Nx          // 52
	NConstr = NEq + NVars                 // 128
	KktDim  = NVars + NConstr             // 204
	MaxLnnz = 22000
)

// SparseLDLT stores a compressed sparse lower-triangular factor L (unit diagonal)
// and diagonal D / inverse diagonal D^{-1} for quasi-definite KKT linear systems.
type SparseLDLT struct {
	dim    int
	rowPtr [KktDim + 1]int32
	colIdx [MaxLnnz]int32
	lVal   [MaxLnnz]float64
	dVal   [KktDim]float64
	dInv   [KktDim]float64
	work   [KktDim]float64
}

// FactorizeDense computes a sparse LDL^T factorization from a symmetric dense KKT matrix.
// Only nonzeros above threshold 1e-13 are stored in L so ADMM solves are fast.
func (s *SparseLDLT) FactorizeDense(kkt *[KktDim * KktDim]float64, dim int) bool {
	s.dim = dim
	nnz := int32(0)
	s.rowPtr[0] = 0

	for i := 0; i < dim; i++ {
		for j := 0; j < i; j++ {
			s.work[j] = kkt[i*dim+j]
		}
		for j := 0; j < i; j++ {
			sum := s.work[j]
			start := s.rowPtr[j]
			end := s.rowPtr[j+1]
			for p := start; p < end; p++ {
				k := s.colIdx[p]
				sum -= s.work[k] * s.dVal[k] * s.lVal[p]
			}
			s.work[j] = sum * s.dInv[j]
		}

		diag := kkt[i*dim+i]
		for j := 0; j < i; j++ {
			lj := s.work[j]
			if math.Abs(lj) > 1e-13 {
				if nnz >= MaxLnnz {
					return false
				}
				s.colIdx[nnz] = int32(j)
				s.lVal[nnz] = lj
				nnz++
				diag -= lj * lj * s.dVal[j]
			}
		}
		s.rowPtr[i+1] = nnz

		// Quasi-definite regularization guard (same principle as QDLDL in OSQP)
		if math.Abs(diag) < 1e-9 {
			if i < NVars {
				diag = 1e-7
			} else {
				diag = -1e-7
			}
		}
		s.dVal[i] = diag
		s.dInv[i] = 1.0 / diag
	}
	return true
}

// Solve solves L D L^T x = b in-place into x.
func (s *SparseLDLT) Solve(b *[KktDim]float64, x *[KktDim]float64) {
	dim := s.dim
	for i := 0; i < dim; i++ {
		sum := b[i]
		start := s.rowPtr[i]
		end := s.rowPtr[i+1]
		for p := start; p < end; p++ {
			sum -= s.lVal[p] * x[s.colIdx[p]]
		}
		x[i] = sum
	}
	for i := 0; i < dim; i++ {
		x[i] *= s.dInv[i]
	}
	for i := dim - 1; i >= 0; i-- {
		xi := x[i]
		if xi == 0 {
			continue
		}
		start := s.rowPtr[i]
		end := s.rowPtr[i+1]
		for p := start; p < end; p++ {
			x[s.colIdx[p]] -= s.lVal[p] * xi
		}
	}
}
