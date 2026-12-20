package main

import "math"

const MaxN = 32

// householderReflector computes Householder vector v (v[0]=1) and tau such that
// (I - tau * v * v^T) * x = [beta, 0, ..., 0]^T.
func householderReflector(x []float64, n int) (tau float64, beta float64) {
	if n <= 1 {
		return 0, x[0]
	}
	normSq := 0.0
	for i := 1; i < n; i++ {
		normSq += x[i] * x[i]
	}
	if normSq == 0.0 {
		return 0, x[0]
	}
	x0 := x[0]
	norm := math.Sqrt(x0*x0 + normSq)
	if x0 <= 0 {
		beta = norm
	} else {
		beta = -norm
	}
	v0 := x0 - beta
	invV0 := 1.0 / v0
	x[0] = 1.0
	for i := 1; i < n; i++ {
		x[i] *= invV0
	}
	tau = (beta - x0) / beta
	return tau, beta
}

// reduceToHessenberg computes A = Q * H * Q^T with H upper Hessenberg and Q orthogonal.
// tBuf and qBuf are row-major with stride MaxN.
func reduceToHessenberg(a []float64, n int, tBuf *[MaxN * MaxN]float64, qBuf *[MaxN * MaxN]float64, vWork *[MaxN]float64) {
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			tBuf[i*MaxN+j] = a[i*n+j]
			if i == j {
				qBuf[i*MaxN+j] = 1.0
			} else {
				qBuf[i*MaxN+j] = 0.0
			}
		}
	}

	for k := 0; k < n-2; k++ {
		m := n - 1 - k
		for i := 0; i < m; i++ {
			vWork[i] = tBuf[(k+1+i)*MaxN+k]
		}
		tau, beta := householderReflector(vWork[:m], m)
		if tau == 0.0 {
			continue
		}
		tBuf[(k+1)*MaxN+k] = beta
		for i := k + 2; i < n; i++ {
			tBuf[i*MaxN+k] = 0.0
		}

		// Left apply: T[k+1:n, k+1:n] <- (I - tau v v^T) * T[k+1:n, k+1:n]
		for j := k + 1; j < n; j++ {
			dot := 0.0
			for i := 0; i < m; i++ {
				dot += vWork[i] * tBuf[(k+1+i)*MaxN+j]
			}
			scale := tau * dot
			for i := 0; i < m; i++ {
				tBuf[(k+1+i)*MaxN+j] -= scale * vWork[i]
			}
		}

		// Right apply: T[0:n, k+1:n] <- T[0:n, k+1:n] * (I - tau v v^T)
		for i := 0; i < n; i++ {
			dot := 0.0
			for j := 0; j < m; j++ {
				dot += tBuf[i*MaxN+(k+1+j)] * vWork[j]
			}
			scale := tau * dot
			for j := 0; j < m; j++ {
				tBuf[i*MaxN+(k+1+j)] -= scale * vWork[j]
			}
		}

		// Accumulate Q: Q[0:n, k+1:n] <- Q[0:n, k+1:n] * (I - tau v v^T)
		for i := 0; i < n; i++ {
			dot := 0.0
			for j := 0; j < m; j++ {
				dot += qBuf[i*MaxN+(k+1+j)] * vWork[j]
			}
			scale := tau * dot
			for j := 0; j < m; j++ {
				qBuf[i*MaxN+(k+1+j)] -= scale * vWork[j]
			}
		}
	}
}

