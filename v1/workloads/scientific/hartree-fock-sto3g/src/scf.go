package main

import "math"

type SCFResult struct {
	NBasis       int
	Iters        int
	Converged    bool
	ENuc         float64
	EElec        float64
	ETotal       float64
	EMP2         float64
	HOMOLUMOGap  float64
	DipoleDebye  float64
	OrbEnergies  [MaxBasis]float64
	MullikenChg  [MaxAtoms]float64
}

// Static workspace avoids any heap allocations under TinyGo -gc=leaking.
type SCFWorkspace struct {
	basis [MaxBasis]BasisFunc
	S     [MaxBasis][MaxBasis]float64
	T     [MaxBasis][MaxBasis]float64
	V     [MaxBasis][MaxBasis]float64
	Hcore [MaxBasis][MaxBasis]float64
	Dx    [MaxBasis][MaxBasis]float64
	Dy    [MaxBasis][MaxBasis]float64
	Dz    [MaxBasis][MaxBasis]float64
	X     [MaxBasis][MaxBasis]float64
	F     [MaxBasis][MaxBasis]float64
	Fdiis [MaxBasis][MaxBasis]float64
	Fp    [MaxBasis][MaxBasis]float64
	C     [MaxBasis][MaxBasis]float64
	Cp    [MaxBasis][MaxBasis]float64
	P     [MaxBasis][MaxBasis]float64
	G     [MaxBasis][MaxBasis]float64
	tmp1  [MaxBasis][MaxBasis]float64
	tmp2  [MaxBasis][MaxBasis]float64
	tmp3  [MaxBasis][MaxBasis]float64
	jacD  [MaxBasis][MaxBasis]float64
	orthU [MaxBasis][MaxBasis]float64
	orthE [MaxBasis]float64
	eri   [MaxBasis][MaxBasis][MaxBasis][MaxBasis]float64
	// Quarter-transformation scratch buffers for MP2 (O(N^5))
	mo1   [MaxBasis][MaxBasis][MaxBasis][MaxBasis]float64
	mo2   [MaxBasis][MaxBasis][MaxBasis][MaxBasis]float64
	diis  DIISState
	rt    rTensor
	mols  [6]Molecule
	res   SCFResult
}

func nuclearRepulsion(mol *Molecule) float64 {
	e := 0.0
	for i := 0; i < mol.NAtoms; i++ {
		for j := i + 1; j < mol.NAtoms; j++ {
			dx := mol.Atoms[i].Pos.X - mol.Atoms[j].Pos.X
			dy := mol.Atoms[i].Pos.Y - mol.Atoms[j].Pos.Y
			dz := mol.Atoms[i].Pos.Z - mol.Atoms[j].Pos.Z
			r := math.Sqrt(dx*dx + dy*dy + dz*dz)
			e += float64(mol.Atoms[i].Z*mol.Atoms[j].Z) / r
		}
	}
	return e
}

func buildDensity(n, nOcc int, C, P *[MaxBasis][MaxBasis]float64) {
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			sum := 0.0
			for a := 0; a < nOcc; a++ {
				sum += C[i][a] * C[j][a]
			}
			P[i][j] = 2.0 * sum
		}
	}
}

func buildTwoElectronFock(n int, P *[MaxBasis][MaxBasis]float64, eri *[MaxBasis][MaxBasis][MaxBasis][MaxBasis]float64, G *[MaxBasis][MaxBasis]float64) {
	for i := 0; i < n; i++ {
		for j := 0; j <= i; j++ {
			sum := 0.0
			for k := 0; k < n; k++ {
				for l := 0; l < n; l++ {
					sum += P[k][l] * (eri[i][j][k][l] - 0.5*eri[i][k][j][l])
				}
			}
			G[i][j] = sum
			G[j][i] = sum
		}
	}
}

func electronicEnergy(n int, P, Hcore, F *[MaxBasis][MaxBasis]float64) float64 {
	e := 0.0
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			e += P[i][j] * (Hcore[i][j] + F[i][j])
		}
	}
	return 0.5 * e
}

