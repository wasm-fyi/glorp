package main

var solver PertSolver

type rng64 uint64

func (r *rng64) next() uint64 {
	*r += 0x9e3779b97f4a7c15
	z := uint64(*r)
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func buildProjectDAG(s *PertSolver, n int, seed uint64, branchFactor int) {
	s.Reset(n)
	r := rng64(seed)

	for i := 0; i < n; i++ {
		opt := float64(1+(r.next()%12)) * 0.5
		likely := opt + float64(1+(r.next()%16))*0.5
		pess := likely + float64(1+(r.next()%24))*0.5
		s.Tasks[i] = Task{
			Opt:      opt,
			Likely:   likely,
			Pess:     pess,
			Priority: uint32(r.next() & 0xffff),
		}
	}

	// Layered topological DAG with forward skip edges and milestone bottlenecks
	for u := 0; u < n-1; u++ {
		// Backbone edge to maintain connected project schedule
		nextStep := 1 + int(r.next()%3)
		if u+nextStep >= n {
			nextStep = 1
		}
		lag := float64(r.next()%5) * 0.25
		s.AddEdge(int32(u), int32(u+nextStep), lag)

		for k := 0; k < branchFactor; k++ {
			span := 1 + int(r.next()%24)
			v := u + span
			if v >= n {
				v = n - 1
			}
			if v > u {
				edgeLag := float64(r.next()%8) * 0.25
				s.AddEdge(int32(u), int32(v), edgeLag)
			}
		}
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	var acc uint64 = 14695981039346656037
	configs := [6]struct {
		n      int
		branch int
		seed   uint64
	}{
		{128, 3, 0x1122334455667788},
		{192, 4, 0x2233445566778899},
		{256, 3, 0x33445566778899aa},
		{320, 5, 0x445566778899aabb},
		{384, 4, 0x5566778899aabbcc},
		{512, 4, 0x66778899aabbccdd},
	}

	for _, cfg := range configs {
		buildProjectDAG(&solver, cfg.n, cfg.seed, cfg.branch)
		res := solver.Solve()
		acc ^= res
		acc *= 1099511628211
	}
	return acc
}

func main() {}
