package main

const (
	MaxOrder  = 64
	GridDim   = 2 * MaxOrder // 128
	GridCells = GridDim * GridDim

	CellEmpty uint8 = 0
	DirNorth  uint8 = 1 // horizontal domino sliding up (y - 1)
	DirSouth  uint8 = 2 // horizontal domino sliding down (y + 1)
	DirWest   uint8 = 3 // vertical domino sliding left (x - 1)
	DirEast   uint8 = 4 // vertical domino sliding right (x + 1)
)

type AztecStats struct {
	NorthCount     uint32
	SouthCount     uint32
	WestCount      uint32
	EastCount      uint32
	DestroyedPairs uint32
	CreatedBlocks  uint32
	TemperateCells uint32
	HeightVariance uint64
}

var (
	gGrid [GridCells]uint8
	gNext [GridCells]uint8
)

func absInt(x int) int {
	if x < 0 {
		return -x
	}
	return x
}

func inDiamond(x, y, order int) bool {
	du := absInt(2*(x-MaxOrder) + 1)
	dv := absInt(2*(y-MaxOrder) + 1)
	return du+dv <= 2*order
}

func cellIdx(x, y int) int {
	return y*GridDim + x
}

func nextRandBit(rng *uint64) uint64 {
	*rng += 0x9E3779B97F4A7C15
	z := *rng
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB
	z ^= z >> 31
	return (z >> 63) & 1
}

