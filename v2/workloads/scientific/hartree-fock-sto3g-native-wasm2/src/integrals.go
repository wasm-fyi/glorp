package main

import "math"

// McMurchie-Davidson Hermite expansion coefficient E_t^{i,j} for i,j in {0,1,2}
// representing x_A^i x_B^j exp(-a x_A^2 - b x_B^2) = sum_t E_t^{i,j} Lambda_t(x_P).
// Note: we allow i,j up to 2 to evaluate kinetic energy integrals exact analytically.
func hermiteE(i, j, t int, qx, a, b float64) float64 {
	if t < 0 || t > i+j {
		return 0.0
	}
	p := a + b
	q := a * b / p
	if i == 0 && j == 0 && t == 0 {
		return math.Exp(-q * qx * qx)
	}
	if j == 0 {
		return (0.5/p)*hermiteE(i-1, 0, t-1, qx, a, b) -
			(q*qx/a)*hermiteE(i-1, 0, t, qx, a, b) +
			float64(t+1)*hermiteE(i-1, 0, t+1, qx, a, b)
	}
	return (0.5/p)*hermiteE(i, j-1, t-1, qx, a, b) +
		(q*qx/b)*hermiteE(i, j-1, t, qx, a, b) +
		float64(t+1)*hermiteE(i, j-1, t+1, qx, a, b)
}

// Fast specialized Hermite table E[t] for s/p pairs (i, j in {0, 1}, t in {0, 1, 2})
func hermiteE3(i, j int, qx, a, b float64) [3]float64 {
	var e [3]float64
	p := a + b
	inv2p := 0.5 / p
	q := a * b / p
	k := math.Exp(-q * qx * qx)
	if i == 0 && j == 0 {
		e[0] = k
		return e
	}
	if i == 1 && j == 0 {
		e[0] = -(b / p) * qx * k
		e[1] = inv2p * k
		return e
	}
	if i == 0 && j == 1 {
		e[0] = (a / p) * qx * k
		e[1] = inv2p * k
		return e
	}
	// i == 1 && j == 1
	pa := -(b / p) * qx
	pb := (a / p) * qx
	e[0] = (pa*pb + inv2p) * k
	e[1] = (pa + pb) * inv2p * k
	e[2] = inv2p * inv2p * k
	return e
}

func overlapPrim(a float64, l1, m1, n1 int, A Vec3, b float64, l2, m2, n2 int, B Vec3) float64 {
	s1 := hermiteE(l1, l2, 0, A.X-B.X, a, b)
	s2 := hermiteE(m1, m2, 0, A.Y-B.Y, a, b)
	s3 := hermiteE(n1, n2, 0, A.Z-B.Z, a, b)
	pref := math.Pow(math.Pi/(a+b), 1.5)
	return pref * s1 * s2 * s3
}

func kineticPrim(a float64, l1, m1, n1 int, A Vec3, b float64, l2, m2, n2 int, B Vec3) float64 {
	term0 := b * float64(2*(l2+m2+n2)+3) * overlapPrim(a, l1, m1, n1, A, b, l2, m2, n2, B)
	term1 := -2.0 * b * b * (overlapPrim(a, l1, m1, n1, A, b, l2+2, m2, n2, B) +
		overlapPrim(a, l1, m1, n1, A, b, l2, m2+2, n2, B) +
		overlapPrim(a, l1, m1, n1, A, b, l2, m2, n2+2, B))
	term2 := 0.0
	if l2 >= 2 {
		term2 += float64(l2*(l2-1)) * overlapPrim(a, l1, m1, n1, A, b, l2-2, m2, n2, B)
	}
	if m2 >= 2 {
		term2 += float64(m2*(m2-1)) * overlapPrim(a, l1, m1, n1, A, b, l2, m2-2, n2, B)
	}
	if n2 >= 2 {
		term2 += float64(n2*(n2-1)) * overlapPrim(a, l1, m1, n1, A, b, l2, m2, n2-2, B)
	}
	return term0 + term1 - 0.5*term2
}

