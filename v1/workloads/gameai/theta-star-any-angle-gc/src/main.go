package main

func fnv64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xff
		h *= 1099511628211
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	type Query struct {
		kind   MapKind
		seed   uint64
		sx, sy int
		gx, gy int
	}

	queries := [8]Query{
		{MapOpenPillars, 0x1111222233334444, 8, 8, 119, 119},
		{MapOpenPillars, 0x5555666677778888, 8, 119, 119, 8},
		{MapChamberRooms, 0x2222333344445555, 8, 8, 119, 119},
		{MapChamberRooms, 0x6666777788889999, 119, 8, 8, 119},
		{MapSpiralCanyon, 0x3333444455556666, 8, 8, 119, 119},
		{MapSpiralCanyon, 0x777788889999aaaa, 8, 119, 119, 8},
		{MapCityBlocks, 0x4444555566667777, 8, 8, 119, 119},
		{MapCityBlocks, 0x88889999aaaabbbb, 119, 8, 8, 119},
	}

	h := uint64(14695981039346656037)

	for i := 0; i < len(queries); i++ {
		q := queries[i]
		BuildMap(&gTS.Map, q.kind, q.seed)
		startIdx := q.sy*GridW + q.sx
		goalIdx := q.gy*GridW + q.gx

		// Baseline grid A*
		astar := runSearch(startIdx, goalIdx, false)
		if !astar.Found {
			return 0xDEAD1000 | uint64(i)
		}

		// Any-angle Theta*
		theta := runSearch(startIdx, goalIdx, true)
		if !theta.Found || !theta.LosVerified {
			return 0xDEAD2000 | uint64(i)
		}
		if theta.PathLen > astar.PathLen+1e-6 {
			return 0xDEAD3000 | uint64(i)
		}

		h = fnv64(h, uint64(theta.Waypoints))
		h = fnv64(h, uint64(astar.Waypoints))
		h = fnv64(h, uint64(theta.Expanded))
		h = fnv64(h, uint64(theta.LosChecks))
		h = fnv64(h, uint64(theta.Shortcuts))
		h = fnv64(h, uint64(theta.PathLen*1024.0+0.5))

		for k := 0; k < theta.Waypoints; k++ {
			h = fnv64(h, uint64(gTS.PathBuf[k]))
		}
	}

	return h
}

func main() {}
