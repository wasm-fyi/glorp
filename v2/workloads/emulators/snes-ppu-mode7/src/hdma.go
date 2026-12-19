package main

// Procedurally populates SNES Mode-7 VRAM (128x128 tilemap + 256 8x8 256-color tiles)
// and CGRAM palette, and generates per-scanline HDMA perspective matrix & color-math sweeps.

var sinLUT = [64]int16{
	0, 25, 50, 74, 98, 121, 142, 162, 181, 198, 213, 226, 237, 245, 251, 255,
	256, 255, 251, 245, 237, 226, 213, 198, 181, 162, 142, 121, 98, 74, 50, 25,
	0, -25, -50, -74, -98, -121, -142, -162, -181, -198, -213, -226, -237, -245, -251, -255,
	-256, -255, -251, -245, -237, -226, -213, -198, -181, -162, -142, -121, -98, -74, -50, -25,
}

func loadMode7Scene(p *Mode7PPU) {
	// Populate CGRAM (256 BGR555 colors: track asphalt, curbs, grass, sky, boost pads)
	p.CGRAM[0] = 0x4210 // Backdrop dark slate
	for i := 1; i < 256; i++ {
		r := uint16((i * 11) & 31)
		g := uint16((i * 7 + 5) & 31)
		b := uint16((i * 5 + 13) & 31)
		p.CGRAM[i] = r | (g << 5) | (b << 10)
	}

	// Populate 128x128 Mode-7 tilemap (even bytes)
	for ty := 0; ty < 128; ty++ {
		for tx := 0; tx < 128; tx++ {
			idx := (ty*128 + tx) << 1
			// Concentric oval racetrack + checkerboard infield
			dx := tx - 64
			dy := ty - 64
			r2 := dx*dx + dy*dy
			var tile byte
			if r2 >= 900 && r2 <= 2300 {
				tile = byte(1 + ((tx + ty) & 3)) // Road surface
			} else if (r2 > 780 && r2 < 900) || (r2 > 2300 && r2 < 2450) {
				tile = byte(5 + ((tx ^ ty) & 1)) // Red/white curb
			} else {
				tile = byte(8 + (((tx >> 1) + (ty >> 1)) & 7)) // Terrain
			}
			p.VRAM[idx] = tile
		}
	}

	// Populate 256 8x8 tiles (odd bytes)
	for t := 0; t < 256; t++ {
		base := t * 64
		for py := 0; py < 8; py++ {
			for px := 0; px < 8; px++ {
				addr := ((base + py*8 + px) << 1) + 1
				if t == 0 {
					p.VRAM[addr] = 1
				} else {
					p.VRAM[addr] = byte(((t*13 + px*7 + py*11) % 255) + 1)
				}
			}
		}
	}
}

func renderHDMAFrame(p *Mode7PPU, angleIdx int, enableEffects bool) {
	sinA := int32(sinLUT[angleIdx&63])
	cosA := int32(sinLUT[(angleIdx+16)&63])

	p.M7X = 512
	p.M7Y = 512
	p.BG1HOFS = 384
	p.BG1VOFS = 384

	if enableEffects {
		p.M7SEL = 0x80 // Screen-over: transparent outside 1024x1024
		p.MosaicBG1 = true
		p.MosaicSize = 2
		p.WinClipBG1 = true
		p.WinMask1 = 3 // Enable + Invert (clip outside spotlight)
		p.WinLogic = 0
		p.SubEnable = true
		p.ColorAddSub = 0x40 // Half-add color math
	} else {
		p.M7SEL = 0x00 // Wraparound
		p.MosaicBG1 = false
		p.MosaicSize = 1
		p.WinClipBG1 = false
		p.SubEnable = true
		p.ColorAddSub = 0xC0 // Half-subtract fog
	}

	for y := 0; y < ScreenH; y++ {
		// Perspective HDMA scale factor: closer at bottom, distant at top
		denom := y + 24
		scale := (256 * 120) / denom // 8.8 fixed-point scale

		p.M7A = int16((cosA * int32(scale)) >> 8)
		p.M7B = int16((-sinA * int32(scale)) >> 8)
		p.M7C = int16((sinA * int32(scale)) >> 8)
		p.M7D = int16((cosA * int32(scale)) >> 8)

		// Per-scanline COLDATA horizon tint & dynamic spotlight window
		skyR := uint16((223 - y) >> 3)
		skyG := uint16((223 - y) >> 4)
		skyB := uint16(12 + (y >> 4))
		p.SubBackdrop = (skyR & 31) | ((skyG & 31) << 5) | ((skyB & 31) << 10)

		if enableEffects {
			halfW := 40 + (y >> 1)
			if halfW > 120 {
				halfW = 120
			}
			p.WH0 = uint8(128 - halfW)
			p.WH1 = uint8(127 + halfW)
		}

		p.RenderScanline(y)
	}
}
