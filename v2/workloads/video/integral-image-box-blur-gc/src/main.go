package main

var (
	gTables IntegralTables
	gSrc    [ImgPixels]uint8
	gTmp    [ImgPixels]uint8
	gDst    [ImgPixels]uint8
	gVar    [ImgPixels]uint32
)

func fnv1a64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xff
		h *= 1099511628211
	}
	return h
}

func verifyKAT() bool {
	// 1. Constant frame of value 137 -> box blur of any radius preserves 137 and variance == 0
	for i := range gSrc {
		gSrc[i] = 137
	}
	gTables.BoxBlur(gSrc[:], gDst[:], ImgW, ImgH, 9)
	for i := range gDst {
		if gDst[i] != 137 {
			return false
		}
	}
	gTables.LocalVarianceQ8(gSrc[:], gVar[:], ImgW, ImgH, 5)
	for i := range gVar {
		if gVar[i] != 0 {
			return false
		}
	}

	// 2. Single unit impulse at (64, 64) with value 255, radius = 2 (5x5 = 25 window)
	for i := range gSrc {
		gSrc[i] = 0
	}
	gSrc[64*ImgW+64] = 255
	gTables.BoxBlur(gSrc[:], gDst[:], ImgW, ImgH, 2)
	// Inside [62..66] x [62..66]: (255 + 12) / 25 = 10; outside: 0
	for y := 58; y <= 70; y++ {
		for x := 58; x <= 70; x++ {
			expected := uint8(0)
			if x >= 62 && x <= 66 && y >= 62 && y <= 66 {
				expected = 10
			}
			if gDst[y*ImgW+x] != expected {
				return false
			}
		}
	}

	return true
}

func synthesizeTestFrame(phase int) {
	for y := 0; y < ImgH; y++ {
		for x := 0; x < ImgW; x++ {
			checker := 0
			if (((x + phase) >> 4) ^ ((y + phase) >> 4))&1 != 0 {
				checker = 160
			} else {
				checker = 40
			}
			dx := x - 64
			dy := y - 64
			ring := 0
			if dx*dx+dy*dy <= 900 && dx*dx+dy*dy >= 400 {
				ring = 70
			}
			noise := ((x*13 + y*29 + phase*7) & 31) - 16
			v := checker + ring + noise
			if v < 0 {
				v = 0
			}
			if v > 255 {
				v = 255
			}
			gSrc[y*ImgW+x] = uint8(v)
		}
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	h := uint64(14695981039346656037)
	radii := [3]int{3, 7, 15}

	for pass := 0; pass < 3; pass++ {
		synthesizeTestFrame(pass * 5)

		// O(1)-radius box blurs across multiple kernel sizes
		for _, r := range radii {
			gTables.BoxBlur(gSrc[:], gDst[:], ImgW, ImgH, r)
			for i := 0; i < ImgPixels; i += 8 {
				h = fnv1a64(h, uint64(gDst[i]))
			}
		}

		// Two-pass tent blur (triangular kernel)
		gTables.TentBlur(gSrc[:], gTmp[:], gDst[:], ImgW, ImgH, 5)
		for i := 0; i < ImgPixels; i += 4 {
			h = fnv1a64(h, uint64(gDst[i]))
		}

		// O(1) local variance map via 32-bit + 64-bit summed-area tables
		gTables.LocalVarianceQ8(gSrc[:], gVar[:], ImgW, ImgH, 4)
		for i := 0; i < ImgPixels; i += 8 {
			h = fnv1a64(h, uint64(gVar[i]))
		}
	}

	return h
}
