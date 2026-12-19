package main

import (
	"encoding/binary"
	"hash/crc32"
)

var gPPU Mode7PPU

func runKats(p *Mode7PPU) uint64 {
	// KAT 1: Color math clamp add & subtract
	if blendColorMath(0x7FFF, 0x7FFF, 0x00) != 0x7FFF {
		return 0xDEAD0001
	}
	if blendColorMath(0x0000, 0x7FFF, 0x80) != 0x0000 {
		return 0xDEAD0002
	}
	// Half-add (20, 10, 30) + (10, 20, 2) >> 1 = (15, 15, 16)
	c1 := uint16(20 | (10 << 5) | (30 << 10))
	c2 := uint16(10 | (20 << 5) | (2 << 10))
	expected := uint16(15 | (15 << 5) | (16 << 10))
	if blendColorMath(c1, c2, 0x40) != expected {
		return 0xDEAD0003
	}

	// KAT 2: Identity Mode-7 transform maps pixel (x, y) -> (x, y)
	p.Reset()
	p.CGRAM[42] = 0x1234
	// Set tilemap (0,0) = tile 1, tile 1 pixel (3,2) = color 42
	p.VRAM[0] = 1
	p.VRAM[((1*64+2*8+3)<<1)+1] = 42
	p.RenderScanline(2)
	if p.Frame[2*ScreenW+3] != 0x1234 {
		return 0xDEAD0004
	}

	return 0
}

//export benchmark
func benchmark() uint64 {
	if err := runKats(&gPPU); err != 0 {
		return err
	}

	gPPU.Reset()
	loadMode7Scene(&gPPU)

	var frameBytes [ScreenW * 2]byte
	var hash uint64 = 0xcbf29ce484222325

	// Render 4 perspective Mode-7 frames across rotation angles and effect modes
	angles := [4]int{4, 15, 29, 47}
	for f := 0; f < 4; f++ {
		renderHDMAFrame(&gPPU, angles[f], (f&1) == 1)

		for y := 0; y < ScreenH; y++ {
			row := y * ScreenW
			for x := 0; x < ScreenW; x++ {
				binary.LittleEndian.PutUint16(frameBytes[x*2:x*2+2], gPPU.Frame[row+x])
			}
			crc := crc32.ChecksumIEEE(frameBytes[:])
			hash ^= uint64(crc)
			hash *= 0x100000001b3
		}
	}

	hash ^= uint64(gPPU.PixelsDrawn)
	hash *= 0x100000001b3
	hash ^= uint64(gPPU.ClippedPix)
	hash *= 0x100000001b3
	return hash
}

func main() {}
