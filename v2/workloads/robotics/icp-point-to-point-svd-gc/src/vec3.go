package main

import "math"

// Vec3 represents a 3D point or vector in float64 precision.
type Vec3 [3]float64

// Mat3 represents a 3x3 row-major matrix.
type Mat3 [9]float64

// SE3 represents a rigid-body 3D transformation (R, t).
type SE3 struct {
	R Mat3
	T Vec3
}

func vecSub(a, b Vec3) Vec3 {
	return Vec3{a[0] - b[0], a[1] - b[1], a[2] - b[2]}
}

func vecAdd(a, b Vec3) Vec3 {
	return Vec3{a[0] + b[0], a[1] + b[1], a[2] + b[2]}
}

func vecDot(a, b Vec3) float64 {
	return a[0]*b[0] + a[1]*b[1] + a[2]*b[2]
}

func vecCross(a, b Vec3) Vec3 {
	return Vec3{
		a[1]*b[2] - a[2]*b[1],
		a[2]*b[0] - a[0]*b[2],
		a[0]*b[1] - a[1]*b[0],
	}
}

func vecNorm(a Vec3) float64 {
	return math.Sqrt(vecDot(a, a))
}

func mat3Identity() Mat3 {
	return Mat3{
		1, 0, 0,
		0, 1, 0,
		0, 0, 1,
	}
}

func mat3Mul(a, b Mat3) Mat3 {
	var c Mat3
	for i := 0; i < 3; i++ {
		r := i * 3
		a0, a1, a2 := a[r], a[r+1], a[r+2]
		c[r] = a0*b[0] + a1*b[3] + a2*b[6]
		c[r+1] = a0*b[1] + a1*b[4] + a2*b[7]
		c[r+2] = a0*b[2] + a1*b[5] + a2*b[8]
	}
	return c
}

func mat3MulTransposeRight(a, b Mat3) Mat3 {
	var c Mat3
	for i := 0; i < 3; i++ {
		ri := i * 3
		for j := 0; j < 3; j++ {
			rj := j * 3
			c[ri+j] = a[ri]*b[rj] + a[ri+1]*b[rj+1] + a[ri+2]*b[rj+2]
		}
	}
	return c
}

func mat3Transpose(a Mat3) Mat3 {
	return Mat3{
		a[0], a[3], a[6],
		a[1], a[4], a[7],
		a[2], a[5], a[8],
	}
}

func mat3Vec(a Mat3, v Vec3) Vec3 {
	return Vec3{
		a[0]*v[0] + a[1]*v[1] + a[2]*v[2],
		a[3]*v[0] + a[4]*v[1] + a[5]*v[2],
		a[6]*v[0] + a[7]*v[1] + a[8]*v[2],
	}
}

func mat3Det(m Mat3) float64 {
	return m[0]*(m[4]*m[8]-m[5]*m[7]) -
		m[1]*(m[3]*m[8]-m[5]*m[6]) +
		m[2]*(m[3]*m[7]-m[4]*m[6])
}

func rodriguesExp(w Vec3) Mat3 {
	th := vecNorm(w)
	if th < 1e-11 {
		return Mat3{
			1, -w[2], w[1],
			w[2], 1, -w[0],
			-w[1], w[0], 1,
		}
	}
	inv := 1.0 / th
	ux, uy, uz := w[0]*inv, w[1]*inv, w[2]*inv
	s, c := math.Sincos(th)
	omc := 1.0 - c
	return Mat3{
		c + ux*ux*omc, ux*uy*omc - uz*s, ux*uz*omc + uy*s,
		uy*ux*omc + uz*s, c + uy*uy*omc, uy*uz*omc - ux*s,
		uz*ux*omc - uy*s, uz*uy*omc + ux*s, c + uz*uz*omc,
	}
}

func se3Compose(a, b SE3) SE3 {
	return SE3{
		R: mat3Mul(a.R, b.R),
		T: vecAdd(mat3Vec(a.R, b.T), a.T),
	}
}

// transformPointsSoA applies SE3 transform in 4-point chunks for vectorization.
func transformPointsSoA(
	srcX, srcY, srcZ []float64,
	dstX, dstY, dstZ []float64,
	n int,
	pose SE3,
) {
	r00, r01, r02 := pose.R[0], pose.R[1], pose.R[2]
	r10, r11, r12 := pose.R[3], pose.R[4], pose.R[5]
	r20, r21, r22 := pose.R[6], pose.R[7], pose.R[8]
	tx, ty, tz := pose.T[0], pose.T[1], pose.T[2]

	i := 0
	for ; i+3 < n; i += 4 {
		for k := 0; k < 4; k++ {
			idx := i + k
			x, y, z := srcX[idx], srcY[idx], srcZ[idx]
			dstX[idx] = r00*x + r01*y + r02*z + tx
			dstY[idx] = r10*x + r11*y + r12*z + ty
			dstZ[idx] = r20*x + r21*y + r22*z + tz
		}
	}
	for ; i < n; i++ {
		x, y, z := srcX[i], srcY[i], srcZ[i]
		dstX[i] = r00*x + r01*y + r02*z + tx
		dstY[i] = r10*x + r11*y + r12*z + ty
		dstZ[i] = r20*x + r21*y + r22*z + tz
	}
}

