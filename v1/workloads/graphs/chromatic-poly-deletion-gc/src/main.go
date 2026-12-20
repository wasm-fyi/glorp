package main

import (
	"encoding/binary"
)

var gSolver ChromaticSolver

func splitmix64(x uint64) uint64 {
	x += 0x9e3779b97f4a7c15
	x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9
	x = (x ^ (x >> 27)) * 0x94d049bb133111eb
	return x ^ (x >> 31)
}

func makePetersenGraph() BitGraph {
	var g BitGraph
	g.n = 10
	// Outer 5-cycle 0..4, inner 5-star 5..9
	for i := 0; i < 5; i++ {
		g.addEdge(i, (i+1)%5)
		g.addEdge(i, i+5)
		g.addEdge(i+5, 5+((i+2)%5))
	}
	return g
}

func makeGrotzschGraph() BitGraph {
	// 11-vertex triangle-free graph with chromatic number 4
	var g BitGraph
	g.n = 11
	for i := 0; i < 5; i++ {
		g.addEdge(i, (i+1)%5)
		g.addEdge(5+i, (i+1)%5)
		g.addEdge(5+i, (i+4)%5)
		g.addEdge(10, 5+i)
	}
	return g
}

func makeWheelGraph(n int) BitGraph {
	var g BitGraph
	g.n = n
	for i := 1; i < n; i++ {
		g.addEdge(0, i)
		next := i + 1
		if next == n {
			next = 1
		}
		g.addEdge(i, next)
	}
	return g
}

func makeDenseGraph(n int, densityPct int, seed uint64) BitGraph {
	var g BitGraph
	g.n = n
	rng := seed
	for u := 0; u < n; u++ {
		for v := u + 1; v < n; v++ {
			rng = splitmix64(rng)
			if int(rng%100) < densityPct {
				g.addEdge(u, v)
			}
		}
	}
	return g
}

func makeBiconnectedArticulated(seed uint64) BitGraph {
	// Two dense 6-vertex blocks joined at articulation vertex 5 + pendant tree tail
	var g BitGraph
	g.n = 13
	rng := seed
	for u := 0; u < 6; u++ {
		for v := u + 1; v < 6; v++ {
			if u+v != 5 {
				g.addEdge(u, v)
			}
		}
	}
	for u := 5; u < 11; u++ {
		for v := u + 1; v < 11; v++ {
			rng = splitmix64(rng)
			if (rng % 100) < 75 {
				g.addEdge(u, v)
			}
		}
	}
	g.addEdge(10, 11)
	g.addEdge(11, 12)
	return g
}

func hashPoly(p *Poly, h uint32) uint32 {
	var buf [8]byte
	h = (h ^ uint32(p.deg)) * 16777619
	for i := 0; i <= p.deg; i++ {
		binary.LittleEndian.PutUint64(buf[:], uint64(p.c[i]))
		for j := 0; j < 8; j++ {
			h = (h ^ uint32(buf[j])) * 16777619
		}
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint32 {
	gSolver.reset()
	var acc uint32 = 0x811c9dc5

	// 1. Petersen graph: P(Petersen, 2) == 0, P(Petersen, 3) == 120
	pPet := gSolver.solve(makePetersenGraph())
	if polyEval(&pPet, 2) != 0 || polyEval(&pPet, 3) != 120 {
		return 0xDEAD0001
	}
	acc = hashPoly(&pPet, acc)

	// 2. Grotzsch graph: triangle-free 4-chromatic -> P(Grotzsch, 3) == 0, P(Grotzsch, 4) > 0
	pGrot := gSolver.solve(makeGrotzschGraph())
	if polyEval(&pGrot, 3) != 0 || polyEval(&pGrot, 4) <= 0 {
		return 0xDEAD0002
	}
	acc = hashPoly(&pGrot, acc)

	// 3. Odd-rim Wheel W_7 (8 vertices, 4-chromatic) + Articulated dense graph
	pWheel := gSolver.solve(makeWheelGraph(8))
	if polyEval(&pWheel, 3) != 0 || polyEval(&pWheel, 4) <= 0 {
		return 0xDEAD0003
	}
	acc = hashPoly(&pWheel, acc)

	pArt := gSolver.solve(makeBiconnectedArticulated(0x4348524F4D413131))
	acc = hashPoly(&pArt, acc)

	// 4. Suite of dense & mid-density 11..13-vertex graphs
	densities := [5]int{78, 72, 62, 54, 82}
	sizes := [5]int{12, 11, 11, 10, 13}
	for i := 0; i < 5; i++ {
		g := makeDenseGraph(sizes[i], densities[i], 0x4348524F4D410000+uint64(i)*0x9e3779b97f4a7c15)
		p := gSolver.solve(g)
		acc = hashPoly(&p, acc)
		for k := int64(2); k <= 6; k++ {
			v := polyEval(&p, k)
			acc ^= uint32(v) ^ uint32(v>>32)
			acc = acc*16777619 + uint32(k)
		}
	}

	acc ^= gSolver.memoHits*2654435761 + gSolver.bccSplits*131 + gSolver.recCalls
	return acc
}

func main() {}