// shuffleAztecDiamond executes Elkies-Kuperberg-Propp domino shuffling from order 1 to targetOrder.
func shuffleAztecDiamond(targetOrder int, seed uint64) (AztecStats, bool) {
	var stats AztecStats
	rng := seed

	for i := 0; i < GridCells; i++ {
		gGrid[i] = CellEmpty
		gNext[i] = CellEmpty
	}

	for k := 0; k < targetOrder; k++ {
		nextOrder := k + 1
		lo := MaxOrder - nextOrder
		hi := MaxOrder + nextOrder

		// Clear gNext for the new order bounding box.
		for y := lo; y < hi; y++ {
			rowOff := y * GridDim
			for x := lo; x < hi; x++ {
				gNext[rowOff+x] = CellEmpty
			}
		}

		if k > 0 {
			oldLo := MaxOrder - k
			oldHi := MaxOrder + k

			// Phase 1: Destruction — remove opposing colliding domino pairs.
			for y := oldLo; y < oldHi; y++ {
				for x := oldLo; x < oldHi; x++ {
					if !inDiamond(x, y, k) {
						continue
					}
					cur := gGrid[cellIdx(x, y)]
					if cur == DirSouth && y+1 < oldHi && inDiamond(x, y+1, k) {
						if gGrid[cellIdx(x, y+1)] == DirNorth && x+1 < oldHi && gGrid[cellIdx(x+1, y)] == DirSouth && gGrid[cellIdx(x+1, y+1)] == DirNorth {
							gGrid[cellIdx(x, y)] = CellEmpty
							gGrid[cellIdx(x+1, y)] = CellEmpty
							gGrid[cellIdx(x, y+1)] = CellEmpty
							gGrid[cellIdx(x+1, y+1)] = CellEmpty
							stats.DestroyedPairs++
						}
					} else if cur == DirEast && x+1 < oldHi && inDiamond(x+1, y, k) {
						if gGrid[cellIdx(x+1, y)] == DirWest && y+1 < oldHi && gGrid[cellIdx(x, y+1)] == DirEast && gGrid[cellIdx(x+1, y+1)] == DirWest {
							gGrid[cellIdx(x, y)] = CellEmpty
							gGrid[cellIdx(x+1, y)] = CellEmpty
							gGrid[cellIdx(x, y+1)] = CellEmpty
							gGrid[cellIdx(x+1, y+1)] = CellEmpty
							stats.DestroyedPairs++
						}
					}
				}
			}

			// Phase 2: Sliding — move every surviving domino 1 unit in its arrow direction.
			for y := oldLo; y < oldHi; y++ {
				for x := oldLo; x < oldHi; x++ {
					d := gGrid[cellIdx(x, y)]
					switch d {
					case DirNorth:
						gNext[cellIdx(x, y-1)] = DirNorth
					case DirSouth:
						gNext[cellIdx(x, y+1)] = DirSouth
					case DirWest:
						gNext[cellIdx(x-1, y)] = DirWest
					case DirEast:
						gNext[cellIdx(x+1, y)] = DirEast
					}
				}
			}
		}

		// Phase 3: Creation — tile every remaining empty 2x2 block in AD_{k+1}.
		for y := lo; y < hi; y++ {
			for x := lo; x < hi; x++ {
				if !inDiamond(x, y, nextOrder) || gNext[cellIdx(x, y)] != CellEmpty {
					continue
				}
				if x+1 >= hi || y+1 >= hi ||
					!inDiamond(x+1, y, nextOrder) ||
					!inDiamond(x, y+1, nextOrder) ||
					!inDiamond(x+1, y+1, nextOrder) ||
					gNext[cellIdx(x+1, y)] != CellEmpty ||
					gNext[cellIdx(x, y+1)] != CellEmpty ||
					gNext[cellIdx(x+1, y+1)] != CellEmpty {
					return stats, false
				}

				parity := (x + y + nextOrder) & 1
				if nextRandBit(&rng) == 0 {
					// Horizontal domino pair
					if parity == 1 {
						gNext[cellIdx(x, y)] = DirNorth
						gNext[cellIdx(x+1, y)] = DirNorth
						gNext[cellIdx(x, y+1)] = DirSouth
						gNext[cellIdx(x+1, y+1)] = DirSouth
					} else {
						gNext[cellIdx(x, y)] = DirSouth
						gNext[cellIdx(x+1, y)] = DirSouth
						gNext[cellIdx(x, y+1)] = DirNorth
						gNext[cellIdx(x+1, y+1)] = DirNorth
					}
				} else {
					// Vertical domino pair
					if parity == 1 {
						gNext[cellIdx(x, y)] = DirWest
						gNext[cellIdx(x, y+1)] = DirWest
						gNext[cellIdx(x+1, y)] = DirEast
						gNext[cellIdx(x+1, y+1)] = DirEast
					} else {
						gNext[cellIdx(x, y)] = DirEast
						gNext[cellIdx(x, y+1)] = DirEast
						gNext[cellIdx(x+1, y)] = DirWest
						gNext[cellIdx(x+1, y+1)] = DirWest
					}
				}
				stats.CreatedBlocks++
			}
		}

		// Bulk copy gNext bounding box to gGrid.
		for y := lo; y < hi; y++ {
			off := y*GridDim + lo
			copy(gGrid[off:off+(2*nextOrder)], gNext[off:off+(2*nextOrder)])
		}
	}

	// Verify final tiling completeness and measure Arctic Circle / temperate zone stats.
	lo := MaxOrder - targetOrder
	hi := MaxOrder + targetOrder
	radius2 := targetOrder * targetOrder
	for y := lo; y < hi; y++ {
		for x := lo; x < hi; x++ {
			if !inDiamond(x, y, targetOrder) {
				continue
			}
			d := gGrid[cellIdx(x, y)]
			switch d {
			case DirNorth:
				stats.NorthCount++
			case DirSouth:
				stats.SouthCount++
			case DirWest:
				stats.WestCount++
			case DirEast:
				stats.EastCount++
			default:
				return stats, false
			}

			// Measure local orientation disorder inside vs outside the inscribed Arctic Circle (r = N/sqrt(2)).
			dx := 2*(x-MaxOrder) + 1
			dy := 2*(y-MaxOrder) + 1
			if dx*dx+dy*dy <= 2*radius2 {
				if x+1 < hi && inDiamond(x+1, y, targetOrder) && gGrid[cellIdx(x+1, y)] != d {
					stats.TemperateCells++
				}
			}
			// Dual height-function proxy accumulation.
			var hDelta int64
			if d == DirNorth {
				hDelta = 3
			} else if d == DirSouth {
				hDelta = -3
			} else if d == DirEast {
				hDelta = 1
			} else {
				hDelta = -1
			}
			stats.HeightVariance += uint64((int64(x-MaxOrder)*hDelta)*(int64(y-MaxOrder)*hDelta))
		}
	}

	expectedCells := uint32(2 * targetOrder * (targetOrder + 1))
	total := stats.NorthCount + stats.SouthCount + stats.WestCount + stats.EastCount
	if total != expectedCells {
		return stats, false
	}
	return stats, true
}