// Compute Hermite Coulomb auxiliary tensor R_{t,u,v}^n(p, PC) for t+u+v <= maxOrder (<= 4)
// using bottom-up recurrence from Boys values F_n(p * |PC|^2).
type rTensor [5][5][5][5]float64 // [n][t][u][v]

func computeRTensor(maxOrder int, p float64, px, py, pz float64, R *rTensor) {
	r2 := px*px + py*py + pz*pz
	T := p * r2
	var boys [7]float64
	boysArray(maxOrder, T, &boys)

	// Base case: R_{0,0,0}^n = (-2p)^n * F_n(T)
	pow := 1.0
	neg2p := -2.0 * p
	for n := 0; n <= maxOrder; n++ {
		R[n][0][0][0] = pow * boys[n]
		pow *= neg2p
	}

	// Build up t, u, v by total order s = t + u + v = 1..maxOrder
	for s := 1; s <= maxOrder; s++ {
		maxN := maxOrder - s
		for t := 0; t <= s; t++ {
			for u := 0; u <= s-t; u++ {
				v := s - t - u
				for n := 0; n <= maxN; n++ {
					var val float64
					if t > 0 {
						val = px * R[n+1][t-1][u][v]
						if t > 1 {
							val += float64(t-1) * R[n+1][t-2][u][v]
						}
					} else if u > 0 {
						val = py * R[n+1][0][u-1][v]
						if u > 1 {
							val += float64(u-1) * R[n+1][0][u-2][v]
						}
					} else {
						val = pz * R[n+1][0][0][v-1]
						if v > 1 {
							val += float64(v-1) * R[n+1][0][0][v-2]
						}
					}
					R[n][t][u][v] = val
				}
			}
		}
	}
}

func nuclearPrim(
	a float64, l1, m1, n1 int, A Vec3,
	b float64, l2, m2, n2 int, B Vec3,
	C Vec3,
	R *rTensor,
) float64 {
	p := a + b
	Px := (a*A.X + b*B.X) / p
	Py := (a*A.Y + b*B.Y) / p
	Pz := (a*A.Z + b*B.Z) / p

	ex := hermiteE3(l1, l2, A.X-B.X, a, b)
	ey := hermiteE3(m1, m2, A.Y-B.Y, a, b)
	ez := hermiteE3(n1, n2, A.Z-B.Z, a, b)

	maxOrd := l1 + l2 + m1 + m2 + n1 + n2
	computeRTensor(maxOrd, p, Px-C.X, Py-C.Y, Pz-C.Z, R)

	sum := 0.0
	for t := 0; t <= l1+l2; t++ {
		et := ex[t]
		if et == 0.0 {
			continue
		}
		for u := 0; u <= m1+m2; u++ {
			etu := et * ey[u]
			if etu == 0.0 {
				continue
			}
			for v := 0; v <= n1+n2; v++ {
				sum += etu * ez[v] * R[0][t][u][v]
			}
		}
	}
	return (2.0 * math.Pi / p) * sum
}

