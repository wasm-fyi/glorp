package main

import (
	"encoding/binary"
	"hash/crc32"
)

var (
	gChipRAM [ChipRAMSize]byte
	gBlitter Blitter
	gPaula   Paula
	gAudioL  [1024]int16
	gAudioR  [1024]int16
)

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func resetHardware() {
	for i := range gChipRAM {
		gChipRAM[i] = 0
	}
	gBlitter = Blitter{}
	gBlitter.InitLUT()
	gPaula.Reset()
}

func seedChipRAM() {
	// Populate background tilemap (0x04000..0x0C000) & sprite bobs + masks (0x10000..0x18000)
	for i := 0; i < 4096; i++ {
		w := uint16(0x55AA ^ (i * 37) ^ ((i >> 3) * 0x1357))
		writeChip16(&gChipRAM, uint32(0x04000+i*2), w)
	}
	for i := 0; i < 2048; i++ {
		bob := uint16(((i * 0x9E37) >> 4) | 0x0FF0)
		mask := uint16(0x7FFE)
		if (i & 7) == 0 || (i & 7) == 7 {
			mask = 0x0FF0
		}
		writeChip16(&gChipRAM, uint32(0x10000+i*2), bob)
		writeChip16(&gChipRAM, uint32(0x14000+i*2), mask)
	}

	// Populate 4 distinct PCM sample buffers in Chip RAM for Paula channels
	// Ch0: 128-byte sawtooth @ 0x20000
	for i := 0; i < 128; i++ {
		gChipRAM[0x20000+i] = byte(int8((i*2 - 128) & 0xFF))
	}
	// Ch1: 256-byte triangle wave @ 0x20200
	for i := 0; i < 256; i++ {
		v := i
		if i >= 128 {
			v = 255 - i
		}
		gChipRAM[0x20200+i] = byte(int8(v*2 - 128))
	}
	// Ch2: 128-byte pulse/square @ 0x20400
	for i := 0; i < 128; i++ {
		if i < 48 {
			gChipRAM[0x20400+i] = byte(0x68)
		} else {
			gChipRAM[0x20400+i] = byte(0x98) // -104 as int8
		}
	}
	// Ch3: 512-byte FM-like harmonic table @ 0x20600
	for i := 0; i < 512; i++ {
		s := int8(((i * 19) ^ (i >> 2)) - 128)
		gChipRAM[0x20600+i] = byte(s)
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	resetHardware()
	seedChipRAM()

	var h uint64 = 14695981039346656037

	// 1. Run 16 Cookie-Cut Bob Blits (D = (A & B) | (~A & C), LF=0xCA) across 40-byte-wide playfield
	const playfieldBase = uint32(0x30000)
	const pfStride = int16(40) // 20 words = 320px wide
	for b := 0; b < 16; b++ {
		ash := uint16((b * 3) & 15)
		bsh := uint16((b * 5) & 15)
		dstOff := playfieldBase + uint32((b%4)*16*40+(b/4)*4)

		gBlitter.BLTCON0 = (ash << 12) | 0x0F00 | 0xCA // USEA|B|C|D + LF=0xCA cookie-cut
		gBlitter.BLTCON1 = (bsh << 12)
		gBlitter.BLTAFWM = 0xFFFF
		gBlitter.BLTALWM = 0xFFE0
		gBlitter.BLTAPT = 0x14000 + uint32(b*64)
		gBlitter.BLTBPT = 0x10000 + uint32(b*64)
		gBlitter.BLTCPT = dstOff
		gBlitter.BLTDPT = dstOff
		gBlitter.BLTAMOD = 0
		gBlitter.BLTBMOD = 0
		gBlitter.BLTCMOD = pfStride - 8 // 4 words = 8 bytes
		gBlitter.BLTDMOD = pfStride - 8
		gBlitter.Execute(&gChipRAM, 4, 16)
		if gBlitter.ZeroFlag {
			h ^= 1
		}
	}

	// 2. Descending overlapping blit (scroll region)
	gBlitter.BLTCON0 = (4 << 12) | 0x0900 | 0xF0 // USEA|D, D=A
	gBlitter.BLTCON1 = 0x0002                    // DESC
	gBlitter.BLTAFWM = 0xFFFF
	gBlitter.BLTALWM = 0xFFFF
	gBlitter.BLTAPT = playfieldBase + 40*60 + 20
	gBlitter.BLTDPT = playfieldBase + 40*62 + 22
	gBlitter.BLTAMOD = 24
	gBlitter.BLTDMOD = 24
	gBlitter.Execute(&gChipRAM, 8, 24)

	// 3. Bresenham Blitter Line Draws across all 8 octants + SING outline mode
	const polyBase = uint32(0x40000)
	var octants = [8]struct {
		x0, y0, x1, y1 int
	}{
		{10, 10, 90, 35},
		{10, 10, 35, 90},
		{90, 10, 65, 90},
		{90, 10, 10, 35},
		{90, 90, 10, 65},
		{90, 90, 65, 10},
		{10, 90, 35, 10},
		{10, 90, 90, 65},
	}
	for _, ln := range octants {
		dx := ln.x1 - ln.x0
		dy := ln.y1 - ln.y0
		var octBits uint16
		if dx < 0 {
			dx = -dx
		}
		if dy < 0 {
			dy = -dy
		}
		dmax, dmin := dx, dy
		if dy > dx {
			dmax, dmin = dy, dx
			octBits |= 0x0010 // SUD
			if ln.x1 < ln.x0 {
				octBits |= 0x0008 // SUL
			}
			if ln.y1 < ln.y0 {
				octBits |= 0x0004 // AUL
			}
		} else {
			if ln.y1 < ln.y0 {
				octBits |= 0x0008 // SUL
			}
			if ln.x1 < ln.x0 {
				octBits |= 0x0004 // AUL
			}
		}
		errTerm := 4*dmin - 2*dmax
		if errTerm < 0 {
			octBits |= 0x0040 // SIGN
		}
		gBlitter.BLTCON0 = (uint16(ln.x0&15) << 12) | 0x0B00 | 0x4A // XOR outline mode (A ^ C)
		gBlitter.BLTCON1 = octBits | 0x0003                          // LINE | SING
		gBlitter.BLTAFWM = 0xFFFF
		gBlitter.BLTADAT = 0x8000
		gBlitter.BLTBDAT = 0xFFCF // Textured line pattern
		gBlitter.BLTAPT = uint32(uint16(int16(errTerm)))
		gBlitter.BLTCPT = polyBase + uint32(ln.y0*40+(ln.x0>>4)*2)
		gBlitter.BLTDPT = gBlitter.BLTCPT
		gBlitter.BLTAMOD = int16(4 * (dmin - dmax))
		gBlitter.BLTBMOD = int16(4 * dmin)
		gBlitter.BLTCMOD = 40
		gBlitter.BLTDMOD = 40
		gBlitter.Execute(&gChipRAM, 2, uint16(dmax+1))
	}

	// 4. Hardware Exclusive Area Fill on the drawn polygon bitplane (DESC + EFE)
	gBlitter.BLTCON0 = 0x0900 | 0xF0 // USEA|D, D=A
	gBlitter.BLTCON1 = 0x0012        // EFE | DESC
	gBlitter.BLTAFWM = 0xFFFF
	gBlitter.BLTALWM = 0xFFFF
	gBlitter.BLTAPT = polyBase + 40*95 + 14
	gBlitter.BLTDPT = polyBase + 40*95 + 14
	gBlitter.BLTAMOD = 24
	gBlitter.BLTDMOD = 24
	gBlitter.Execute(&gChipRAM, 8, 96)

	// 5. Paula 4-channel DMA PCM synthesis with AM (Ch0->Ch1) and FM (Ch2->Ch3)
	gPaula.Ch[0] = PaulaChannel{LC: 0x20000, LEN: 64, PER: 180, VOL: 56}
	gPaula.Ch[1] = PaulaChannel{LC: 0x20200, LEN: 128, PER: 240, VOL: 60}
	gPaula.Ch[2] = PaulaChannel{LC: 0x20400, LEN: 64, PER: 160, VOL: 48}
	gPaula.Ch[3] = PaulaChannel{LC: 0x20600, LEN: 256, PER: 220, VOL: 64}
	gPaula.ADKCON = (1 << 0) | (1 << 6) // Ch0 AM-modulates Ch1; Ch2 FM-modulates Ch3
	for c := 0; c < 4; c++ {
		gPaula.TriggerDMA(&gChipRAM, c)
	}

	for s := 0; s < 1024; s++ {
		l, r := gPaula.Step(&gChipRAM, 160)
		gAudioL[s] = int16(l)
		gAudioR[s] = int16(r)
	}

	// Checksum playfield, filled polygon, and Paula stereo PCM using Go stdlib crc32 + FNV-1a
	pfCRC := crc32.ChecksumIEEE(gChipRAM[playfieldBase : playfieldBase+4096])
	polyCRC := crc32.ChecksumIEEE(gChipRAM[polyBase : polyBase+4096])
	h = fnv1a64(h, uint64(pfCRC))
	h = fnv1a64(h, uint64(polyCRC))

	var pcmBuf [4]byte
	for s := 0; s < 1024; s++ {
		binary.LittleEndian.PutUint16(pcmBuf[0:2], uint16(gAudioL[s]))
		binary.LittleEndian.PutUint16(pcmBuf[2:4], uint16(gAudioR[s]))
		h = fnv1a64(h, uint64(binary.LittleEndian.Uint32(pcmBuf[:])))
	}
	return h
}

func main() {}
