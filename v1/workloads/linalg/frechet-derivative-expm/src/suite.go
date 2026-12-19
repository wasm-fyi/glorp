package main

import "math"

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func quantizeF64(v, scale float64) uint64 {
	if math.IsNaN(v) || math.IsInf(v, 0) {
		return 0xBADBADBADBAD
	}
	return uint64(int64(math.Round(v * scale)))
}

func hashMatrix(h uint64, m []float64, n int, scale float64) uint64 {
	lim := n * n
	for i := 0; i < lim; i++ {
		h = fnv1a64(h, quantizeF64(m[i], scale))
	}
	return h
}

// KAT 1: Closed-form 2x2 Jordan block A = [[lam, 1], [0, lam]], E = [[0, 0], [1, 0]]
func verifyKATJordan(ws *Workspace, h *uint64) bool {
	n := 2
	lam := -0.75
	matZero(ws.A[:], n)
	ws.A[0] = lam
	ws.A[1] = 1.0
	ws.A[3] = lam
	matZero(ws.E[:], n)
	ws.E[2] = 1.0

	if !ExpmFrechet(ws, n, ws.A[:], ws.E[:]) {
		return false
	}
	el := math.Exp(lam)
	expRef := [4]float64{el, el, 0.0, el}
	freRef := [4]float64{0.5 * el, el / 6.0, el, 0.5 * el}

	for i := 0; i < 4; i++ {
		if math.Abs(ws.R[i]-expRef[i]) > 1e-12 {
			return false
		}
		if math.Abs(ws.L[i]-freRef[i]) > 1e-12 {
			return false
		}
	}
	*h = hashMatrix(*h, ws.R[:], n, 1e9)
	*h = hashMatrix(*h, ws.L[:], n, 1e9)
	return true
}

// KAT 2: Cross-check coupled Al-Mohy-Higham L_exp(A, E) against 2n x 2n block-triangular
// exp([A E; 0 A]) on a non-normal n=14 system.
func verifyKATBlockEquivalence(ws *Workspace, h *uint64) bool {
	n := 14
	matZero(ws.A[:], n)
	matZero(ws.E[:], n)
	for i := 0; i < n; i++ {
		ws.A[i*n+i] = -1.6 - 0.18*float64(i)
		if i+1 < n {
			ws.A[i*n+(i+1)] = 1.35 + 0.12*math.Sin(float64(i+1))
		}
		if i > 0 {
			ws.A[i*n+(i-1)] = -0.35
		}
		for j := 0; j < n; j++ {
			ws.E[i*n+j] = 0.25 * math.Cos(0.41*float64(i+1)-0.73*float64(j+1))
		}
	}

	if !ExpmFrechet(ws, n, ws.A[:], ws.E[:]) {
		return false
	}
	if !ExpmBlock2N(ws, n, ws.A[:], ws.E[:]) {
		return false
	}

	m2 := 2 * n
	maxErrR := 0.0
	maxErrL := 0.0
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			er := math.Abs(ws.R[i*n+j] - ws.B2R[i*m2+j])
			el := math.Abs(ws.L[i*n+j] - ws.B2R[i*m2+(n+j)])
			if er > maxErrR {
				maxErrR = er
			}
			if el > maxErrL {
				maxErrL = el
			}
		}
	}
	if maxErrR > 1e-11 || maxErrL > 1e-11 {
		return false
	}
	*h = hashMatrix(*h, ws.R[:], n, 1e8)
	*h = hashMatrix(*h, ws.L[:], n, 1e8)
	return true
}

func runHeavySuite(ws *Workspace, h *uint64) bool {
	// Case 1: n=32 non-normal advection-diffusion generator with multi-scale norm triggering m=13 & squarings
	n1 := 32
	matZero(ws.A[:], n1)
	matZero(ws.E[:], n1)
	for i := 0; i < n1; i++ {
		ws.A[i*n1+i] = -3.8 - 0.14*float64(i)
		if i > 0 {
			ws.A[i*n1+(i-1)] = 1.9
		}
		if i+1 < n1 {
			ws.A[i*n1+(i+1)] = 1.15
		}
		if i+3 < n1 {
			ws.A[i*n1+(i+3)] = 0.42
		}
		for j := 0; j < n1; j++ {
			ws.E[i*n1+j] = 0.15 * math.Sin(0.31*float64(i+1)+0.59*float64(j+1))
		}
	}
	if !ExpmFrechet(ws, n1, ws.A[:], ws.E[:]) {
		return false
	}
	*h = hashMatrix(*h, ws.R[:], n1, 1e7)
	*h = hashMatrix(*h, ws.L[:], n1, 1e7)

	// Verify linearity of directional Frechet derivative: L(A, 2*E) == 2*L(A, E)
	matCopy(ws.X2[:], ws.R[:], n1)
	matCopy(ws.L2[:], ws.L[:], n1)
	matScale(ws.E[:], ws.E[:], n1, 2.0)
	if !ExpmFrechet(ws, n1, ws.A[:], ws.E[:]) {
		return false
	}
	for i := 0; i < n1*n1; i++ {
		if math.Abs(ws.L[i]-2.0*ws.L2[i]) > 1e-10 {
			return false
		}
	}

	// Case 2: n=24 skew-symmetric rotation + damping with condition number estimation
	n2 := 24
	matZero(ws.A[:], n2)
	for i := 0; i < n2; i++ {
		ws.A[i*n2+i] = -0.05 * float64(i+1)
		for j := i + 1; j < n2; j++ {
			v := 0.85 * math.Sin(0.53*float64(i+1)*float64(j+1)) / float64(j-i)
			ws.A[i*n2+j] = v
			ws.A[j*n2+i] = -v
		}
	}
	cond, ok := EstimateExpmCondition1(ws, n2, ws.A[:])
	if !ok || cond < 1.0 {
		return false
	}
	*h = fnv1a64(*h, quantizeF64(cond, 1e5))

	// Case 3: n=36 dense continuous-time state matrix with multi-step squaring
	n3 := 36
	matZero(ws.A[:], n3)
	matZero(ws.E[:], n3)
	for i := 0; i < n3; i++ {
		ws.A[i*n3+i] = -6.5 - 0.22*float64(i)
		for j := 0; j < n3; j++ {
			if i != j {
				d := float64(i - j)
				if d < 0 {
					d = -d
				}
				ws.A[i*n3+j] = 1.6 * math.Cos(0.27*float64(i+j+1)) / (1.0 + d*d)
			}
			ws.E[i*n3+j] = math.Sin(0.19*float64(i+1)-0.43*float64(j+1)) / float64(n3)
		}
	}
	if !ExpmFrechet(ws, n3, ws.A[:], ws.E[:]) {
		return false
	}
	*h = hashMatrix(*h, ws.R[:], n3, 1e7)
	*h = hashMatrix(*h, ws.L[:], n3, 1e7)
	return true
}
