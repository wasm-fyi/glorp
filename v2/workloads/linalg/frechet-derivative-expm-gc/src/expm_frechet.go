package main

import "math"

// Al-Mohy & Higham (2009) theta_m bounds for double precision Pade approximants
var padeTheta = [5]float64{
	1.495585217958292e-2, // m = 3
	2.539398330063230e-1, // m = 5
	9.504178996162932e-1, // m = 7
	2.097847961257068e0,  // m = 9
	5.371920351148152e0,  // m = 13
}

var padeDegrees = [5]int{3, 5, 7, 9, 13}

var b3 = [4]float64{120, 60, 12, 1}
var b5 = [6]float64{30240, 15120, 3360, 420, 30, 1}
var b7 = [8]float64{17297280, 8648640, 1995840, 277200, 25200, 1512, 56, 1}
var b9 = [10]float64{17643225600, 8821612800, 2075673600, 302702400, 30270240, 2162160, 110880, 3960, 90, 1}
var b13 = [14]float64{
	64764752532480000, 32382376266240000, 7771770303897600,
	1187353796428800, 129060195264000, 10559470521600,
	670442572800, 33522128640, 1323241920,
	40840800, 960960, 16380, 182, 1,
}

func selectDegreeAndScale(normA float64) (m int, s int) {
	for idx, th := range padeTheta {
		if normA <= th {
			return padeDegrees[idx], 0
		}
	}
	ratio := normA / padeTheta[4]
	s = int(math.Ceil(math.Log2(ratio)))
	if s < 0 {
		s = 0
	}
	// Check exact boundary in case of rounding
	scale := math.Ldexp(1.0, -s)
	if normA*scale > padeTheta[4] {
		s++
	}
	return 13, s
}

func addScaled(dst, src []float64, n int, alpha float64) {
	lim := n * n
	for i := 0; i < lim; i++ {
		dst[i] += alpha * src[i]
	}
}

func addDiag(dst []float64, n int, alpha float64) {
	for i := 0; i < n; i++ {
		dst[i*n+i] += alpha
	}
}

