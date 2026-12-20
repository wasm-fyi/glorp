package main

import "math"

type LseReport struct {
	ConstraintErr float64
	ObjectiveNorm float64
	KktErr        float64
	OrthoErr      float64
	Ok            bool
}

// solveLSE minimizes ||A * x - b||_2 subject to C * x = d
// via orthogonal nullspace projection:
//   1. Full QR of C^T (n x p): C^T = [Q1 Q2] [R; 0]
//   2. Particular solution: R^T * y1 = d, x0 = Q1 * y1
//   3. Reduced unconstrained LS: min_{y2} ||(A * Q2) * y2 - (b - A * x0)||_2
//   4. Combine x = x0 + Q2 * y2 and verify primal feasibility + KKT optimality.
func solveLSE(ws *Workspace, m, n, p int) LseReport {
	var rep LseReport
	if p <= 0 || p >= n || m < (n-p) {
		return rep
	}
	rDim := n - p

	// Step 1: Form C^T (n x p) and factor C^T = Q * [R; 0]
	for i := 0; i < n; i++ {
		for j := 0; j < p; j++ {
			ws.CT[i*p+j] = ws.C[j*n+i]
		}
	}
	if !householderQR(ws.CT[:n*p], n, p, ws.Q[:n*n], nil, ws.HV[:n]) {
		return rep
	}

	// Check Q orthogonality ||Q^T Q - I||_F
	orthoSq := 0.0
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			dot := 0.0
			for k := 0; k < n; k++ {
				dot += ws.Q[k*n+i] * ws.Q[k*n+j]
			}
			target := 0.0
			if i == j {
				target = 1.0
			}
			diff := dot - target
			orthoSq += diff * diff
		}
	}
	rep.OrthoErr = math.Sqrt(orthoSq)

	// Step 2: Solve R^T * y1 = d and set x0 = Q1 * y1
	if !solveLowerTriFromUpperT(ws.CT[:n*p], p, p, ws.D[:p], ws.Y1[:p]) {
		return rep
	}
	for i := 0; i < n; i++ {
		sum := 0.0
		for j := 0; j < p; j++ {
			sum += ws.Q[i*n+j] * ws.Y1[j]
		}
		ws.X0[i] = sum
	}

	// Step 3: Form A*Q2 (m x rDim) and b2 = b - A*x0 (m)
	for i := 0; i < m; i++ {
		ax0 := 0.0
		for k := 0; k < n; k++ {
			ax0 += ws.A[i*n+k] * ws.X0[k]
		}
		ws.B2[i] = ws.B[i] - ax0

		for j := 0; j < rDim; j++ {
			sum := 0.0
			for k := 0; k < n; k++ {
				sum += ws.A[i*n+k] * ws.Q[k*n+(p+j)]
			}
			ws.AQ2[i*rDim+j] = sum
		}
	}

	// Step 4: Reduced unconstrained LS via Householder QR of A*Q2
	if !householderQR(ws.AQ2[:m*rDim], m, rDim, nil, ws.B2[:m], ws.HV[:m]) {
		return rep
	}
	if !solveUpperTri(ws.AQ2[:m*rDim], rDim, rDim, ws.B2[:m], ws.Y2[:rDim]) {
		return rep
	}

	// Step 5: Reconstruct x = x0 + Q2 * y2
	for i := 0; i < n; i++ {
		sum := ws.X0[i]
		for j := 0; j < rDim; j++ {
			sum += ws.Q[i*n+(p+j)] * ws.Y2[j]
		}
		ws.X[i] = sum
	}

	// Step 6: Verify primal feasibility ||C*x - d||_2
	cErrSq := 0.0
	for i := 0; i < p; i++ {
		cx := 0.0
		for j := 0; j < n; j++ {
			cx += ws.C[i*n+j] * ws.X[j]
		}
		diff := cx - ws.D[i]
		cErrSq += diff * diff
	}
	rep.ConstraintErr = math.Sqrt(cErrSq)

	// Compute residual r = A*x - b and objective ||A*x - b||_2
	objSq := 0.0
	for i := 0; i < m; i++ {
		ax := 0.0
		for j := 0; j < n; j++ {
			ax += ws.A[i*n+j] * ws.X[j]
		}
		ri := ax - ws.B[i]
		ws.WorkM[i] = ri
		objSq += ri * ri
	}
	rep.ObjectiveNorm = math.Sqrt(objSq)

	// Compute gradient g = A^T * (A*x - b) and Lagrange multiplier R * lam = -Q1^T * g
	for j := 0; j < n; j++ {
		s := 0.0
		for i := 0; i < m; i++ {
			s += ws.A[i*n+j] * ws.WorkM[i]
		}
		ws.WorkN[j] = s
	}
	var q1tg [MaxP]float64
	for j := 0; j < p; j++ {
		s := 0.0
		for i := 0; i < n; i++ {
			s += ws.Q[i*n+j] * ws.WorkN[i]
		}
		q1tg[j] = -s
	}
	if !solveUpperTri(ws.CT[:n*p], p, p, q1tg[:p], ws.Lam[:p]) {
		return rep
	}

	// KKT stationarity check: ||A^T(A*x - b) + C^T * lam||_2
	kktSq := 0.0
	for j := 0; j < n; j++ {
		ctl := 0.0
		for i := 0; i < p; i++ {
			ctl += ws.C[i*n+j] * ws.Lam[i]
		}
		diff := ws.WorkN[j] + ctl
		kktSq += diff * diff
	}
	rep.KktErr = math.Sqrt(kktSq)
	rep.Ok = rep.OrthoErr < 1e-10 && rep.ConstraintErr < 1e-10 && rep.KktErr < 1e-9
	return rep
}
