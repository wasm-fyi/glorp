package main

const (
	GridW    = 128
	GridH    = 128
	MaxNodes = GridW * GridH
)

type MapKind int

const (
	MapOpenPillars  MapKind = 0
	MapChamberRooms MapKind = 1
	MapSpiralCanyon MapKind = 2
	MapCityBlocks   MapKind = 3
)

type GridMap struct {
	Blocked [MaxNodes]bool
}

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func isFree(m *GridMap, x, y int) bool {
	if x < 0 || x >= GridW || y < 0 || y >= GridH {
		return false
	}
	return !m.Blocked[y*GridW+x]
}

func setRect(m *GridMap, x0, y0, x1, y1 int, val bool) {
	for y := y0; y <= y1; y++ {
		if y < 0 || y >= GridH {
			continue
		}
		for x := x0; x <= x1; x++ {
			if x < 0 || x >= GridW {
				continue
			}
			m.Blocked[y*GridW+x] = val
		}
	}
}

func clearCircle(m *GridMap, cx, cy, r int) {
	r2 := r * r
	for y := cy - r; y <= cy+r; y++ {
		if y < 0 || y >= GridH {
			continue
		}
		for x := cx - r; x <= cx+r; x++ {
			if x < 0 || x >= GridW {
				continue
			}
			dx, dy := x-cx, y-cy
			if dx*dx+dy*dy <= r2 {
				m.Blocked[y*GridW+x] = false
			}
		}
	}
}

func BuildMap(m *GridMap, kind MapKind, seed uint64) {
	for i := 0; i < MaxNodes; i++ {
		m.Blocked[i] = false
	}
	// Outer border wall
	setRect(m, 0, 0, GridW-1, 0, true)
	setRect(m, 0, GridH-1, GridW-1, GridH-1, true)
	setRect(m, 0, 0, 0, GridH-1, true)
	setRect(m, GridW-1, 0, GridW-1, GridH-1, true)

	rng := seed

	switch kind {
	case MapOpenPillars:
		for i := 0; i < 48; i++ {
			cx := 10 + int(splitmix64(&rng)%uint64(GridW-20))
			cy := 10 + int(splitmix64(&rng)%uint64(GridH-20))
			rw := 2 + int(splitmix64(&rng)%6)
			rh := 2 + int(splitmix64(&rng)%6)
			setRect(m, cx-rw, cy-rh, cx+rw, cy+rh, true)
		}
		// Diagonal rib walls with gaps
		for k := 16; k < 110; k++ {
			if k < 52 || k > 66 {
				setRect(m, k, k-1, k+1, k+1, true)
			}
			if k < 70 || k > 84 {
				setRect(m, k, 127-k-1, k+1, 127-k+1, true)
			}
		}

	case MapChamberRooms:
		// Divide into 4x4 grid of rooms with doorways
		for r := 1; r < 4; r++ {
			pos := r * 32
			setRect(m, 1, pos, GridW-2, pos+1, true)
			setRect(m, pos, 1, pos+1, GridH-2, true)
		}
		// Carve doorways along walls
		for r := 0; r < 4; r++ {
			for c := 0; c < 4; c++ {
				if c < 3 {
					wx := (c + 1) * 32
					dy := r*32 + 8 + int(splitmix64(&rng)%16)
					setRect(m, wx, dy-2, wx+1, dy+2, false)
				}
				if r < 3 {
					wy := (r + 1) * 32
					dx := c*32 + 8 + int(splitmix64(&rng)%16)
					setRect(m, dx-2, wy, dx+2, wy+1, false)
				}
				// Interior furniture/pillars
				px := c*32 + 12 + int(splitmix64(&rng)%8)
				py := r*32 + 12 + int(splitmix64(&rng)%8)
				setRect(m, px-2, py-2, px+2, py+2, true)
			}
		}

	case MapSpiralCanyon:
		// Interleaved horizontal & vertical baffles forcing diagonal weaving
		for i := 1; i < 6; i++ {
			y := i * 20
			if i%2 == 1 {
				setRect(m, 1, y, GridW-22, y+2, true)
			} else {
				setRect(m, 22, y, GridW-2, y+2, true)
			}
		}
		for i := 0; i < 24; i++ {
			cx := 14 + int(splitmix64(&rng)%uint64(GridW-28))
			cy := 14 + int(splitmix64(&rng)%uint64(GridH-28))
			setRect(m, cx-2, cy-2, cx+2, cy+2, true)
		}

	case MapCityBlocks:
		for by := 12; by < GridH-16; by += 24 {
			for bx := 12; bx < GridW-16; bx += 24 {
				if (bx+by)%48 != 0 {
					setRect(m, bx, by, bx+13, by+13, true)
				} else {
					setRect(m, bx+2, by+2, bx+11, by+11, true)
				}
			}
		}
	}

	// Ensure start/goal corners are clear
	clearCircle(m, 8, 8, 5)
	clearCircle(m, GridW-9, GridH-9, 5)
	clearCircle(m, 8, GridH-9, 5)
	clearCircle(m, GridW-9, 8, 5)
}

// LineOfSight checks exact grid traversal from (x0, y0) to (x1, y1) using Bresenham supercover.
// Prevents diagonal corner-cutting through adjacent blocked cells.
func LineOfSight(m *GridMap, idx0, idx1 int) bool {
	x0, y0 := idx0%GridW, idx0/GridW
	x1, y1 := idx1%GridW, idx1/GridW

	if !isFree(m, x0, y0) || !isFree(m, x1, y1) {
		return false
	}

	dx := x1 - x0
	sx := 1
	if dx < 0 {
		dx = -dx
		sx = -1
	}
	dy := y1 - y0
	sy := 1
	if dy < 0 {
		dy = -dy
		sy = -1
	}

	x, y := x0, y0
	if dx >= dy {
		err := 2*dy - dx
		for x != x1 {
			if err > 0 {
				// Crossing into diagonal cell (x+sx, y+sy): check both orthogonal neighbors
				if !isFree(m, x+sx, y) || !isFree(m, x, y+sy) {
					return false
				}
				y += sy
				err -= 2 * dx
			} else if err == 0 {
				// Exact corner traversal: require both flanking cells free
				if !isFree(m, x+sx, y) || !isFree(m, x, y+sy) {
					return false
				}
				y += sy
				err -= 2 * dx
			}
			x += sx
			err += 2 * dy
			if !isFree(m, x, y) {
				return false
			}
		}
	} else {
		err := 2*dx - dy
		for y != y1 {
			if err > 0 {
				if !isFree(m, x+sx, y) || !isFree(m, x, y+sy) {
					return false
				}
				x += sx
				err -= 2 * dy
			} else if err == 0 {
				if !isFree(m, x+sx, y) || !isFree(m, x, y+sy) {
					return false
				}
				x += sx
				err -= 2 * dy
			}
			y += sy
			err += 2 * dx
			if !isFree(m, x, y) {
				return false
			}
		}
	}
	return true
}