// ExpmFrechet computes X = exp(A) in ws.R and L = L_exp(A, E) in ws.L using
// the coupled scaling-and-squaring Al-Mohy-Higham (2009) algorithm.
func ExpmFrechet(ws *Workspace, n int, A, E []float64) bool {
	normA := matNorm1(A, n)
	m, s := selectDegreeAndScale(normA)
	scale := math.Ldexp(1.0, -s)

	matScale(ws.As[:], A, n, scale)
	matScale(ws.Es[:], E, n, scale)

	// A2 = As * As, M2 = As*Es + Es*As
	matMul(ws.A2[:], ws.As[:], ws.As[:], n)
	matMul(ws.T1[:], ws.As[:], ws.Es[:], n)
	matMul(ws.T2[:], ws.Es[:], ws.As[:], n)
	matAdd(ws.M2[:], ws.T1[:], ws.T2[:], n)

	if m == 13 {
		// A4 = A2*A2, M4 = A2*M2 + M2*A2
		matMul(ws.A4[:], ws.A2[:], ws.A2[:], n)
		matMul(ws.T1[:], ws.A2[:], ws.M2[:], n)
		matMul(ws.T2[:], ws.M2[:], ws.A2[:], n)
		matAdd(ws.M4[:], ws.T1[:], ws.T2[:], n)

		// A6 = A2*A4, M6 = A2*M4 + M2*A4
		matMul(ws.A6[:], ws.A2[:], ws.A4[:], n)
		matMul(ws.T1[:], ws.A2[:], ws.M4[:], n)
		matMul(ws.T2[:], ws.M2[:], ws.A4[:], n)
		matAdd(ws.M6[:], ws.T1[:], ws.T2[:], n)

		// W1 = b13*A6 + b11*A4 + b9*A2
		matZero(ws.W1[:], n)
		addScaled(ws.W1[:], ws.A6[:], n, b13[13])
		addScaled(ws.W1[:], ws.A4[:], n, b13[11])
		addScaled(ws.W1[:], ws.A2[:], n, b13[9])

		matZero(ws.LW1[:], n)
		addScaled(ws.LW1[:], ws.M6[:], n, b13[13])
		addScaled(ws.LW1[:], ws.M4[:], n, b13[11])
		addScaled(ws.LW1[:], ws.M2[:], n, b13[9])

		// W2 = b7*A6 + b5*A4 + b3*A2 + b1*I
		matZero(ws.W2[:], n)
		addScaled(ws.W2[:], ws.A6[:], n, b13[7])
		addScaled(ws.W2[:], ws.A4[:], n, b13[5])
		addScaled(ws.W2[:], ws.A2[:], n, b13[3])
		addDiag(ws.W2[:], n, b13[1])

		matZero(ws.LW2[:], n)
		addScaled(ws.LW2[:], ws.M6[:], n, b13[7])
		addScaled(ws.LW2[:], ws.M4[:], n, b13[5])
		addScaled(ws.LW2[:], ws.M2[:], n, b13[3])

		// W = W1*A6 + W2; LW = LW1*A6 + W1*M6 + LW2
		matMul(ws.T1[:], ws.W1[:], ws.A6[:], n)
		matAdd(ws.D1[:], ws.T1[:], ws.W2[:], n) // D1 = W

		matMul(ws.T1[:], ws.LW1[:], ws.A6[:], n)
		matMul(ws.T2[:], ws.W1[:], ws.M6[:], n)
		matAdd(ws.D2[:], ws.T1[:], ws.T2[:], n)
		matAdd(ws.D2[:], ws.D2[:], ws.LW2[:], n) // D2 = LW

		// U = As * W; LU = Es * W + As * LW
		matMul(ws.U[:], ws.As[:], ws.D1[:], n)
		matMul(ws.T1[:], ws.Es[:], ws.D1[:], n)
		matMul(ws.T2[:], ws.As[:], ws.D2[:], n)
		matAdd(ws.LU[:], ws.T1[:], ws.T2[:], n)

		// Z1 = b12*A6 + b10*A4 + b8*A2
		matZero(ws.W1[:], n)
		addScaled(ws.W1[:], ws.A6[:], n, b13[12])
		addScaled(ws.W1[:], ws.A4[:], n, b13[10])
		addScaled(ws.W1[:], ws.A2[:], n, b13[8])

		matZero(ws.LW1[:], n)
		addScaled(ws.LW1[:], ws.M6[:], n, b13[12])
		addScaled(ws.LW1[:], ws.M4[:], n, b13[10])
		addScaled(ws.LW1[:], ws.M2[:], n, b13[8])

		// Z2 = b6*A6 + b4*A4 + b2*A2 + b0*I
		matZero(ws.W2[:], n)
		addScaled(ws.W2[:], ws.A6[:], n, b13[6])
		addScaled(ws.W2[:], ws.A4[:], n, b13[4])
		addScaled(ws.W2[:], ws.A2[:], n, b13[2])
		addDiag(ws.W2[:], n, b13[0])

		matZero(ws.LW2[:], n)
		addScaled(ws.LW2[:], ws.M6[:], n, b13[6])
		addScaled(ws.LW2[:], ws.M4[:], n, b13[4])
		addScaled(ws.LW2[:], ws.M2[:], n, b13[2])

		// V = Z1*A6 + Z2; LV = LZ1*A6 + Z1*M6 + LZ2
		matMul(ws.T1[:], ws.W1[:], ws.A6[:], n)
		matAdd(ws.V[:], ws.T1[:], ws.W2[:], n)
		matMul(ws.T1[:], ws.LW1[:], ws.A6[:], n)
		matMul(ws.T2[:], ws.W1[:], ws.M6[:], n)
		matAdd(ws.LV[:], ws.T1[:], ws.T2[:], n)
		matAdd(ws.LV[:], ws.LV[:], ws.LW2[:], n)
	} else {
		var b []float64
		switch m {
		case 3:
			b = b3[:]
		case 5:
			b = b5[:]
		case 7:
			b = b7[:]
		default:
			b = b9[:]
		}

		// Accumulate W = b[1]*I + b[3]*A2 + ..., V = b[0]*I + b[2]*A2 + ...
		matIdentity(ws.W1[:], n)
		matScale(ws.W1[:], ws.W1[:], n, b[1])
		matZero(ws.LW1[:], n)

		matIdentity(ws.V[:], n)
		matScale(ws.V[:], ws.V[:], n, b[0])
		matZero(ws.LV[:], n)

		// k=1 uses A2, M2
		addScaled(ws.W1[:], ws.A2[:], n, b[3])
		addScaled(ws.LW1[:], ws.M2[:], n, b[3])
		addScaled(ws.V[:], ws.A2[:], n, b[2])
		addScaled(ws.LV[:], ws.M2[:], n, b[2])

		if m >= 5 {
			matMul(ws.A4[:], ws.A2[:], ws.A2[:], n)
			matMul(ws.T1[:], ws.A2[:], ws.M2[:], n)
			matMul(ws.T2[:], ws.M2[:], ws.A2[:], n)
			matAdd(ws.M4[:], ws.T1[:], ws.T2[:], n)
			addScaled(ws.W1[:], ws.A4[:], n, b[5])
			addScaled(ws.LW1[:], ws.M4[:], n, b[5])
			addScaled(ws.V[:], ws.A4[:], n, b[4])
			addScaled(ws.LV[:], ws.M4[:], n, b[4])
		}
		if m >= 7 {
			matMul(ws.A6[:], ws.A2[:], ws.A4[:], n)
			matMul(ws.T1[:], ws.A2[:], ws.M4[:], n)
			matMul(ws.T2[:], ws.M2[:], ws.A4[:], n)
			matAdd(ws.M6[:], ws.T1[:], ws.T2[:], n)
			addScaled(ws.W1[:], ws.A6[:], n, b[7])
			addScaled(ws.LW1[:], ws.M6[:], n, b[7])
			addScaled(ws.V[:], ws.A6[:], n, b[6])
			addScaled(ws.LV[:], ws.M6[:], n, b[6])
		}
		if m >= 9 {
			// A8 = A4*A4, M8 = A4*M4 + M4*A4 stored in W2/LW2
			matMul(ws.W2[:], ws.A4[:], ws.A4[:], n)
			matMul(ws.T1[:], ws.A4[:], ws.M4[:], n)
			matMul(ws.T2[:], ws.M4[:], ws.A4[:], n)
			matAdd(ws.LW2[:], ws.T1[:], ws.T2[:], n)
			addScaled(ws.W1[:], ws.W2[:], n, b[9])
			addScaled(ws.LW1[:], ws.LW2[:], n, b[9])
			addScaled(ws.V[:], ws.W2[:], n, b[8])
			addScaled(ws.LV[:], ws.LW2[:], n, b[8])
		}

		// U = As * W1; LU = Es * W1 + As * LW1
		matMul(ws.U[:], ws.As[:], ws.W1[:], n)
		matMul(ws.T1[:], ws.Es[:], ws.W1[:], n)
		matMul(ws.T2[:], ws.As[:], ws.LW1[:], n)
		matAdd(ws.LU[:], ws.T1[:], ws.T2[:], n)
	}

	// Solve (V - U) * R = V + U
	matSub(ws.D1[:], ws.V[:], ws.U[:], n)
	matAdd(ws.R[:], ws.V[:], ws.U[:], n)
	if !solveTwoRHS(ws.D1[:], ws.R[:], nil, n) {
		return false
	}

	// Solve (V - U) * L = (LV + LU) - (LV - LU) * R
	matSub(ws.D1[:], ws.V[:], ws.U[:], n)
	matAdd(ws.T1[:], ws.LV[:], ws.LU[:], n)
	matSub(ws.T2[:], ws.LV[:], ws.LU[:], n)
	matMul(ws.W1[:], ws.T2[:], ws.R[:], n)
	matSub(ws.L[:], ws.T1[:], ws.W1[:], n)
	if !solveTwoRHS(ws.D1[:], ws.L[:], nil, n) {
		return false
	}

	// Coupled squaring phase: L <- R*L + L*R, R <- R*R
	for step := 0; step < s; step++ {
		matMul(ws.T1[:], ws.R[:], ws.L[:], n)
		matMul(ws.T2[:], ws.L[:], ws.R[:], n)
		matAdd(ws.L[:], ws.T1[:], ws.T2[:], n)
		matMul(ws.T1[:], ws.R[:], ws.R[:], n)
		matCopy(ws.R[:], ws.T1[:], n)
	}
	return true
}