// jacobiSymmetricEigen3x3 computes eigenvalues & eigenvectors of symmetric 3x3 A = V * diag(d) * V^T.
func jacobiSymmetricEigen3x3(A Mat3) (d Vec3, V Mat3) {
	V = mat3Identity()
	for iter := 0; iter < 24; iter++ {
		// Find largest off-diagonal entry among (0,1), (0,2), (1,2)
		p, q := 0, 1
		best := math.Abs(A[1])
		if v := math.Abs(A[2]); v > best {
			best = v
			p, q = 0, 2
		}
		if v := math.Abs(A[5]); v > best {
			best = v
			p, q = 1, 2
		}
		if best < 1e-14 {
			break
		}
		app := A[p*3+p]
		aqq := A[q*3+q]
		apq := A[p*3+q]
		tau := (aqq - app) / (2.0 * apq)
		var t float64
		if tau >= 0 {
			t = 1.0 / (tau + math.Sqrt(1.0+tau*tau))
		} else {
			t = -1.0 / (-tau + math.Sqrt(1.0+tau*tau))
		}
		c := 1.0 / math.Sqrt(1.0+t*t)
		s := t * c

		A[p*3+p] = app - t*apq
		A[q*3+q] = aqq + t*apq
		A[p*3+q] = 0
		A[q*3+p] = 0

		r := 3 - p - q
		arp := A[r*3+p]
		arq := A[r*3+q]
		A[r*3+p] = c*arp - s*arq
		A[p*3+r] = A[r*3+p]
		A[r*3+q] = s*arp + c*arq
		A[q*3+r] = A[r*3+q]

		for i := 0; i < 3; i++ {
			vip := V[i*3+p]
			viq := V[i*3+q]
			V[i*3+p] = c*vip - s*viq
			V[i*3+q] = s*vip + c*viq
		}
	}
	d = Vec3{A[0], A[4], A[8]}
	return d, V
}

// svd3x3 computes H = U * diag(s) * V^T using symmetric Jacobi on H^T*H and orthogonal completion.
func svd3x3(H Mat3) (U Mat3, s Vec3, V Mat3) {
	// G = H^T * H (symmetric PSD)
	Ht := mat3Transpose(H)
	G := mat3Mul(Ht, H)
	eigVals, V := jacobiSymmetricEigen3x3(G)

	// Sort singular values descending so degenerate axes are handled cleanly
	order := [3]int{0, 1, 2}
	for i := 0; i < 2; i++ {
		for j := i + 1; j < 3; j++ {
			if eigVals[order[j]] > eigVals[order[i]] {
				order[i], order[j] = order[j], order[i]
			}
		}
	}

	var Vsorted Mat3
	for col := 0; col < 3; col++ {
		srcCol := order[col]
		ev := eigVals[srcCol]
		if ev < 0 {
			ev = 0
		}
		s[col] = math.Sqrt(ev)
		for row := 0; row < 3; row++ {
			Vsorted[row*3+col] = V[row*3+srcCol]
		}
	}
	V = Vsorted

	// Ensure right-handed V
	if mat3Det(V) < 0 {
		V[2] = -V[2]
		V[5] = -V[5]
		V[8] = -V[8]
	}

	// Compute U columns via H * V / sigma, with Gram-Schmidt fallback for small singular values
	var uCols [3]Vec3
	for col := 0; col < 2; col++ {
		vCol := Vec3{V[col], V[3+col], V[6+col]}
		hv := mat3Vec(H, vCol)
		if s[col] > 1e-10 {
			invS := 1.0 / s[col]
			uCols[col] = Vec3{hv[0] * invS, hv[1] * invS, hv[2] * invS}
		} else {
			uCols[col] = Vec3{1, 0, 0}
			if col == 1 {
				uCols[1] = Vec3{0, 1, 0}
			}
		}
		if col == 1 {
			proj := vecDot(uCols[1], uCols[0])
			uCols[1] = vecSub(uCols[1], Vec3{uCols[0][0] * proj, uCols[0][1] * proj, uCols[0][2] * proj})
		}
		nrm := vecNorm(uCols[col])
		if nrm > 1e-12 {
			inv := 1.0 / nrm
			uCols[col] = Vec3{uCols[col][0] * inv, uCols[col][1] * inv, uCols[col][2] * inv}
		} else {
			// Pick orthogonal basis vector
			cand := Vec3{1, 0, 0}
			if math.Abs(uCols[0][0]) > 0.8 {
				cand = Vec3{0, 1, 0}
			}
			uCols[col] = vecCross(uCols[0], cand)
			n2 := 1.0 / vecNorm(uCols[col])
			uCols[col] = Vec3{uCols[col][0] * n2, uCols[col][1] * n2, uCols[col][2] * n2}
		}
	}
	uCols[2] = vecCross(uCols[0], uCols[1])
	// Flip uCols[2] if dot(H*v2, u2) < 0 when s[2] > 0
	if s[2] > 1e-10 {
		v2 := Vec3{V[2], V[5], V[8]}
		hv2 := mat3Vec(H, v2)
		if vecDot(hv2, uCols[2]) < 0 {
			uCols[2] = Vec3{-uCols[2][0], -uCols[2][1], -uCols[2][2]}
		}
	}

	for row := 0; row < 3; row++ {
		for col := 0; col < 3; col++ {
			U[row*3+col] = uCols[col][row]
		}
	}
	return U, s, V
}
