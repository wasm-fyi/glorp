package main

var (
	gPointBIT Fenwick2D
	gRangeBIT RangeFenwick2D
	gGrid     [GridH][GridW]int64
	gImosDiff [GridH + 1][GridW + 1]int64
)

func xorshift32(s *uint32) uint32 {
	x := *s
	x ^= x << 13
	x ^= x >> 17
	x ^= x << 5
	*s = x
	return x
}

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

func orderPair(a, b int) (int, int) {
	if a > b {
		return b, a
	}
	return a, b
}

//go:wasmexport benchmark
func benchmark() uint64 {
	rng := uint32(0x2D5E_F107)

	// 1. Initialize base grid and verify O(W*H) Fenwick2D construction
	for y := 0; y < GridH; y++ {
		for x := 0; x < GridW; x++ {
			gGrid[y][x] = int64((xorshift32(&rng) & 511)) - 128
		}
	}
	gPointBIT.BuildFromGrid(&gGrid)
	gRangeBIT.Reset()
	for y := 0; y <= GridH; y++ {
		for x := 0; x <= GridW; x++ {
			gImosDiff[y][x] = 0
		}
	}

	h := uint64(14695981039346656037)

	// 2. Interleaved point updates and sub-rectangle sum queries on Fenwick2D
	for step := 0; step < 1200; step++ {
		x := int(xorshift32(&rng) & (GridW - 1))
		y := int(xorshift32(&rng) & (GridH - 1))
		delta := int64(int32(xorshift32(&rng)&1023) - 512)
		gPointBIT.PointAdd(x, y, delta)
		gGrid[y][x] += delta

		ax, bx := orderPair(int(xorshift32(&rng)&(GridW-1)), int(xorshift32(&rng)&(GridW-1)))
		ay, by := orderPair(int(xorshift32(&rng)&(GridH-1)), int(xorshift32(&rng)&(GridH-1)))
		s := gPointBIT.RectSum(ax, ay, bx, by)
		h = fnv64(h, uint64(s))

		// Periodically cross-check against naive sub-rectangle sum
		if (step & 63) == 0 {
			var ref int64
			for yy := ay; yy <= by; yy++ {
				for xx := ax; xx <= bx; xx++ {
					ref += gGrid[yy][xx]
				}
			}
			if ref != s {
				return 0xDEAD0001 ^ uint64(step)
			}
		}
	}

	// 3. 2D Imos rectangle range-add + range-sum queries on RangeFenwick2D
	for step := 0; step < 600; step++ {
		x1, x2 := orderPair(int(xorshift32(&rng)&(GridW-1)), int(xorshift32(&rng)&(GridW-1)))
		y1, y2 := orderPair(int(xorshift32(&rng)&(GridH-1)), int(xorshift32(&rng)&(GridH-1)))
		delta := int64(int32(xorshift32(&rng)&255) - 100)

		gRangeBIT.RangeAdd(x1, y1, x2, y2, delta)
		gImosDiff[y1][x1] += delta
		gImosDiff[y1][x2+1] -= delta
		gImosDiff[y2+1][x1] -= delta
		gImosDiff[y2+1][x2+1] += delta

		qx1, qx2 := orderPair(int(xorshift32(&rng)&(GridW-1)), int(xorshift32(&rng)&(GridW-1)))
		qy1, qy2 := orderPair(int(xorshift32(&rng)&(GridH-1)), int(xorshift32(&rng)&(GridH-1)))
		rs := gRangeBIT.RectSum(qx1, qy1, qx2, qy2)
		h = fnv64(h, uint64(rs))
	}

	// Reconstruct 2D Imos prefix array and cross-check full grid + sub-rectangles
	for y := 0; y < GridH; y++ {
		for x := 0; x < GridW; x++ {
			v := gImosDiff[y][x]
			if x > 0 {
				v += gImosDiff[y][x-1]
			}
			if y > 0 {
				v += gImosDiff[y-1][x]
			}
			if x > 0 && y > 0 {
				v -= gImosDiff[y-1][x-1]
			}
			gImosDiff[y][x] = v
		}
	}

	for q := 0; q < 24; q++ {
		qx1, qx2 := orderPair(int(xorshift32(&rng)&(GridW-1)), int(xorshift32(&rng)&(GridW-1)))
		qy1, qy2 := orderPair(int(xorshift32(&rng)&(GridH-1)), int(xorshift32(&rng)&(GridH-1)))
		rs := gRangeBIT.RectSum(qx1, qy1, qx2, qy2)
		var ref int64
		for yy := qy1; yy <= qy2; yy++ {
			for xx := qx1; xx <= qx2; xx++ {
				ref += gImosDiff[yy][xx]
			}
		}
		if ref != rs {
			return 0xDEAD0002 ^ uint64(q)
		}
		h = fnv64(h, uint64(rs))
	}

	return h
}

func main() {}
