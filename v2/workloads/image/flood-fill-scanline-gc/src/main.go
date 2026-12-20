package main

var gCanvas FloodCanvas

func fnv1a64U64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func fnv1a64Bytes(h uint64, b []byte) uint64 {
	for _, v := range b {
		h ^= uint64(v)
		h *= 1099511628211
	}
	return h
}

func popcountByte(b uint8) int {
	n := 0
	for b != 0 {
		b &= b - 1
		n++
	}
	return n
}

func verifyKAT() bool {
	// 32x32 scene with a spiral corridor and an isolated center island
	gCanvas.Init(32, 32)
	for y := 0; y < 32; y++ {
		for x := 0; x < 32; x++ {
			gCanvas.SetPixel(x, y, 220, 220, 220, 255)
		}
	}
	// Draw outer square wall at margin 2..29, leaving an inner region 3..28
	for i := 2; i <= 29; i++ {
		gCanvas.SetPixel(i, 2, 10, 10, 10, 255)
		gCanvas.SetPixel(i, 29, 10, 10, 10, 255)
		gCanvas.SetPixel(2, i, 10, 10, 10, 255)
		gCanvas.SetPixel(29, i, 10, 10, 10, 255)
	}
	// Draw internal maze comb walls (alternating gaps) and a sealed island [13..18]x[13..18]
	for y := 6; y <= 25; y += 4 {
		startX := 3
		endX := 27
		if (y/4)%2 == 1 {
			startX = 4
			endX = 28
		}
		for x := startX; x <= endX; x++ {
			gCanvas.SetPixel(x, y, 10, 10, 10, 255)
		}
	}
	for i := 13; i <= 18; i++ {
		gCanvas.SetPixel(i, 13, 20, 20, 20, 255)
		gCanvas.SetPixel(i, 18, 20, 20, 20, 255)
		gCanvas.SetPixel(13, i, 20, 20, 20, 255)
		gCanvas.SetPixel(18, i, 20, 20, 20, 255)
	}

	filled := gCanvas.FloodFill(3, 3, 40, 180, 255, 255, 0, MetricManhattan)
	if filled == 0 {
		return false
	}

	// Verify BitMask popcount matches filled pixel count exactly
	maskCount := 0
	for i := 0; i < (32*32)/8; i++ {
		maskCount += popcountByte(gCanvas.BitMask[i])
	}
	if maskCount != filled {
		return false
	}

	// Verify sealed interior island pixel (15,15) was untouched
	off := (15*32 + 15) * 4
	if gCanvas.Pixels[off] != 220 || gCanvas.AlphaMask[15*32+15] != 0 {
		return false
	}
	// Verify exterior pixel (0,0) was untouched
	if gCanvas.Pixels[0] != 220 {
		return false
	}
	return true
}

func synthesizeScene(round int) {
	w, h := 128, 128
	gCanvas.Init(w, h)
	seed := uint64(0x517CC1B727220A95) ^ (uint64(round) * 0x9E3779B97F4A7C15)

	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			seed ^= seed << 13
			seed ^= seed >> 7
			seed ^= seed << 17
			noise := int32(seed & 15)

			dx := x - 64
			dy := y - 64
			r2 := dx*dx + dy*dy

			var r, g, b int32
			if r2 < 400 {
				r, g, b = 210+noise, 80+noise, 60+noise
			} else if r2 < 1600 {
				r, g, b = 50+noise, 175+noise, 210+noise
			} else if ((x/16)+(y/16)+round)%2 == 0 {
				r, g, b = 120+noise, 130+noise, 125+noise
			} else {
				r, g, b = 24+noise, 28+noise, 32+noise
			}

			// Carve a serpentine barrier channel
			if (x == 32 && y >= 16 && y <= 112) || (x == 96 && y >= 16 && y <= 112) {
				if (y/16)%2 == 0 {
					r, g, b = 8, 8, 8
				}
			}
			gCanvas.SetPixel(x, y, uint8(r), uint8(g), uint8(b), 255)
		}
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	var hash uint64 = 14695981039346656037
	seeds := [4][2]int{{64, 64}, {48, 64}, {20, 20}, {108, 108}}
	tolerances := [4]int32{36, 48, 28, 42}

	for round := 0; round < 6; round++ {
		synthesizeScene(round)
		for s := 0; s < 4; s++ {
			metric := MetricManhattan
			if (round+s)&1 == 1 {
				metric = MetricEuclidean
			}
			filled := gCanvas.FloodFill(
				seeds[s][0], seeds[s][1],
				uint8(40+s*50), uint8(200-s*30), uint8(90+round*25), 255,
				tolerances[s], metric,
			)
			hash = fnv1a64U64(hash, uint64(filled))
			hash = fnv1a64U64(hash, uint64(gCanvas.MaxQueueDepth))
			hash = fnv1a64Bytes(hash, gCanvas.BitMask[:(128*128)/8])
			// Sample alpha mask & pixels
			for i := 0; i < 128*128; i += 13 {
				hash = fnv1a64U64(hash, uint64(gCanvas.AlphaMask[i]))
			}
		}
		hash = fnv1a64Bytes(hash, gCanvas.Pixels[:128*128*4])
	}
	return hash
}

func main() {}
