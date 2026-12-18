package main

const (
	MaxNodes = 256
	MaxAdj   = 16
)

type Cfg struct {
	NumNodes int32
	Succ     [MaxNodes][MaxAdj]int32
	NumSucc  [MaxNodes]int32
	Pred     [MaxNodes][MaxAdj]int32
	NumPred  [MaxNodes]int32
}

func (c *Cfg) Init(n int32) {
	c.NumNodes = n
	for i := int32(0); i < n; i++ {
		c.NumSucc[i] = 0
		c.NumPred[i] = 0
	}
}

func (c *Cfg) AddEdge(u, v int32) {
	if u < 0 || v < 0 || u >= c.NumNodes || v >= c.NumNodes {
		return
	}
	// Avoid duplicate edges
	ns := c.NumSucc[u]
	for i := int32(0); i < ns; i++ {
		if c.Succ[u][i] == v {
			return
		}
	}
	if ns < MaxAdj && c.NumPred[v] < MaxAdj {
		c.Succ[u][ns] = v
		c.NumSucc[u] = ns + 1
		np := c.NumPred[v]
		c.Pred[v][np] = u
		c.NumPred[v] = np + 1
	}
}

// Nested 3-deep natural loops with siblings
func (c *Cfg) BuildNestedNatural() {
	c.Init(10)
	// 0 -> 1 -> 2 -> 3 -> 4 -> 5 -> 6 -> 7 -> 8 -> 9
	// loops: 1<-5, 2<-4, 6<-8
	c.AddEdge(0, 1)
	c.AddEdge(1, 2)
	c.AddEdge(2, 3)
	c.AddEdge(3, 4)
	c.AddEdge(4, 2) // inner loop header 2
	c.AddEdge(4, 5)
	c.AddEdge(5, 1) // outer loop header 1
	c.AddEdge(5, 6)
	c.AddEdge(6, 7)
	c.AddEdge(7, 8)
	c.AddEdge(8, 6) // sibling loop header 6
	c.AddEdge(8, 9)
}

// Irreducible loop inside outer reducible loop:
// 0 -> 1 -> {2, 3}, 2 <-> 3, {2,3} -> 4 -> 1, 4 -> 5
func (c *Cfg) BuildNestedIrreducible() {
	c.Init(6)
	c.AddEdge(0, 1)
	c.AddEdge(1, 2)
	c.AddEdge(1, 3)
	c.AddEdge(2, 3)
	c.AddEdge(3, 2)
	c.AddEdge(2, 4)
	c.AddEdge(3, 4)
	c.AddEdge(4, 1)
	c.AddEdge(4, 5)
}

func xorshift64(s *uint64) uint64 {
	x := *s
	x ^= x << 13
	x ^= x >> 7
	x ^= x << 17
	*s = x
	return x
}

func (c *Cfg) BuildProcedural(seed uint64, n int32, injectIrred bool) {
	if n > MaxNodes {
		n = MaxNodes
	}
	c.Init(n)
	rng := seed | 1

	// Backbone forward path + diamonds + nested back-edges
	for i := int32(0); i < n-1; i++ {
		c.AddEdge(i, i+1)
		if i+2 < n && (xorshift64(&rng)%3) != 0 {
			jump := i + 2 + int32(xorshift64(&rng)%5)
			if jump >= n {
				jump = n - 1
			}
			c.AddEdge(i, jump)
		}
		// Add loop back-edges
		if i >= 4 && (xorshift64(&rng)%5) == 0 {
			span := int32(2 + xorshift64(&rng)%14)
			hdr := i - span
			if hdr < 1 {
				hdr = 1
			}
			c.AddEdge(i, hdr)
		}
		// Self-loops occasionally
		if i >= 2 && (xorshift64(&rng)%17) == 0 {
			c.AddEdge(i, i)
		}
	}

	if injectIrred && n >= 24 {
		// Inject 2 irreducible multi-entry cycles
		for k := int32(0); k < 2; k++ {
			base := int32(6 + k*10)
			if base+5 < n {
				c.AddEdge(base-1, base)
				c.AddEdge(base-1, base+2)
				c.AddEdge(base, base+1)
				c.AddEdge(base+1, base+2)
				c.AddEdge(base+2, base+3)
				c.AddEdge(base+3, base)
			}
		}
	}
}
