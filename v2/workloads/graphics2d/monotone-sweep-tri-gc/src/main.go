package main

import "math"

var g_ws = newWorkspace()

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

func quant(v float64) uint64 {
	s := v * 10000.0
	if s >= 0 {
		return uint64(int64(s + 0.5))
	}
	return uint64(int64(s - 0.5))
}

func ringSignedArea(pts []Pt) float64 {
	a := 0.0
	n := len(pts)
	for i := 0; i < n; i++ {
		j := (i + 1) % n
		a += pts[i].X*pts[j].Y - pts[j].X*pts[i].Y
	}
	return 0.5 * a
}

func runCase(rings [][]Pt, h uint64) (uint64, bool) {
	g_ws.reset()
	expectedArea := 0.0
	totalVerts := 0
	for _, r := range rings {
		g_ws.addRing(r)
		expectedArea += ringSignedArea(r)
		totalVerts += len(r)
	}
	numHoles := len(rings) - 1
	expectedTris := totalVerts + 2*numHoles - 2

	g_ws.runTriangulation()

	if len(g_ws.Tris) != expectedTris {
		return uint64(len(g_ws.Faces))<<32 | uint64(len(g_ws.Diags))<<16 | uint64(len(g_ws.Tris)), false
	}

	triArea := 0.0
	for _, t := range g_ws.Tris {
		a := orient(g_ws.Verts[t.A], g_ws.Verts[t.B], g_ws.Verts[t.C]) * 0.5
		if a <= 1e-8 {
			return 0xBAD0, false
		}
		triArea += a
		h = fnv64(h, uint64(t.A))
		h = fnv64(h, uint64(t.B))
		h = fnv64(h, uint64(t.C))
	}

	if math.Abs(triArea-expectedArea) > 1e-3 {
		return 0xBAD1, false
	}

	h = fnv64(h, uint64(len(g_ws.Faces)))
	h = fnv64(h, uint64(len(g_ws.Diags)))
	h = fnv64(h, quant(triArea))
	return h, true
}

func runMonotoneWorkload() uint64 {
	h := uint64(14695981039346656037)

	// 1. Concave serrated comb with multiple Split/Merge vertices (CCW)
	comb := []Pt{
		{0, 0}, {32, 0}, {32, 22}, {26, 22},
		{24, 7}, {20, 7}, {18, 20}, {14, 20},
		{12, 6}, {8, 6}, {6, 18}, {0, 18},
	}
	var ok bool
	if h, ok = runCase([][]Pt{comb}, h); !ok {
		return 0xDEAD0001 | (h << 16)
	}

	// 2. Outer notched frame with 2 interior diamond holes (outer CCW, holes CW)
	frameOuter := []Pt{
		{0, 0}, {40, 0}, {40, 30}, {24, 30}, {20, 24}, {16, 30}, {0, 30},
	}
	hole1 := []Pt{
		{10, 8}, {5, 14}, {10, 20}, {15, 14},
	}
	hole2 := []Pt{
		{30, 8}, {25, 15}, {30, 22}, {35, 15},
	}
	if h, ok = runCase([][]Pt{frameOuter, hole1, hole2}, h); !ok {
		return 0xDEAD0002 | (h << 16)
	}

	// 3. 12-pointed concave star (CCW) with off-center hexagonal hole (CW)
	star := make([]Pt, 24)
	for i := 0; i < 24; i++ {
		r := 28.0
		if (i & 1) == 1 {
			r = 14.5
		}
		// Slightly perturb angles so no two vertices share exact Y
		ang := float64(i)*(math.Pi/12.0) + 0.031
		star[i] = Pt{50.0 + r*math.Cos(ang), 50.0 + r*math.Sin(ang)}
	}
	hexHole := make([]Pt, 6)
	for i := 0; i < 6; i++ {
		ang := -float64(i)*(math.Pi/3.0) + 0.07
		hexHole[i] = Pt{51.0 + 6.5*math.Cos(ang), 49.5 + 6.5*math.Sin(ang)}
	}
	if h, ok = runCase([][]Pt{star, hexHole}, h); !ok {
		return 0xDEAD0003 | (h << 16)
	}

	// 4. Stepped spiral labyrinth with 1 concave hole
	labyrinth := []Pt{
		{0, 0}, {50, 0}, {50, 50}, {10, 50}, {10, 12},
		{38, 12}, {38, 38}, {20, 38}, {20, 22}, {28, 22},
		{28, 30}, {24, 30}, {24, 26}, {22, 26}, {22, 34},
		{34, 34}, {34, 16}, {14, 16}, {14, 46}, {46, 46},
		{46, 4}, {0, 4},
	}
	labHole := []Pt{
		{5, 20}, {3, 28}, {6, 36}, {8, 28},
	}
	if h, ok = runCase([][]Pt{labyrinth, labHole}, h); !ok {
		return 0xDEAD0004 | (h << 16)
	}

	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	return runMonotoneWorkload()
}

func main() {}
