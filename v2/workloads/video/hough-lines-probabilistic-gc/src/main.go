package main

var (
	gHough HoughEngine
	gGray  [ImgPixels]uint8
)

func fnv1a64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xff
		h *= 1099511628211
	}
	return h
}

func drawLineEdge(x0, y0, x1, y1 int32) {
	dx := x1 - x0
	if dx < 0 {
		dx = -dx
	}
	dy := y1 - y0
	if dy < 0 {
		dy = -dy
	}
	sx := int32(-1)
	if x0 < x1 {
		sx = 1
	}
	sy := int32(-1)
	if y0 < y1 {
		sy = 1
	}
	err := dx - dy
	x, y := x0, y0
	for {
		gHough.SetEdgePixel(x, y)
		if x == x1 && y == y1 {
			break
		}
		e2 := 2 * err
		if e2 > -dy {
			err -= dy
			x += sx
		}
		if e2 < dx {
			err += dx
			y += sy
		}
	}
}

func absI32(x int32) int32 {
	if x < 0 {
		return -x
	}
	return x
}

func verifyKAT() bool {
	gHough.Reset()
	// Draw 3 clear distinct lines: horizontal, vertical, and 45-deg diagonal
	drawLineEdge(20, 30, 120, 30)  // horizontal theta=90
	drawLineEdge(140, 15, 140, 95) // vertical theta=0
	drawLineEdge(15, 45, 75, 105)  // diagonal +45 deg (theta=135)

	n := gHough.DetectLinesPPHT(ImgW, ImgH, 24, 35, 3)
	if n < 3 {
		return false
	}

	foundHoriz := false
	foundVert := false
	foundDiag := false
	for i := 0; i < n; i++ {
		s := gHough.segments[i]
		dx := s.x2 - s.x1
		dy := s.y2 - s.y1
		lenSq := dx*dx + dy*dy
		if absI32(s.y1-30) <= 1 && absI32(s.y2-30) <= 1 && lenSq >= 70*70 {
			foundHoriz = true
		}
		if absI32(s.x1-140) <= 1 && absI32(s.x2-140) <= 1 && lenSq >= 60*60 {
			foundVert = true
		}
		if absI32((s.x2-s.x1)-(s.y2-s.y1)) <= 4 && lenSq >= 50*50 {
			foundDiag = true
		}
	}

	return foundHoriz && foundVert && foundDiag
}

func renderRoadLaneScene() {
	for y := 0; y < ImgH; y++ {
		for x := 0; x < ImgW; x++ {
			v := int32(45 + y/2)
			// Horizon at y = 36
			if y < 36 {
				v = 190
			}
			// Left & right road lane boundaries converging at (80, 36)
			if y >= 38 {
				leftLane := 80 - (y-36)*70/84
				rightLane := 80 + (y-36)*70/84
				if absI32(int32(x)-int32(leftLane)) <= 1 || absI32(int32(x)-int32(rightLane)) <= 1 {
					v = 240
				}
				// Center dashed divider
				if absI32(int32(x)-80) <= 1 && ((y/10)&1) == 0 {
					v = 235
				}
			}
			// Roadside building silhouettes in sky
			if x >= 12 && x <= 42 && y >= 10 && y <= 36 {
				v = 75
			}
			if x >= 115 && x <= 148 && y >= 8 && y <= 36 {
				v = 65
			}
			gGray[y*ImgW+x] = uint8(v)
		}
	}
}

func renderArchitecturalScene() {
	for y := 0; y < ImgH; y++ {
		for x := 0; x < ImgW; x++ {
			v := uint8(35)
			// Main facade box + window grid
			if x >= 24 && x <= 136 && y >= 28 && y <= 108 {
				v = 165
				if (x%24) >= 8 && (x%24) <= 18 && (y%20) >= 6 && (y%20) <= 14 {
					v = 45
				}
			}
			// Pitched roof triangle
			if y >= 8 && y < 28 {
				span := (y - 8) * 56 / 20
				if x >= 80-span && x <= 80+span {
					v = 115
				}
			}
			gGray[y*ImgW+x] = v
		}
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	h := uint64(14695981039346656037)

	// Scene 1: Highway lane markings + horizon + buildings
	gHough.Reset()
	renderRoadLaneScene()
	gHough.ExtractSobelEdges(gGray[:], ImgW, ImgH, 160)
	h = fnv1a64(h, uint64(gHough.numEdges))
	n1 := gHough.DetectLinesPPHT(ImgW, ImgH, 16, 18, 4)
	h = fnv1a64(h, uint64(n1))
	for i := 0; i < n1; i++ {
		s := gHough.segments[i]
		h = fnv1a64(h, uint64(s.x1))
		h = fnv1a64(h, uint64(s.y1))
		h = fnv1a64(h, uint64(s.x2))
		h = fnv1a64(h, uint64(s.y2))
		h = fnv1a64(h, uint64(s.votes))
		h = fnv1a64(h, uint64(s.thetaDeg))
	}

	// Scene 2: Architectural building facade + pitched roof + window grid
	gHough.Reset()
	renderArchitecturalScene()
	gHough.ExtractSobelEdges(gGray[:], ImgW, ImgH, 160)
	h = fnv1a64(h, uint64(gHough.numEdges))
	n2 := gHough.DetectLinesPPHT(ImgW, ImgH, 18, 16, 3)
	h = fnv1a64(h, uint64(n2))
	for i := 0; i < n2; i++ {
		s := gHough.segments[i]
		h = fnv1a64(h, uint64(s.x1))
		h = fnv1a64(h, uint64(s.y1))
		h = fnv1a64(h, uint64(s.x2))
		h = fnv1a64(h, uint64(s.y2))
		h = fnv1a64(h, uint64(s.votes))
		h = fnv1a64(h, uint64(s.thetaDeg))
	}

	return h
}
