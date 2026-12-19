package main

const (
	ScreenW   = 256
	ScreenH   = 224
	VRAMBytes = 65536
)

type Mode7PPU struct {
	VRAM   [VRAMBytes]byte
	CGRAM  [256]uint16
	Frame  [ScreenW * ScreenH]uint16

	// Mode 7 registers
	M7SEL   uint8
	M7A     int16
	M7B     int16
	M7C     int16
	M7D     int16
	M7X     int16 // 13-bit signed
	M7Y     int16 // 13-bit signed
	BG1HOFS int16 // 13-bit signed
	BG1VOFS int16 // 13-bit signed

	// Mosaic & Windows
	MosaicSize uint8 // 1..16
	MosaicBG1  bool
	WH0        uint8
	WH1        uint8
	WH2        uint8
	WH3        uint8
	WinMask1   uint8 // bit 0=enable, bit 1=invert
	WinMask2   uint8
	WinLogic   uint8 // 0=OR, 1=AND, 2=XOR, 3=XNOR
	WinClipBG1 bool

	// Color math
	SubBackdrop uint16 // COLDATA BGR555
	SubEnable   bool
	ColorAddSub uint8 // bit 7: 1=sub, 0=add; bit 6: half blend
	PixelsDrawn uint32
	ClippedPix  uint32
}

func (p *Mode7PPU) Reset() {
	for i := 0; i < VRAMBytes; i++ {
		p.VRAM[i] = 0
	}
	for i := 0; i < 256; i++ {
		p.CGRAM[i] = 0
	}
	for i := 0; i < len(p.Frame); i++ {
		p.Frame[i] = 0
	}
	p.M7SEL = 0
	p.M7A = 256
	p.M7B = 0
	p.M7C = 0
	p.M7D = 256
	p.M7X = 0
	p.M7Y = 0
	p.BG1HOFS = 0
	p.BG1VOFS = 0
	p.MosaicSize = 1
	p.MosaicBG1 = false
	p.WH0, p.WH1 = 0, 255
	p.WH2, p.WH3 = 0, 0
	p.WinMask1, p.WinMask2 = 0, 0
	p.WinLogic = 0
	p.WinClipBG1 = false
	p.SubBackdrop = 0
	p.SubEnable = false
	p.ColorAddSub = 0
	p.PixelsDrawn = 0
	p.ClippedPix = 0
}

func sext13(v int16) int32 {
	x := int32(v) & 0x1FFF
	if (x & 0x1000) != 0 {
		x |= ^0x1FFF
	}
	return x
}

func (p *Mode7PPU) evalWindow(x int) bool {
	if !p.WinClipBG1 {
		return false
	}
	w1 := false
	if (p.WinMask1 & 1) != 0 {
		inside := x >= int(p.WH0) && x <= int(p.WH1)
		if (p.WinMask1 & 2) != 0 {
			inside = !inside
		}
		w1 = inside
	}
	w2 := false
	if (p.WinMask2 & 1) != 0 {
		inside := x >= int(p.WH2) && x <= int(p.WH3)
		if (p.WinMask2 & 2) != 0 {
			inside = !inside
		}
		w2 = inside
	}
	e1 := (p.WinMask1 & 1) != 0
	e2 := (p.WinMask2 & 1) != 0
	if !e1 && !e2 {
		return false
	}
	if e1 && !e2 {
		return w1
	}
	if !e1 && e2 {
		return w2
	}
	switch p.WinLogic & 3 {
	case 0:
		return w1 || w2
	case 1:
		return w1 && w2
	case 2:
		return w1 != w2
	default:
		return w1 == w2
	}
}

