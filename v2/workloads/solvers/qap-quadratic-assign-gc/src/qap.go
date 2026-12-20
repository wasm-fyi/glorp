package main

const maxN = 32

// QAPInstance represents a Quadratic Assignment Problem of size N <= maxN.
// Objective: min_p sum_{i,j} F[i,j]*D[p[i],p[j]] + sum_i C[i,p[i]]
type QAPInstance struct {
	N int
	F [maxN * maxN]int64
	D [maxN * maxN]int64
	C [maxN * maxN]int64
}

func (q *QAPInstance) SetF(i, j int, v int64) {
	q.F[i*q.N+j] = v
}

func (q *QAPInstance) SetD(i, j int, v int64) {
	q.D[i*q.N+j] = v
}

func (q *QAPInstance) SetC(i, k int, v int64) {
	q.C[i*q.N+k] = v
}

func (q *QAPInstance) GetF(i, j int) int64 {
	return q.F[i*q.N+j]
}

func (q *QAPInstance) GetD(i, j int) int64 {
	return q.D[i*q.N+j]
}

func (q *QAPInstance) GetC(i, k int) int64 {
	return q.C[i*q.N+k]
}

func EvaluateObjective(q *QAPInstance, perm []int) int64 {
	n := q.N
	var total int64
	for i := 0; i < n; i++ {
		pi := perm[i]
		total += q.C[i*n+pi]
		fRow := i * n
		dRow := pi * n
		for j := 0; j < n; j++ {
			total += q.F[fRow+j] * q.D[dRow+perm[j]]
		}
	}
	return total
}

func VerifyPermutation(perm []int, n int) bool {
	if len(perm) < n {
		return false
	}
	var seen [maxN]bool
	for i := 0; i < n; i++ {
		v := perm[i]
		if v < 0 || v >= n || seen[v] {
			return false
		}
		seen[v] = true
	}
	return true
}

type splitMix64 struct {
	state uint64
}

func newRNG(seed uint64) splitMix64 {
	return splitMix64{state: seed}
}

func (r *splitMix64) next() uint64 {
	r.state += 0x9e3779b97f4a7c15
	z := r.state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func (r *splitMix64) intn(n int) int {
	if n <= 1 {
		return 0
	}
	return int(r.next() % uint64(n))
}
