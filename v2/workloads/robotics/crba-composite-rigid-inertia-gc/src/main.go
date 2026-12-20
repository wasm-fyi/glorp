package main

import "math"

var (
	gTree RigidBodyTree
	gWs   CrbaWorkspace
)

func mix64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	h ^= h >> 33
	return h
}

func quantMix(h uint64, v, scale float64) uint64 {
	q := int64(math.Round(v * scale))
	return mix64(h, uint64(q))
}

func verifyCrbaAgainstRnea() uint64 {
	var q, zero, unitAcc, tau [NumBodies]float64
	for i := 0; i < NumBodies; i++ {
		q[i] = 0.28*math.Sin(float64(i)*0.7+0.3) - 0.12*math.Cos(float64(i)*0.4)
		if i == 14 {
			q[i] = 0.08
		}
	}

	computeCRBA(&gTree, &q, &gWs)

	for i := 0; i < NumBodies; i++ {
		for j := i + 1; j < NumBodies; j++ {
			if math.Abs(gWs.M[i*NumBodies+j]-gWs.M[j*NumBodies+i]) > 1e-12 {
				return 0xDEAD0001
			}
		}
	}

	for j := 0; j < NumBodies; j++ {
		for k := 0; k < NumBodies; k++ {
			if k == j {
				unitAcc[k] = 1.0
			} else {
				unitAcc[k] = 0.0
			}
		}
		computeRNEA(&gTree, &gWs, &q, &zero, &unitAcc, 0.0, &tau)
		for i := 0; i < NumBodies; i++ {
			if math.Abs(gWs.M[i*NumBodies+j]-tau[i]) > 1e-9 {
				return 0xDEAD0002
			}
		}
	}

	ok, _ := choleskySPD(&gWs)
	if !ok {
		return 0xDEAD0003
	}

	return 0
}

//go:wasmexport benchmark
func benchmark() uint64 {
	initWholeBodyHumanoidTree(&gTree)

	if err := verifyCrbaAgainstRnea(); err != 0 {
		return err
	}

	digest := uint64(14695981039346656037)
	var q, qd [NumBodies]float64

	for step := 0; step < 64; step++ {
		t := float64(step) * 0.095
		for i := 0; i < NumBodies; i++ {
			phase := float64(i)*0.41 + 0.15
			freq := 1.1 + 0.17*float64(i%5)
			amp := 0.55
			if i == 14 {
				amp = 0.12
			}
			s, c := math.Sincos(freq*t + phase)
			q[i] = amp * s
			qd[i] = amp * freq * c
		}

		computeCRBA(&gTree, &q, &gWs)
		ok, cholDiag := choleskySPD(&gWs)
		if !ok {
			return 0xDEAD0004
		}

		ke := 0.0
		trace := 0.0
		for i := 0; i < NumBodies; i++ {
			trace += gWs.M[i*NumBodies+i]
			rowDot := 0.0
			for j := 0; j < NumBodies; j++ {
				rowDot += gWs.M[i*NumBodies+j] * qd[j]
			}
			ke += 0.5 * qd[i] * rowDot
		}

		digest = quantMix(digest, ke, 1000000.0)
		digest = quantMix(digest, trace, 1000000.0)
		digest = quantMix(digest, cholDiag, 1000000.0)

		if (step & 7) == 0 {
			for i := 0; i < NumBodies; i++ {
				for j := i; j < NumBodies; j++ {
					digest = quantMix(digest, gWs.M[i*NumBodies+j], 100000.0)
				}
			}
		}
	}

	return digest
}

func main() {}