func blendColorMath(mainCol uint16, subCol uint16, cfg uint8) uint16 {
	mr := int(mainCol & 0x1F)
	mg := int((mainCol >> 5) & 0x1F)
	mb := int((mainCol >> 10) & 0x1F)

	sr := int(subCol & 0x1F)
	sg := int((subCol >> 5) & 0x1F)
	sb := int((subCol >> 10) & 0x1F)

	isSub := (cfg & 0x80) != 0
	isHalf := (cfg & 0x40) != 0

	var r, g, b int
	if isSub {
		r = mr - sr
		g = mg - sg
		b = mb - sb
	} else {
		r = mr + sr
		g = mg + sg
		b = mb + sb
	}
	if isHalf {
		r >>= 1
		g >>= 1
		b >>= 1
	}
	if r < 0 {
		r = 0
	} else if r > 31 {
		r = 31
	}
	if g < 0 {
		g = 0
	} else if g > 31 {
		g = 31
	}
	if b < 0 {
		b = 0
	} else if b > 31 {
		b = 31
	}
	return uint16(r | (g << 5) | (b << 10))
}

func (p *Mode7PPU) sampleMode7Texel(u int32, v int32) uint8 {
	screenOver := (p.M7SEL >> 6) & 3
	if u < 0 || u >= 1024 || v < 0 || v >= 1024 {
		switch screenOver {
		case 2:
			// Transparent (backdrop)
			return 0
		case 3:
			// Fill with tile 0 wrapping within 8x8 tile
			tx := u & 7
			ty := v & 7
			return p.VRAM[((ty*8+tx)<<1)+1]
		default:
			// Wrap around 1024x1024 playfield
			u &= 1023
			v &= 1023
		}
	}
	tileX := (u >> 3) & 127
	tileY := (v >> 3) & 127
	px := u & 7
	py := v & 7
	tileNum := int32(p.VRAM[(tileY*128+tileX)<<1])
	chrAddr := ((tileNum * 64) + (py * 8) + px) << 1
	return p.VRAM[chrAddr+1]
}

func (p *Mode7PPU) RenderScanline(y int) {
	if y < 0 || y >= ScreenH {
		return
	}
	yEff := y
	if p.MosaicBG1 && p.MosaicSize > 1 {
		ms := int(p.MosaicSize)
		yEff = (y / ms) * ms
	}
	if (p.M7SEL & 2) != 0 {
		yEff = 255 - yEff
	}

	cx := sext13(p.M7X)
	cy := sext13(p.M7Y)
	hofs := sext13(p.BG1HOFS)
	vofs := sext13(p.BG1VOFS)

	ry := int32(yEff) + vofs - cy
	// 13-bit wrap on origin delta
	if (ry & 0x2000) != 0 {
		ry |= ^0x1FFF
	}

	a := int32(p.M7A)
	b := int32(p.M7B)
	c := int32(p.M7C)
	d := int32(p.M7D)

	baseU := (b * ry) + (cx << 8)
	baseV := (d * ry) + (cx << 8)
	// Actually M7Y is center for V! Fix baseV:
	baseV = (d * ry) + (cy << 8)

	rowOff := y * ScreenW
	ms := int(p.MosaicSize)
	if ms < 1 {
		ms = 1
	}

	for x := 0; x < ScreenW; x++ {
		if p.evalWindow(x) {
			p.Frame[rowOff+x] = p.CGRAM[0]
			p.ClippedPix++
			continue
		}

		xEff := x
		if p.MosaicBG1 && ms > 1 {
			xEff = (x / ms) * ms
		}
		if (p.M7SEL & 1) != 0 {
			xEff = 255 - xEff
		}

		rx := int32(xEff) + hofs - cx
		u := (a*rx + baseU) >> 8
		v := (c*rx + baseV) >> 8

		palIdx := p.sampleMode7Texel(u, v)
		mainCol := p.CGRAM[palIdx]
		if palIdx == 0 {
			mainCol = p.CGRAM[0]
		}
		if p.SubEnable {
			// Sub-screen gradient / backdrop color math
			subCol := p.SubBackdrop
			if palIdx != 0 {
				mainCol = blendColorMath(mainCol, subCol, p.ColorAddSub)
			}
		}
		p.Frame[rowOff+x] = mainCol
		p.PixelsDrawn++
	}
}
