package main

// Symmetric 3x3 Jacobi eigendecomposition returning eigenvectors V (columns) and eigenvalues.
jacobi_eigen_3x3 :: proc "contextless" (A_in: Mat3) -> (Mat3, Vec3) {
	A := A_in
	V := mat3_identity()

	for _ in 0 ..< 12 {
		// Find largest off-diagonal element among (0,1), (0,2), (1,2)
		p, q: int
		v01 := abs_f32(A[0][1])
		v02 := abs_f32(A[0][2])
		v12 := abs_f32(A[1][2])
		max_off := v01
		p = 0; q = 1
		if v02 > max_off {
			max_off = v02
			p = 0; q = 2
		}
		if v12 > max_off {
			max_off = v12
			p = 1; q = 2
		}
		if max_off < 1e-9 do break

		app := A[p][p]
		aqq := A[q][q]
		apq := A[p][q]
		tau := (aqq - app) / (2.0 * apq)
		t: f32
		if tau >= 0.0 {
			t = 1.0 / (tau + sqrt_f32(1.0 + tau * tau))
		} else {
			t = -1.0 / (-tau + sqrt_f32(1.0 + tau * tau))
		}
		c := 1.0 / sqrt_f32(1.0 + t * t)
		s := t * c

		A[p][p] = app - t * apq
		A[q][q] = aqq + t * apq
		A[p][q] = 0.0
		A[q][p] = 0.0

		for r in 0 ..< 3 {
			if r == p || r == q do continue
			arp := A[r][p]
			arq := A[r][q]
			A[r][p] = c * arp - s * arq
			A[p][r] = A[r][p]
			A[r][q] = s * arp + c * arq
			A[q][r] = A[r][q]
		}

		for r in 0 ..< 3 {
			vrp := V[r][p]
			vrq := V[r][q]
			V[r][p] = c * vrp - s * vrq
			V[r][q] = s * vrp + c * vrq
		}
	}

	return V, Vec3{A[0][0], A[1][1], A[2][2]}
}

// Computes Segal GICP plane-regularized 3x3 covariance matrices:
// C_i = V * diag(1.0, 1.0, eps) * V^T along the smallest-eigenvalue normal direction.
compute_planar_covariances :: proc "contextless" (
	pts: []Vec3,
	tree: ^KdTree,
	count: i32,
	covs: []Mat3,
	eps: f32,
) {
	nbrs: [KNN_K]i32
	for i in 0 ..< count {
		kd_knn(tree, pts, pts[i], &nbrs)

		mean := Vec3{0, 0, 0}
		n_valid: f32 = 0.0
		for k in 0 ..< KNN_K {
			idx := nbrs[k]
			if idx >= 0 {
				mean += pts[idx]
				n_valid += 1.0
			}
		}
		if n_valid < 3.0 {
			covs[i] = mat3_identity()
			continue
		}
		inv_n := 1.0 / n_valid
		mean = Vec3{mean[0] * inv_n, mean[1] * inv_n, mean[2] * inv_n}

		S: Mat3
		for k in 0 ..< KNN_K {
			idx := nbrs[k]
			if idx < 0 do continue
			d := pts[idx] - mean
			S[0][0] += d[0] * d[0]
			S[0][1] += d[0] * d[1]
			S[0][2] += d[0] * d[2]
			S[1][1] += d[1] * d[1]
			S[1][2] += d[1] * d[2]
			S[2][2] += d[2] * d[2]
		}
		S[1][0] = S[0][1]
		S[2][0] = S[0][2]
		S[2][1] = S[1][2]
		for r in 0 ..< 3 {
			for c in 0 ..< 3 {
				S[r][c] *= inv_n
			}
		}

		V, eig := jacobi_eigen_3x3(S)
		// Smallest eigenvalue corresponds to the local surface normal
		min_axis := 0
		if eig[1] < eig[min_axis] do min_axis = 1
		if eig[2] < eig[min_axis] do min_axis = 2

		w := Vec3{1.0, 1.0, 1.0}
		w[min_axis] = eps

		// C = V * diag(w) * V^T
		C: Mat3
		for r in 0 ..< 3 {
			for c in r ..< 3 {
				val := V[r][0] * w[0] * V[c][0] + V[r][1] * w[1] * V[c][1] + V[r][2] * w[2] * V[c][2]
				C[r][c] = val
				C[c][r] = val
			}
		}
		covs[i] = C
	}
}