// Compute MP2 second-order Moller-Plesset correlation energy via 4-index AO->MO
// quarter-transformations (O(N^5)).
func computeMP2(n, nOcc int, eps *[MaxBasis]float64, ws *SCFWorkspace) float64 {
	// Step 1: (mu nu | lam sig) -> (i nu | lam sig) for occupied i
	for i := 0; i < nOcc; i++ {
		for nu := 0; nu < n; nu++ {
			for lam := 0; lam < n; lam++ {
				for sig := 0; sig < n; sig++ {
					sum := 0.0
					for mu := 0; mu < n; mu++ {
						sum += ws.C[mu][i] * ws.eri[mu][nu][lam][sig]
					}
					ws.mo1[i][nu][lam][sig] = sum
				}
			}
		}
	}
	// Step 2: (i nu | lam sig) -> (i a | lam sig) for virtual a
	for i := 0; i < nOcc; i++ {
		for a := nOcc; a < n; a++ {
			for lam := 0; lam < n; lam++ {
				for sig := 0; sig < n; sig++ {
					sum := 0.0
					for nu := 0; nu < n; nu++ {
						sum += ws.C[nu][a] * ws.mo1[i][nu][lam][sig]
					}
					ws.mo2[i][a][lam][sig] = sum
				}
			}
		}
	}
	// Step 3: (i a | lam sig) -> (i a | j sig) for occupied j
	for i := 0; i < nOcc; i++ {
		for a := nOcc; a < n; a++ {
			for j := 0; j < nOcc; j++ {
				for sig := 0; sig < n; sig++ {
					sum := 0.0
					for lam := 0; lam < n; lam++ {
						sum += ws.C[lam][j] * ws.mo2[i][a][lam][sig]
					}
					ws.mo1[i][a][j][sig] = sum
				}
			}
		}
	}
	// Step 4: (i a | j sig) -> (i a | j b) for virtual b
	for i := 0; i < nOcc; i++ {
		for a := nOcc; a < n; a++ {
			for j := 0; j < nOcc; j++ {
				for b := nOcc; b < n; b++ {
					sum := 0.0
					for sig := 0; sig < n; sig++ {
						sum += ws.C[sig][b] * ws.mo1[i][a][j][sig]
					}
					ws.mo2[i][a][j][b] = sum
				}
			}
		}
	}

	eMP2 := 0.0
	for i := 0; i < nOcc; i++ {
		for j := 0; j < nOcc; j++ {
			for a := nOcc; a < n; a++ {
				for b := nOcc; b < n; b++ {
					iajb := ws.mo2[i][a][j][b]
					ibja := ws.mo2[i][b][j][a]
					denom := eps[i] + eps[j] - eps[a] - eps[b]
					eMP2 += iajb * (2.0*iajb - ibja) / denom
				}
			}
		}
	}
	return eMP2
}

