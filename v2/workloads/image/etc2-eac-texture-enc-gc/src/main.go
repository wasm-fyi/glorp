package main

import (
	"encoding/binary"
	"math"
	"sort"
)

const (
	ImgW      = 32
	ImgH      = 32
	BlocksX   = ImgW / 4
	BlocksY   = ImgH / 4
	NumBlocks = BlocksX * BlocksY // 64 blocks
)

type BlockStat struct {
	BlockIdx uint16
	Mode     uint8
	Err      uint32
}

var (
	gSrcRGBA   [ImgW * ImgH * 4]uint8
	gDecRGBA   [ImgW * ImgH * 4]uint8
	gEncoded   [NumBlocks * 16]byte
	gStats     [NumBlocks]BlockStat
	gModeCount [5]uint32
)

func fnv1a64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

func synthesizeTestTexture(pass int) {
	for y := 0; y < ImgH; y++ {
		for x := 0; x < ImgW; x++ {
			off := (y*ImgW + x) * 4
			var r, g, b, a float64
			if x < 16 && y < 16 {
				// Smooth planar gradient quadrant
				r = 25.0 + float64(x)*13.5 + float64(pass*11)
				g = 40.0 + float64(y)*12.0
				b = 200.0 - float64(x+y)*5.5
				a = 60.0 + float64(x+y)*6.0
			} else if x >= 16 && y < 16 {
				// High-contrast two-tone stripes (favors T/H modes)
				if ((x ^ y) & 2) != 0 {
					r, g, b, a = 240, 220, 60, 250
				} else {
					r, g, b, a = 32, 48, 175, 45
				}
			} else if x < 16 && y >= 16 {
				// Subtle sinusoidal ripples (favors Differential mode)
				s := math.Sin(float64(x)*0.45+float64(pass)) * math.Cos(float64(y)*0.45)
				r = 128.0 + 48.0*s
				g = 140.0 + 36.0*s
				b = 110.0 - 42.0*s
				a = 128.0 + 95.0*s
			} else {
				// Sharp split subblocks (favors Individual mode)
				if (x & 3) < 2 {
					r, g, b, a = 210, 45, 70, 220
				} else {
					r, g, b, a = 40, 195, 180, 110
				}
			}
			gSrcRGBA[off+0] = clampU8(int32(math.Round(r)))
			gSrcRGBA[off+1] = clampU8(int32(math.Round(g)))
			gSrcRGBA[off+2] = clampU8(int32(math.Round(b)))
			gSrcRGBA[off+3] = clampU8(int32(math.Round(a)))
		}
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	var h uint64 = 14695981039346656037
	var blkRGB [16][3]uint8
	var blkA [16]uint8
	var decRGB [16][3]uint8
	var decA [16]uint8

	for pass := 0; pass < 2; pass++ {
		synthesizeTestTexture(pass)
		for i := range gModeCount {
			gModeCount[i] = 0
		}

		var totalSqErr uint64
		for by := 0; by < BlocksY; by++ {
			for bx := 0; bx < BlocksX; bx++ {
				for py := 0; py < 4; py++ {
					for px := 0; px < 4; px++ {
						off := ((by*4+py)*ImgW + bx*4 + px) * 4
						p := py*4 + px
						blkRGB[p][0] = gSrcRGBA[off+0]
						blkRGB[p][1] = gSrcRGBA[off+1]
						blkRGB[p][2] = gSrcRGBA[off+2]
						blkA[p] = gSrcRGBA[off+3]
					}
				}

				eacBlk, eacErr := EncodeEACBlock(&blkA)
				etcBlk, mode, rgbErr := EncodeETC2Block(&blkRGB)
				gModeCount[mode]++

				bIdx := by*BlocksX + bx
				copy(gEncoded[bIdx*16:bIdx*16+8], eacBlk[:])
				copy(gEncoded[bIdx*16+8:bIdx*16+16], etcBlk[:])
				gStats[bIdx] = BlockStat{
					BlockIdx: uint16(bIdx),
					Mode:     mode,
					Err:      rgbErr + eacErr,
				}

				DecodeEACBlock(eacBlk, &decA)
				DecodeETC2ByMode(etcBlk, mode, &decRGB)

				for py := 0; py < 4; py++ {
					for px := 0; px < 4; px++ {
						off := ((by*4+py)*ImgW + bx*4 + px) * 4
						p := py*4 + px
						gDecRGBA[off+0] = decRGB[p][0]
						gDecRGBA[off+1] = decRGB[p][1]
						gDecRGBA[off+2] = decRGB[p][2]
						gDecRGBA[off+3] = decA[p]
						for c := 0; c < 4; c++ {
							d := int32(gSrcRGBA[off+c]) - int32(gDecRGBA[off+c])
							totalSqErr += uint64(d * d)
						}
					}
				}
			}
		}

		// Verify reasonable encoding fidelity
		if totalSqErr > 12_000_000 {
			return 0xDEAD0001 | uint64(pass)
		}

		// Sort block stats by error using Go stdlib sort.Slice (zero-alloc swap on fixed array slice)
		statsSlice := gStats[:]
		sort.Slice(statsSlice, func(i, j int) bool {
			if statsSlice[i].Err != statsSlice[j].Err {
				return statsSlice[i].Err < statsSlice[j].Err
			}
			return statsSlice[i].BlockIdx < statsSlice[j].BlockIdx
		})

		for m := 0; m < 5; m++ {
			h = fnv1a64(h, uint64(gModeCount[m]))
		}
		for i := 0; i < len(gEncoded); i += 8 {
			h = fnv1a64(h, binary.LittleEndian.Uint64(gEncoded[i:i+8]))
		}
		for i := 0; i < len(gDecRGBA); i += 4 {
			h = fnv1a64(h, uint64(binary.LittleEndian.Uint32(gDecRGBA[i:i+4])))
		}
		h = fnv1a64(h, uint64(statsSlice[NumBlocks-1].Err))
		h = fnv1a64(h, totalSqErr)
	}

	return h
}

func main() {}
