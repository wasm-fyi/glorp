package main

import "hash/crc32"

var gWs CannyWorkspace

func main() {}

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

func synthTestImage(ws *CannyWorkspace) {
	rng := uint32(0x13579BDF)
	for y := 0; y < ImgH; y++ {
		for x := 0; x < ImgW; x++ {
			rng = rng*1664525 + 1013904223
			noise := int32((rng >> 24) & 7) - 3

			val := int32(36 + (x+y)/2)
			dx := x - 64
			dy := y - 64
			r2 := dx*dx + dy*dy
			if r2 <= 38*38 && r2 >= 18*18 {
				val = 215
			} else if r2 < 18*18 {
				val = 75
			}

			// Rotated diamond & checkerboard region
			if (x-26)+(y-26) >= -14 && (x-26)+(y-26) <= 14 && (x-y) >= -12 && (x-y) <= 12 {
				val = 235
			}
			if x >= 82 && x < 118 && y >= 82 && y < 118 {
				if (((x - 82) / 9) ^ ((y - 82) / 9))&1 != 0 {
					val = 210
				} else {
					val = 30
				}
			}

			val += noise
			if val < 0 {
				val = 0
			} else if val > 255 {
				val = 255
			}
			ws.src[y*ImgW+x] = uint8(val)
		}
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	synthTestImage(&gWs)

	c1 := gWs.Run(28, 84)
	crc1 := crc32.ChecksumIEEE(gWs.edges[:])

	c2 := gWs.Run(48, 128)
	crc2 := crc32.ChecksumIEEE(gWs.edges[:])

	h := uint64(14695981039346656037)
	h = fnv64(h, uint64(c1)|(uint64(crc1)<<32))
	h = fnv64(h, uint64(c2)|(uint64(crc2)<<32))
	return h
}
