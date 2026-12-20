package main

const MaxCells = 256

var (
	dx = [4]int{0, 1, 0, -1}
	dy = [4]int{-1, 0, 1, 0}
)

type Grid struct {
	W, H       int
	N          int
	CycleOrder [MaxCells]int
	CycleNext  [MaxCells]int
}

func BuildHamiltonianGrid(w, h int, g *Grid) bool {
	if w < 4 || h < 4 || w%2 != 0 || w*h > MaxCells {
		return false
	}
	g.W = w
	g.H = h
	g.N = w * h

	var path [MaxCells]int
	k := 0

	// Column 0 downward from (0,0) to (0, h-1)
	for y := 0; y < h; y++ {
		path[k] = y * w
		k++
	}
	// Bottom row right from (1, h-1) to (w-1, h-1)
	for x := 1; x < w; x++ {
		path[k] = (h-1)*w + x
		k++
	}
	// Zig-zag columns from w-1 down to 1 across rows 0..h-2
	// Since w is even, w-1 columns (1..w-1) is an odd count? Wait:
	// Let's check parity: w=4 -> cols 3,2,1 (3 cols).
	// Col 3 goes up (h-2 -> 0), Col 2 goes down (0 -> h-2), Col 1 goes up (h-2 -> 0) -> ends at (1,0) -> adjacent to (0,0)!
	// What if w=6 -> cols 5,4,3,2,1 (5 cols, always odd because w is even!).
	// Last column is always col 1 going UP to (1,0), which is adjacent to (0,0)!
	goingUp := true
	for x := w - 1; x >= 1; x-- {
		if goingUp {
			for y := h - 2; y >= 0; y-- {
				path[k] = y*w + x
				k++
			}
		} else {
			for y := 0; y <= h-2; y++ {
				path[k] = y*w + x
				k++
			}
		}
		goingUp = !goingUp
	}

	if k != g.N {
		return false
	}

	for i := 0; i < g.N; i++ {
		c := path[i]
		nxt := path[(i+1)%g.N]
		g.CycleOrder[c] = i
		g.CycleNext[c] = nxt

		// Verify Manhattan distance == 1 for every step in Hamiltonian cycle
		cx, cy := c%w, c/w
		nx, ny := nxt%w, nxt/w
		dist := cx - nx
		if dist < 0 {
			dist = -dist
		}
		dyAbs := cy - ny
		if dyAbs < 0 {
			dyAbs = -dyAbs
		}
		if dist+dyAbs != 1 {
			return false
		}
	}
	return true
}