func runRHF(mol *Molecule, ws *SCFWorkspace, res *SCFResult) {
	*res = SCFResult{}
	n := buildBasis(mol, &ws.basis)
	nOcc := mol.NElec / 2
	res.NBasis = n
	res.ENuc = nuclearRepulsion(mol)

	computeOneElectron(mol, &ws.basis, n, &ws.S, &ws.T, &ws.V, &ws.Dx, &ws.Dy, &ws.Dz, &ws.rt)
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			ws.Hcore[i][j] = ws.T[i][j] + ws.V[i][j]
		}
	}
	computeERI(&ws.basis, n, &ws.eri, &ws.rt)

	// Build symmetric orthogonalizer X = S^(-1/2)
	buildSymmetricOrthogonalizer(n, &ws.S, &ws.X, &ws.orthU, &ws.jacD, &ws.orthE)

	// Initial guess from core Hamiltonian Hcore
	simTransform(n, &ws.X, &ws.Hcore, &ws.tmp1, &ws.Fp)
	jacobiEigen(n, &ws.Fp, &ws.jacD, &res.OrbEnergies, &ws.Cp)
	matMul(n, &ws.X, &ws.Cp, &ws.C)
	buildDensity(n, nOcc, &ws.C, &ws.P)

	ws.diis.reset()
	ePrev := 0.0
	const maxIter = 80

	for iter := 1; iter <= maxIter; iter++ {
		buildTwoElectronFock(n, &ws.P, &ws.eri, &ws.G)
		for i := 0; i < n; i++ {
			for j := 0; j < n; j++ {
				ws.F[i][j] = ws.Hcore[i][j] + ws.G[i][j]
			}
		}

		eElec := electronicEnergy(n, &ws.P, &ws.Hcore, &ws.F)
		eTot := eElec + res.ENuc
		dE := math.Abs(eTot - ePrev)

		errRMS := ws.diis.push(n, &ws.F, &ws.P, &ws.S, &ws.X, &ws.tmp1, &ws.tmp2, &ws.tmp3)

		res.Iters = iter
		res.EElec = eElec
		res.ETotal = eTot

		if iter > 1 && dE < 1.0e-10 && errRMS < 1.0e-8 {
			res.Converged = true
			break
		}

		// Extrapolate Fock matrix via Pulay DIIS once >= 2 iterations stored
		fPtr := &ws.F
		if iter >= 2 && ws.diis.extrapolate(n, &ws.Fdiis) {
			fPtr = &ws.Fdiis
		}

		simTransform(n, &ws.X, fPtr, &ws.tmp1, &ws.Fp)
		jacobiEigen(n, &ws.Fp, &ws.jacD, &res.OrbEnergies, &ws.Cp)
		matMul(n, &ws.X, &ws.Cp, &ws.C)
		buildDensity(n, nOcc, &ws.C, &ws.P)
		ePrev = eTot
	}

	// Final canonical MO diagonalization of exact converged Fock matrix
	buildTwoElectronFock(n, &ws.P, &ws.eri, &ws.G)
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			ws.F[i][j] = ws.Hcore[i][j] + ws.G[i][j]
		}
	}
	simTransform(n, &ws.X, &ws.F, &ws.tmp1, &ws.Fp)
	jacobiEigen(n, &ws.Fp, &ws.jacD, &res.OrbEnergies, &ws.Cp)
	matMul(n, &ws.X, &ws.Cp, &ws.C)
	if nOcc < n {
		res.HOMOLUMOGap = res.OrbEnergies[nOcc] - res.OrbEnergies[nOcc-1]
	}

	// Mulliken population analysis: q_A = Z_A - sum_{mu on A} (P * S)_{mu,mu}
	matMul(n, &ws.P, &ws.S, &ws.tmp1)
	for a := 0; a < mol.NAtoms; a++ {
		res.MullikenChg[a] = float64(mol.Atoms[a].Z)
	}
	for mu := 0; mu < n; mu++ {
		res.MullikenChg[ws.basis[mu].AtomIdx] -= ws.tmp1[mu][mu]
	}

	// Molecular dipole moment (nuclear - electronic), converted to Debye (1 a.u. = 2.541746 Debye)
	var dipX, dipY, dipZ float64
	for a := 0; a < mol.NAtoms; a++ {
		zf := float64(mol.Atoms[a].Z)
		dipX += zf * mol.Atoms[a].Pos.X
		dipY += zf * mol.Atoms[a].Pos.Y
		dipZ += zf * mol.Atoms[a].Pos.Z
	}
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			pij := ws.P[i][j]
			dipX -= pij * ws.Dx[i][j]
			dipY -= pij * ws.Dy[i][j]
			dipZ -= pij * ws.Dz[i][j]
		}
	}
	res.DipoleDebye = 2.541746473 * math.Sqrt(dipX*dipX+dipY*dipY+dipZ*dipZ)

	// MP2 correlation energy
	if nOcc < n {
		res.EMP2 = computeMP2(n, nOcc, &res.OrbEnergies, ws)
	}
}