// realSchur computes the real Schur decomposition A = Q * T * Q^T via
// Householder Hessenberg reduction followed by implicit Francis double-shift QR.
func realSchur(a []float64, n int, tBuf *[MaxN * MaxN]float64, qBuf *[MaxN * MaxN]float64, vWork *[MaxN]float64) bool {
	reduceToHessenberg(a, n, tBuf, qBuf, vWork)
	if n <= 2 {
		return true
	}

	const eps = 1e-13
	q := n - 1
	iter := 0
	totalIter := 0
	maxTotal := 60 * n

	for q >= 2 {
		if totalIter > maxTotal {
			return false
		}

		// Find largest active subblock [p .. q]
		p := q
		for p > 0 {
			hDiag := math.Abs(tBuf[(p-1)*MaxN+(p-1)]) + math.Abs(tBuf[p*MaxN+p])
			if hDiag == 0.0 {
				hDiag = 1.0
			}
			if math.Abs(tBuf[p*MaxN+(p-1)]) <= eps*hDiag {
				tBuf[p*MaxN+(p-1)] = 0.0
				break
			}
			p--
		}

		if p == q {
			q--
			iter = 0
			continue
		}
		if p == q-1 {
			// Check if 2x2 block actually has real eigenvalues -> split; else keep 2x2 block
			a11 := tBuf[p*MaxN+p]
			a12 := tBuf[p*MaxN+q]
			a21 := tBuf[q*MaxN+p]
			a22 := tBuf[q*MaxN+q]
			tr := a11 + a22
			df := a11 - a22
			disc := df*df + 4.0*a12*a21
			if disc >= 0.0 {
				// Standardize real 2x2 block to upper triangular with Givens rotation
				// Let lambda be the eigenvalue closer to a22
				rt := math.Sqrt(disc)
				var sgn float64 = 1.0
				if df < 0 {
					sgn = -1.0
				}
				tau := df + sgn*rt
				var cs, sn float64
				if math.Abs(a21) <= eps*(math.Abs(a11)+math.Abs(a22)) {
					cs = 1.0
					sn = 0.0
				} else {
					// Solve (a11 - lam)*cs + a12*sn = 0 or a21*cs + (a22 - lam)*sn = 0
					lam := 0.5 * (tr - sgn*rt)
					_ = lam
					// Givens on [a21, 0.5*tau]
					r := math.Hypot(0.5*tau, a21)
					cs = (0.5 * tau) / r
					sn = a21 / r
				}
				// Apply Givens G^T * T * G where G = [[cs, -sn],[sn, cs]]
				for j := p; j < n; j++ {
					t1 := tBuf[p*MaxN+j]
					t2 := tBuf[q*MaxN+j]
					tBuf[p*MaxN+j] = cs*t1 + sn*t2
					tBuf[q*MaxN+j] = -sn*t1 + cs*t2
				}
				for i := 0; i <= q; i++ {
					t1 := tBuf[i*MaxN+p]
					t2 := tBuf[i*MaxN+q]
					tBuf[i*MaxN+p] = cs*t1 + sn*t2
					tBuf[i*MaxN+q] = -sn*t1 + cs*t2
				}
				for i := 0; i < n; i++ {
					q1 := qBuf[i*MaxN+p]
					q2 := qBuf[i*MaxN+q]
					qBuf[i*MaxN+p] = cs*q1 + sn*q2
					qBuf[i*MaxN+q] = -sn*q1 + cs*q2
				}
				tBuf[q*MaxN+p] = 0.0
			}
			q -= 2
			iter = 0
			continue
		}

		// Double-shift Francis QR step on [p .. q]
		iter++
		totalIter++

		var s, d float64
		if iter == 10 || iter == 20 {
			// Exceptional shift to break symmetry
			w := math.Abs(tBuf[q*MaxN+(q-1)]) + math.Abs(tBuf[(q-1)*MaxN+(q-2)])
			s = 1.5 * w
			d = w * w
		} else {
			a11 := tBuf[(q-1)*MaxN+(q-1)]
			a12 := tBuf[(q-1)*MaxN+q]
			a21 := tBuf[q*MaxN+(q-1)]
			a22 := tBuf[q*MaxN+q]
			s = a11 + a22
			d = a11*a22 - a12*a21
		}

		// Look for two consecutive small subdiagonals to start bulge chase at m
		m := q - 2
		var x, y, z float64
		for m >= p {
			h00 := tBuf[m*MaxN+m]
			h01 := tBuf[m*MaxN+(m+1)]
			h10 := tBuf[(m+1)*MaxN+m]
			h11 := tBuf[(m+1)*MaxN+(m+1)]
			h21 := tBuf[(m+2)*MaxN+(m+1)]
			x = h00*h00 + h01*h10 - s*h00 + d
			y = h10 * (h00 + h11 - s)
			z = h10 * h21
			if m == p {
				break
			}
			hm1 := tBuf[m*MaxN+(m-1)]
			lhs := math.Abs(hm1) * (math.Abs(y) + math.Abs(z))
			rhs := eps * math.Abs(x) * (math.Abs(tBuf[(m-1)*MaxN+(m-1)]) + math.Abs(h00) + math.Abs(h11))
			if lhs <= rhs {
				break
			}
			m--
		}

		// Bulge chasing from k = m .. q-1
		for k := m; k < q; k++ {
			nr := 3
			if k == q-1 {
				nr = 2
			}
			var v [3]float64
			v[0] = x
			v[1] = y
			if nr == 3 {
				v[2] = z
			}
			tau, beta := householderReflector(v[:nr], nr)
			if tau != 0.0 {
				if k > m {
					tBuf[k*MaxN+(k-1)] = beta
					tBuf[(k+1)*MaxN+(k-1)] = 0.0
					if nr == 3 {
						tBuf[(k+2)*MaxN+(k-1)] = 0.0
					}
				} else if m > p {
					tBuf[k*MaxN+(k-1)] = -tBuf[k*MaxN+(k-1)]
				}

				// Left apply to rows [k .. k+nr-1], cols [k .. n-1]
				for j := k; j < n; j++ {
					dot := 0.0
					for r := 0; r < nr; r++ {
						dot += v[r] * tBuf[(k+r)*MaxN+j]
					}
					sc := tau * dot
					for r := 0; r < nr; r++ {
						tBuf[(k+r)*MaxN+j] -= sc * v[r]
					}
				}

				// Right apply to rows [0 .. min(k+nr, q)], cols [k .. k+nr-1]
				rmax := k + nr
				if rmax > q {
					rmax = q
				}
				for i := 0; i <= rmax; i++ {
					dot := 0.0
					for c := 0; c < nr; c++ {
						dot += tBuf[i*MaxN+(k+c)] * v[c]
					}
					sc := tau * dot
					for c := 0; c < nr; c++ {
						tBuf[i*MaxN+(k+c)] -= sc * v[c]
					}
				}

				// Accumulate Q: cols [k .. k+nr-1]
				for i := 0; i < n; i++ {
					dot := 0.0
					for c := 0; c < nr; c++ {
						dot += qBuf[i*MaxN+(k+c)] * v[c]
					}
					sc := tau * dot
					for c := 0; c < nr; c++ {
						qBuf[i*MaxN+(k+c)] -= sc * v[c]
					}
				}
			}

			if k+1 < q {
				x = tBuf[(k+1)*MaxN+k]
				y = tBuf[(k+2)*MaxN+k]
				if k+3 <= q {
					z = tBuf[(k+3)*MaxN+k]
				} else {
					z = 0.0
				}
			}
		}
	}

	// Handle final top-left 2x2 block [0..1, 0..1] if q == 1
	if q == 1 {
		a11 := tBuf[0*MaxN+0]
		a12 := tBuf[0*MaxN+1]
		a21 := tBuf[1*MaxN+0]
		a22 := tBuf[1*MaxN+1]
		tr := a11 + a22
		df := a11 - a22
		disc := df*df + 4.0*a12*a21
		if disc >= 0.0 && math.Abs(a21) > eps*(math.Abs(a11)+math.Abs(a22)) {
			rt := math.Sqrt(disc)
			var sgn float64 = 1.0
			if df < 0 {
				sgn = -1.0
			}
			tau := df + sgn*rt
			r := math.Hypot(0.5*tau, a21)
			cs := (0.5 * tau) / r
			sn := a21 / r
			_ = tr
			for j := 0; j < n; j++ {
				t1 := tBuf[0*MaxN+j]
				t2 := tBuf[1*MaxN+j]
				tBuf[0*MaxN+j] = cs*t1 + sn*t2
				tBuf[1*MaxN+j] = -sn*t1 + cs*t2
			}
			for i := 0; i <= 1; i++ {
				t1 := tBuf[i*MaxN+0]
				t2 := tBuf[i*MaxN+1]
				tBuf[i*MaxN+0] = cs*t1 + sn*t2
				tBuf[i*MaxN+1] = -sn*t1 + cs*t2
			}
			for i := 0; i < n; i++ {
				q1 := qBuf[i*MaxN+0]
				q2 := qBuf[i*MaxN+1]
				qBuf[i*MaxN+0] = cs*q1 + sn*q2
				qBuf[i*MaxN+1] = -sn*q1 + cs*q2
			}
			tBuf[1*MaxN+0] = 0.0
		}
	}
	return true
}
