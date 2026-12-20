package main

import "math"

// MNASolver holds preallocated dense/row-backed LU buffers and zero-allocation workspaces.
type MNASolver struct {
	n   int
	mat [maxMNA][maxMNA]float64
	rhs [maxMNA]float64
	sol [maxMNA]float64
	x0  [maxMNA]float64
}

func (s *MNASolver) zeroSystem(n int) {
	s.n = n
	for i := 0; i < n; i++ {
		s.rhs[i] = 0.0
		row := s.mat[i][:n]
		for j := 0; j < n; j++ {
			row[j] = 0.0
		}
	}
}

func (s *MNASolver) stampMatrix(r, c int, v float64) {
	if r >= 0 && c >= 0 {
		s.mat[r][c] += v
	}
}

func (s *MNASolver) stampRHS(r int, v float64) {
	if r >= 0 {
		s.rhs[r] += v
	}
}

func (s *MNASolver) stampConductance(n1, n2 int, g float64) {
	if n1 > 0 {
		s.mat[n1-1][n1-1] += g
		if n2 > 0 {
			s.mat[n1-1][n2-1] -= g
		}
	}
	if n2 > 0 {
		s.mat[n2-1][n2-1] += g
		if n1 > 0 {
			s.mat[n2-1][n1-1] -= g
		}
	}
}

func (s *MNASolver) stampCurrentSource(nPos, nNeg int, iVal float64) {
	// Current enters nNeg, leaves nPos -> KCL RHS at nPos gets -iVal, nNeg gets +iVal
	if nPos > 0 {
		s.rhs[nPos-1] -= iVal
	}
	if nNeg > 0 {
		s.rhs[nNeg-1] += iVal
	}
}

// solveLU performs partial-pivoting Gaussian elimination with bulk-memory row swaps and vectorizable inner loops.
func (s *MNASolver) solveLU() bool {
	n := s.n
	for k := 0; k < n; k++ {
		pivRow := k
		maxVal := math.Abs(s.mat[k][k])
		for i := k + 1; i < n; i++ {
			v := math.Abs(s.mat[i][k])
			if v > maxVal {
				maxVal = v
				pivRow = i
			}
		}
		if maxVal < 1e-18 {
			return false
		}
		if pivRow != k {
			var tmp [maxMNA]float64
			copy(tmp[:n], s.mat[k][:n])
			copy(s.mat[k][:n], s.mat[pivRow][:n])
			copy(s.mat[pivRow][:n], tmp[:n])
			s.rhs[k], s.rhs[pivRow] = s.rhs[pivRow], s.rhs[k]
		}

		pivInv := 1.0 / s.mat[k][k]
		pivSlice := s.mat[k][k+1 : n]
		rhsK := s.rhs[k]
		for i := k + 1; i < n; i++ {
			factor := s.mat[i][k] * pivInv
			if factor == 0.0 {
				continue
			}
			s.mat[i][k] = 0.0
			row := s.mat[i][k+1 : n]
			for j := 0; j < len(row); j++ {
				row[j] -= factor * pivSlice[j]
			}
			s.rhs[i] -= factor * rhsK
		}
	}

	// Back substitution
	for i := n - 1; i >= 0; i-- {
		sum := s.rhs[i]
		row := s.mat[i]
		for j := i + 1; j < n; j++ {
			sum -= row[j] * s.sol[j]
		}
		s.sol[i] = sum / row[i]
	}
	return true
}