// ExpmBlock2N computes exp([A E; 0 A]) directly on the 2n x 2n block matrix (2n <= MaxN)
// so we can cross-verify L_exp(A, E) against the upper-right n x n block.
func ExpmBlock2N(ws *Workspace, n int, A, E []float64) bool {
	m2 := 2 * n
	if m2 > MaxN {
		return false
	}
	matZero(ws.B2A[:], m2)
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			ws.B2A[i*m2+j] = A[i*n+j]
			ws.B2A[i*m2+(n+j)] = E[i*n+j]
			ws.B2A[(n+i)*m2+(n+j)] = A[i*n+j]
		}
	}

	normA := matNorm1(ws.B2A[:], m2)
	m, s := selectDegreeAndScale(normA)
	scale := math.Ldexp(1.0, -s)
	matScale(ws.B2A[:], ws.B2A[:], m2, scale)

	matMul(ws.B22[:], ws.B2A[:], ws.B2A[:], m2)
	if m == 13 {
		matMul(ws.B24[:], ws.B22[:], ws.B22[:], m2)
		matMul(ws.B26[:], ws.B22[:], ws.B24[:], m2)

		matZero(ws.B2W[:], m2)
		addScaled(ws.B2W[:], ws.B26[:], m2, b13[13])
		addScaled(ws.B2W[:], ws.B24[:], m2, b13[11])
		addScaled(ws.B2W[:], ws.B22[:], m2, b13[9])
		matMul(ws.B2R[:], ws.B2W[:], ws.B26[:], m2)
		addScaled(ws.B2R[:], ws.B26[:], m2, b13[7])
		addScaled(ws.B2R[:], ws.B24[:], m2, b13[5])
		addScaled(ws.B2R[:], ws.B22[:], m2, b13[3])
		addDiag(ws.B2R[:], m2, b13[1])
		matMul(ws.B2U[:], ws.B2A[:], ws.B2R[:], m2)

		matZero(ws.B2W[:], m2)
		addScaled(ws.B2W[:], ws.B26[:], m2, b13[12])
		addScaled(ws.B2W[:], ws.B24[:], m2, b13[10])
		addScaled(ws.B2W[:], ws.B22[:], m2, b13[8])
		matMul(ws.B2V[:], ws.B2W[:], ws.B26[:], m2)
		addScaled(ws.B2V[:], ws.B26[:], m2, b13[6])
		addScaled(ws.B2V[:], ws.B24[:], m2, b13[4])
		addScaled(ws.B2V[:], ws.B22[:], m2, b13[2])
		addDiag(ws.B2V[:], m2, b13[0])
	} else {
		var b []float64
		switch m {
		case 3:
			b = b3[:]
		case 5:
			b = b5[:]
		case 7:
			b = b7[:]
		default:
			b = b9[:]
		}
		matIdentity(ws.B2W[:], m2)
		matScale(ws.B2W[:], ws.B2W[:], m2, b[1])
		matIdentity(ws.B2V[:], m2)
		matScale(ws.B2V[:], ws.B2V[:], m2, b[0])

		addScaled(ws.B2W[:], ws.B22[:], m2, b[3])
		addScaled(ws.B2V[:], ws.B22[:], m2, b[2])
		if m >= 5 {
			matMul(ws.B24[:], ws.B22[:], ws.B22[:], m2)
			addScaled(ws.B2W[:], ws.B24[:], m2, b[5])
			addScaled(ws.B2V[:], ws.B24[:], m2, b[4])
		}
		if m >= 7 {
			matMul(ws.B26[:], ws.B22[:], ws.B24[:], m2)
			addScaled(ws.B2W[:], ws.B26[:], m2, b[7])
			addScaled(ws.B2V[:], ws.B26[:], m2, b[6])
		}
		if m >= 9 {
			matMul(ws.B2R[:], ws.B24[:], ws.B24[:], m2)
			addScaled(ws.B2W[:], ws.B2R[:], m2, b[9])
			addScaled(ws.B2V[:], ws.B2R[:], m2, b[8])
		}
		matMul(ws.B2U[:], ws.B2A[:], ws.B2W[:], m2)
	}

	matSub(ws.B2W[:], ws.B2V[:], ws.B2U[:], m2)
	matAdd(ws.B2R[:], ws.B2V[:], ws.B2U[:], m2)
	if !solveTwoRHS(ws.B2W[:], ws.B2R[:], nil, m2) {
		return false
	}
	for step := 0; step < s; step++ {
		matMul(ws.B2W[:], ws.B2R[:], ws.B2R[:], m2)
		matCopy(ws.B2R[:], ws.B2W[:], m2)
	}
	return true
}

