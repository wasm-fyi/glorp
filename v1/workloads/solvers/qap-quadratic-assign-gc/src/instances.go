package main

type InstanceSpec struct {
	Inst        QAPInstance
	BnBNodes    int
	TabuIters   int
	MultiStarts int
}

func absInt(x int) int64 {
	if x < 0 {
		return int64(-x)
	}
	return int64(x)
}

func popcount(x int) int64 {
	var c int64
	for x != 0 {
		c += int64(x & 1)
		x >>= 1
	}
	return c
}

// initGridInstance fills q as a Nugent-style rows x cols Manhattan grid QAP
// with asymmetric skewed departmental flow and linear placement costs.
func initGridInstance(q *QAPInstance, rows, cols int, seed uint64, linearScale int64) {
	n := rows * cols
	q.N = n
	rng := newRNG(seed)

	for k := 0; k < n; k++ {
		rk, ck := k/cols, k%cols
		for l := 0; l < n; l++ {
			rl, cl := l/cols, l%cols
			q.SetD(k, l, absInt(rk-rl)+absInt(ck-cl))
		}
	}

	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			if i == j {
				q.SetF(i, j, 0)
				continue
			}
			base := int64(0)
			if ((i ^ j) & 3) == 1 {
				base = 6
			} else if ((i + j) % 5) == 0 {
				base = 3
			}
			noise := int64(rng.intn(9))
			if rng.intn(4) == 0 {
				noise = 0
			}
			q.SetF(i, j, base+noise)
		}
		for k := 0; k < n; k++ {
			q.SetC(i, k, linearScale*int64((i*3+k*5)%11))
		}
	}
}

// initHypercubeRingInstance fills q as an Esc-style Hamming + ring distance matrix
// with clustered workflow communication frequencies.
func initHypercubeRingInstance(q *QAPInstance, n int, seed uint64) {
	q.N = n
	rng := newRNG(seed)

	for k := 0; k < n; k++ {
		for l := 0; l < n; l++ {
			if k == l {
				q.SetD(k, l, 0)
				continue
			}
			ring := k - l
			if ring < 0 {
				ring = -ring
			}
			if n-ring < ring {
				ring = n - ring
			}
			ham := popcount(k ^ l)
			q.SetD(k, l, 2*ham+int64(ring))
		}
	}

	for i := 0; i < n; i++ {
		ci := i / 5
		for j := 0; j < n; j++ {
			if i == j {
				q.SetF(i, j, 0)
				continue
			}
			cj := j / 5
			var w int64
			if ci == cj {
				w = int64(4 + rng.intn(12))
			} else if rng.intn(3) == 0 {
				w = int64(1 + rng.intn(5))
			}
			q.SetF(i, j, w)
		}
		for k := 0; k < n; k++ {
			q.SetC(i, k, int64(((i+1)*(k+2))%13))
		}
	}
}

func InitBenchmarkSuite(suite *[6]InstanceSpec) {
	initGridInstance(&suite[0].Inst, 2, 4, 0x1122334455667788, 2)
	suite[0].BnBNodes = 5000
	suite[0].TabuIters = 180
	suite[0].MultiStarts = 3

	initGridInstance(&suite[1].Inst, 2, 5, 0x2233445566778899, 3)
	suite[1].BnBNodes = 4000
	suite[1].TabuIters = 240
	suite[1].MultiStarts = 3

	initGridInstance(&suite[2].Inst, 3, 5, 0x33445566778899AA, 1)
	suite[2].BnBNodes = 64
	suite[2].TabuIters = 350
	suite[2].MultiStarts = 4

	initHypercubeRingInstance(&suite[3].Inst, 20, 0x445566778899AABB)
	suite[3].BnBNodes = 32
	suite[3].TabuIters = 450
	suite[3].MultiStarts = 4

	initGridInstance(&suite[4].Inst, 4, 6, 0x5566778899AABBCC, 2)
	suite[4].BnBNodes = 24
	suite[4].TabuIters = 520
	suite[4].MultiStarts = 3

	initHypercubeRingInstance(&suite[5].Inst, 30, 0x66778899AABBCCDD)
	suite[5].BnBNodes = 16
	suite[5].TabuIters = 600
	suite[5].MultiStarts = 3
}
