package main

var gWs Workspace

func buildConstrainedPolyCase(ws *Workspace, m, n, p int, seed uint64) {
	rng := seed
	// Design matrix A: weighted smooth basis functions + random perturbations (full rank)
	for i := 0; i < m; i++ {
		t := -1.0 + 2.0*float64(i)/float64(m-1)
		tk := 1.0
		for j := 0; j < n; j++ {
			if j < 8 {
				ws.A[i*n+j] = tk
				tk *= t * 0.85
			} else {
				r := float64(int64(splitmix64(&rng)%2001)-1000) / 1000.0
				if i%n == j {
					ws.A[i*n+j] = 1.6 + 0.2*r
				} else {
					ws.A[i*n+j] = 0.25 * r
				}
			}
		}
	}

	// Constraint matrix C (p x n) with guaranteed full row rank
	for i := 0; i < p; i++ {
		for j := 0; j < n; j++ {
			if i == j {
				ws.C[i*n+j] = 2.5 + 0.1*float64(i)
			} else {
				r := float64(int64(splitmix64(&rng)%2001)-1000) / 1000.0
				ws.C[i*n+j] = 0.35 * r
			}
		}
	}

	// Generate feasible target x_ref, compute d = C*x_ref, and inconsistent b = A*x_ref + noise
	var xRef [MaxN]float64
	for j := 0; j < n; j++ {
		xRef[j] = 0.5 + 0.8*(float64(splitmix64(&rng)%1000)/1000.0)
	}
	for i := 0; i < p; i++ {
		sum := 0.0
		for j := 0; j < n; j++ {
			sum += ws.C[i*n+j] * xRef[j]
		}
		ws.D[i] = sum
	}
	for i := 0; i < m; i++ {
		sum := 0.0
		for j := 0; j < n; j++ {
			sum += ws.A[i*n+j] * xRef[j]
		}
		noise := 0.15 * float64(int64(splitmix64(&rng)%2001)-1000) / 1000.0
		ws.B[i] = sum + noise
	}
}

func buildDenseLseCase(ws *Workspace, m, n, p int, seed uint64) {
	rng := seed
	for i := 0; i < m; i++ {
		for j := 0; j < n; j++ {
			r := float64(int64(splitmix64(&rng)%2001)-1000) / 1000.0
			if i%n == j {
				ws.A[i*n+j] = 3.0 + 0.4*r
			} else {
				ws.A[i*n+j] = 0.35 * r
			}
		}
	}
	for i := 0; i < p; i++ {
		for j := 0; j < n; j++ {
			r := float64(int64(splitmix64(&rng)%2001)-1000) / 1000.0
			if i == j {
				ws.C[i*n+j] = 2.8 + 0.2*r
			} else if (j % p) == i {
				ws.C[i*n+j] = 0.9
			} else {
				ws.C[i*n+j] = 0.18 * r
			}
		}
	}
	var xRef [MaxN]float64
	for j := 0; j < n; j++ {
		xRef[j] = -0.4 + 1.4*(float64(splitmix64(&rng)%1000)/1000.0)
	}
	for i := 0; i < p; i++ {
		sum := 0.0
		for j := 0; j < n; j++ {
			sum += ws.C[i*n+j] * xRef[j]
		}
		ws.D[i] = sum
	}
	for i := 0; i < m; i++ {
		sum := 0.0
		for j := 0; j < n; j++ {
			sum += ws.A[i*n+j] * xRef[j]
		}
		ws.B[i] = sum + 0.22*float64(int64(splitmix64(&rng)%2001)-1000)/1000.0
	}
}

func foldLse(digest uint64, rep LseReport, x []float64, lam []float64) uint64 {
	digest = fnvMixF64(digest, rep.ObjectiveNorm)
	for i := 0; i < len(x); i++ {
		digest = fnvMixF64(digest, x[i])
	}
	for i := 0; i < len(lam); i++ {
		digest = fnvMixF64(digest, lam[i])
	}
	return digest
}

//go:wasmexport benchmark
func benchmark() uint64 {
	digest := uint64(0xcbf29ce484222325)

	// Case 1: Constrained polynomial/basis regression (m=64, n=16, p=4)
	buildConstrainedPolyCase(&gWs, 64, 16, 4, 0x1122334455667788)
	r1 := solveLSE(&gWs, 64, 16, 4)
	if !r1.Ok {
		return 0xDEAD0001
	}
	digest = foldLse(digest, r1, gWs.X[:16], gWs.Lam[:4])

	// Case 2: Overdetermined equilibrium fitting (m=80, n=32, p=10)
	buildDenseLseCase(&gWs, 80, 32, 10, 0x9988776655443322)
	r2 := solveLSE(&gWs, 80, 32, 10)
	if !r2.Ok {
		return 0xDEAD0002
	}
	digest = foldLse(digest, r2, gWs.X[:32], gWs.Lam[:10])

	// Case 3: Larger dense LSE (m=96, n=48, p=16)
	buildDenseLseCase(&gWs, 96, 48, 16, 0x55aa55aa12345678)
	r3 := solveLSE(&gWs, 96, 48, 16)
	if !r3.Ok {
		return 0xDEAD0003
	}
	digest = foldLse(digest, r3, gWs.X[:48], gWs.Lam[:16])

	return digest
}

func main() {}