// EstimateExpmCondition1 estimates ||L_exp(A)||_1 * ||A||_1 / ||exp(A)||_1
// using 4 steps of the adjoint power iteration (Higham 2008 Alg. 3.22).
func EstimateExpmCondition1(ws *Workspace, n int, A []float64) (cond float64, ok bool) {
	// Transpose A -> AT
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			ws.AT[i*n+j] = A[j*n+i]
		}
	}
	// Initial probe matrix E with unit 1-norm
	invN2 := 1.0 / float64(n*n)
	for i := 0; i < n*n; i++ {
		ws.E[i] = invN2
	}
	normExp := 1.0
	est := 0.0
	for it := 0; it < 4; it++ {
		if !ExpmFrechet(ws, n, A, ws.E[:]) {
			return 0, false
		}
		if it == 0 {
			normExp = matNorm1(ws.R[:], n)
		}
		// Compute norm1-like Frobenius/sum dual probe to pick peak column/element
		bestCol := 0
		bestVal := -1.0
		for j := 0; j < n; j++ {
			s := 0.0
			for i := 0; i < n; i++ {
				s += math.Abs(ws.L[i*n+j])
			}
			if s > bestVal {
				bestVal = s
				bestCol = j
			}
		}
		if bestVal > est {
			est = bestVal
		}
		// Sign matrix in E for adjoint pass
		for i := 0; i < n; i++ {
			for j := 0; j < n; j++ {
				if ws.L[i*n+j] >= 0 {
					ws.E[i*n+j] = 1.0
				} else {
					ws.E[i*n+j] = -1.0
				}
			}
		}
		if !ExpmFrechet(ws, n, ws.AT[:], ws.E[:]) {
			return 0, false
		}
		// Pick steepest entry of adjoint result as next unit basis direction
		pi, pj := 0, 0
		pmax := -1.0
		for i := 0; i < n; i++ {
			for j := 0; j < n; j++ {
				v := math.Abs(ws.L[i*n+j])
				if v > pmax {
					pmax = v
					pi, pj = i, j
				}
			}
		}
		_ = bestCol
		matZero(ws.E[:], n)
		ws.E[pi*n+pj] = 1.0
	}
	normA := matNorm1(A, n)
	if normExp <= 0 {
		return 0, false
	}
	return est * normA / normExp, true
}