// Two-electron repulsion integral over 4 Cartesian s/p Gaussian primitives:
// (ab|cd) = 2 pi^(5/2) / (p q sqrt(p+q)) * sum E_t^{ab} E_u^{ab} E_v^{ab}
//           * sum (-1)^(tau+nu+phi) E_tau^{cd} E_nu^{cd} E_phi^{cd} R_{t+tau, u+nu, v+phi}^0(alpha, PQ)
func eriPrim(
	a float64, la, ma, na int, A Vec3,
	b float64, lb, mb, nb int, B Vec3,
	c float64, lc, mc, nc int, C Vec3,
	d float64, ld, md, nd int, D Vec3,
	R *rTensor,
) float64 {
	p := a + b
	q := c + d
	alpha := p * q / (p + q)

	Px := (a*A.X + b*B.X) / p
	Py := (a*A.Y + b*B.Y) / p
	Pz := (a*A.Z + b*B.Z) / p

	Qx := (c*C.X + d*D.X) / q
	Qy := (c*C.Y + d*D.Y) / q
	Qz := (c*C.Z + d*D.Z) / q

	exAB := hermiteE3(la, lb, A.X-B.X, a, b)
	eyAB := hermiteE3(ma, mb, A.Y-B.Y, a, b)
	ezAB := hermiteE3(na, nb, A.Z-B.Z, a, b)

	exCD := hermiteE3(lc, ld, C.X-D.X, c, d)
	eyCD := hermiteE3(mc, md, C.Y-D.Y, c, d)
	ezCD := hermiteE3(nc, nd, C.Z-D.Z, c, d)

	tMax := la + lb
	uMax := ma + mb
	vMax := na + nb
	tauMax := lc + ld
	nuMax := mc + md
	phiMax := nc + nd
	maxOrd := tMax + uMax + vMax + tauMax + nuMax + phiMax

	computeRTensor(maxOrd, alpha, Px-Qx, Py-Qy, Pz-Qz, R)

	// Fast path for (ss|ss)
	if maxOrd == 0 {
		pref := 2.0 * math.Pow(math.Pi, 2.5) / (p * q * math.Sqrt(p+q))
		return pref * exAB[0] * eyAB[0] * ezAB[0] * exCD[0] * eyCD[0] * ezCD[0] * R[0][0][0][0]
	}

	sum := 0.0
	for t := 0; t <= tMax; t++ {
		et := exAB[t]
		if et == 0.0 {
			continue
		}
		for u := 0; u <= uMax; u++ {
			etu := et * eyAB[u]
			if etu == 0.0 {
				continue
			}
			for v := 0; v <= vMax; v++ {
				etuv := etu * ezAB[v]
				if etuv == 0.0 {
					continue
				}
				inner := 0.0
				for tau := 0; tau <= tauMax; tau++ {
					etau := exCD[tau]
					if etau == 0.0 {
						continue
					}
					for nu := 0; nu <= nuMax; nu++ {
						etaunu := etau * eyCD[nu]
						if etaunu == 0.0 {
							continue
						}
						for phi := 0; phi <= phiMax; phi++ {
							ephi := ezCD[phi]
							if ephi == 0.0 {
								continue
							}
							sign := 1.0
							if ((tau + nu + phi) & 1) != 0 {
								sign = -1.0
							}
							inner += sign * etaunu * ephi * R[0][t+tau][u+nu][v+phi]
						}
					}
				}
				sum += etuv * inner
			}
		}
	}

	const twoPi52 = 34.986836655249725 // 2 * pi^(5/2)
	return (twoPi52 / (p * q * math.Sqrt(p+q))) * sum
}

// Compute contracted 1-electron integrals S, T, V, dipole matrices Dx/Dy/Dz
func computeOneElectron(
	mol *Molecule,
	basis *[MaxBasis]BasisFunc,
	nBasis int,
	S, T, V, Dx, Dy, Dz *[MaxBasis][MaxBasis]float64,
	R *rTensor,
) {
	for i := 0; i < nBasis; i++ {
		bi := &basis[i]
		for j := 0; j <= i; j++ {
			bj := &basis[j]
			var sVal, tVal, vVal, dxVal, dyVal, dzVal float64
			for p := 0; p < bi.NPrims; p++ {
				pi := bi.Prims[p]
				wi := pi.Coeff * pi.Norm
				for q := 0; q < bj.NPrims; q++ {
					pj := bj.Prims[q]
					w := wi * pj.Coeff * pj.Norm
					sij := overlapPrim(pi.Alpha, bi.L, bi.M, bi.N, bi.Center,
						pj.Alpha, bj.L, bj.M, bj.N, bj.Center)
					sVal += w * sij
					tVal += w * kineticPrim(pi.Alpha, bi.L, bi.M, bi.N, bi.Center,
						pj.Alpha, bj.L, bj.M, bj.N, bj.Center)

					// Dipole <i|x|j> = <i|(x-Ax)+Ax|j> = <i(L+1)|j> + Ax * <i|j>
					dxVal += w * (overlapPrim(pi.Alpha, bi.L+1, bi.M, bi.N, bi.Center,
						pj.Alpha, bj.L, bj.M, bj.N, bj.Center) + bi.Center.X*sij)
					dyVal += w * (overlapPrim(pi.Alpha, bi.L, bi.M+1, bi.N, bi.Center,
						pj.Alpha, bj.L, bj.M, bj.N, bj.Center) + bi.Center.Y*sij)
					dzVal += w * (overlapPrim(pi.Alpha, bi.L, bi.M, bi.N+1, bi.Center,
						pj.Alpha, bj.L, bj.M, bj.N, bj.Center) + bi.Center.Z*sij)

					for a := 0; a < mol.NAtoms; a++ {
						atom := mol.Atoms[a]
						vVal -= float64(atom.Z) * w * nuclearPrim(
							pi.Alpha, bi.L, bi.M, bi.N, bi.Center,
							pj.Alpha, bj.L, bj.M, bj.N, bj.Center,
							atom.Pos, R)
					}
				}
			}
			S[i][j], S[j][i] = sVal, sVal
			T[i][j], T[j][i] = tVal, tVal
			V[i][j], V[j][i] = vVal, vVal
			Dx[i][j], Dx[j][i] = dxVal, dxVal
			Dy[i][j], Dy[j][i] = dyVal, dyVal
			Dz[i][j], Dz[j][i] = dzVal, dzVal
		}
	}
}

// Compute full 4-index ERI tensor exploiting 8-fold permutational symmetry:
// (ij|kl) = (ji|kl) = (ij|lk) = (ji|lk) = (kl|ij) = (lk|ij) = (kl|ji) = (lk|ji)
func computeERI(
	basis *[MaxBasis]BasisFunc,
	nBasis int,
	eri *[MaxBasis][MaxBasis][MaxBasis][MaxBasis]float64,
	R *rTensor,
) {
	for i := 0; i < nBasis; i++ {
		bi := &basis[i]
		for j := 0; j <= i; j++ {
			bj := &basis[j]
			ij := i*(i+1)/2 + j
			for k := 0; k < nBasis; k++ {
				bk := &basis[k]
				for l := 0; l <= k; l++ {
					kl := k*(k+1)/2 + l
					if kl > ij {
						continue
					}
					bl := &basis[l]

					val := 0.0
					for p := 0; p < bi.NPrims; p++ {
						pi := bi.Prims[p]
						wi := pi.Coeff * pi.Norm
						for q := 0; q < bj.NPrims; q++ {
							pj := bj.Prims[q]
							wij := wi * pj.Coeff * pj.Norm
							for r := 0; r < bk.NPrims; r++ {
								pk := bk.Prims[r]
								wijk := wij * pk.Coeff * pk.Norm
								for s := 0; s < bl.NPrims; s++ {
									pl := bl.Prims[s]
									w := wijk * pl.Coeff * pl.Norm
									val += w * eriPrim(
										pi.Alpha, bi.L, bi.M, bi.N, bi.Center,
										pj.Alpha, bj.L, bj.M, bj.N, bj.Center,
										pk.Alpha, bk.L, bk.M, bk.N, bk.Center,
										pl.Alpha, bl.L, bl.M, bl.N, bl.Center,
										R,
									)
								}
							}
						}
					}

					// Fill all 8 symmetry-equivalent entries
					eri[i][j][k][l] = val
					eri[j][i][k][l] = val
					eri[i][j][l][k] = val
					eri[j][i][l][k] = val
					eri[k][l][i][j] = val
					eri[l][k][i][j] = val
					eri[k][l][j][i] = val
					eri[l][k][j][i] = val
				}
			}
		}
	}
}
