package main

SCREEN_W :: 256
SCREEN_H :: 240

MirrorMode :: enum u8 {
	Horizontal,
	Vertical,
	SingleLow,
	FourScreen,
}

Ppu2C02 :: struct {
	chr_rom:               [8192]u8,
	nametable:             [2048]u8,
	palette:               [32]u8,
	oam:                   [256]u8,
	sec_oam:               [32]u8,
	sec_sprite_idx:        [8]u8,
	sec_count:             u8,
	sprite0_on_line:       bool,
	ctrl:                  u8,
	mask:                  u8,
	status:                u8,
	oam_addr:              u8,
	v:                     u16,
	t:                     u16,
	fine_x:                u8,
	w:                     bool,
	data_buf:              u8,
	mirror:                MirrorMode,
	framebuffer:           [SCREEN_W * SCREEN_H]u8,
	sprite0_hit_count:     u32,
	sprite_overflow_count: u32,
}

ppu_init :: proc "contextless" (ppu: ^Ppu2C02, mirror: MirrorMode) {
	for i in 0 ..< len(ppu.chr_rom) { ppu.chr_rom[i] = 0 }
	for i in 0 ..< len(ppu.nametable) { ppu.nametable[i] = 0 }
	for i in 0 ..< len(ppu.palette) { ppu.palette[i] = 0x0F }
	for i in 0 ..< len(ppu.oam) { ppu.oam[i] = 0xFF }
	for i in 0 ..< len(ppu.sec_oam) { ppu.sec_oam[i] = 0xFF }
	for i in 0 ..< len(ppu.framebuffer) { ppu.framebuffer[i] = 0x0F }
	ppu.sec_count = 0
	ppu.sprite0_on_line = false
	ppu.ctrl = 0
	ppu.mask = 0
	ppu.status = 0
	ppu.oam_addr = 0
	ppu.v = 0
	ppu.t = 0
	ppu.fine_x = 0
	ppu.w = false
	ppu.data_buf = 0
	ppu.mirror = mirror
	ppu.sprite0_hit_count = 0
	ppu.sprite_overflow_count = 0
}

mirror_nt_addr :: proc "contextless" (mirror: MirrorMode, addr: u16) -> u16 {
	a := (addr - 0x2000) & 0x0FFF
	nt := a >> 10
	off := a & 0x03FF
	switch mirror {
	case .Horizontal:
		// NT0,NT1 -> bank 0; NT2,NT3 -> bank 1
		return ((nt >> 1) << 10) | off
	case .Vertical:
		// NT0,NT2 -> bank 0; NT1,NT3 -> bank 1
		return ((nt & 1) << 10) | off
	case .SingleLow:
		return off
	case .FourScreen:
		return ((nt & 1) << 10) | off
	}
	return off
}

mirror_palette_addr :: #force_inline proc "contextless" (addr: u16) -> u16 {
	p := addr & 0x1F
	if (p & 0x13) == 0x10 {
		p &= ~u16(0x10)
	}
	return p
}

ppu_read_vram :: proc "contextless" (ppu: ^Ppu2C02, addr: u16) -> u8 {
	a := addr & 0x3FFF
	if a < 0x2000 {
		return ppu.chr_rom[a]
	} else if a < 0x3F00 {
		return ppu.nametable[mirror_nt_addr(ppu.mirror, a)]
	} else {
		return ppu.palette[mirror_palette_addr(a)] & 0x3F
	}
}

ppu_write_vram :: proc "contextless" (ppu: ^Ppu2C02, addr: u16, val: u8) {
	a := addr & 0x3FFF
	if a < 0x2000 {
		ppu.chr_rom[a] = val
	} else if a < 0x3F00 {
		ppu.nametable[mirror_nt_addr(ppu.mirror, a)] = val
	} else {
		ppu.palette[mirror_palette_addr(a)] = val & 0x3F
	}
}

ppu_write_reg :: proc "contextless" (ppu: ^Ppu2C02, reg: u16, val: u8) {
	switch reg & 7 {
	case 0: // PPUCTRL ($2000)
		ppu.ctrl = val
		ppu.t = (ppu.t & 0xF3FF) | (u16(val & 0x03) << 10)
	case 1: // PPUMASK ($2001)
		ppu.mask = val
	case 3: // OAMADDR ($2003)
		ppu.oam_addr = val
	case 4: // OAMDATA ($2004)
		ppu.oam[ppu.oam_addr] = val
		ppu.oam_addr += 1
	case 5: // PPUSCROLL ($2005)
		if !ppu.w {
			ppu.t = (ppu.t & 0xFFE0) | u16(val >> 3)
			ppu.fine_x = val & 0x07
			ppu.w = true
		} else {
			ppu.t = (ppu.t & 0x8FFF) | (u16(val & 0x07) << 12)
			ppu.t = (ppu.t & 0xFC1F) | (u16(val & 0xF8) << 2)
			ppu.w = false
		}
	case 6: // PPUADDR ($2006)
		if !ppu.w {
			ppu.t = (ppu.t & 0x00FF) | (u16(val & 0x3F) << 8)
			ppu.w = true
		} else {
			ppu.t = (ppu.t & 0xFF00) | u16(val)
			ppu.v = ppu.t
			ppu.w = false
		}
	case 7: // PPUDATA ($2007)
		ppu_write_vram(ppu, ppu.v, val)
		inc: u16 = 32 if (ppu.ctrl & 0x04) != 0 else 1
		ppu.v = (ppu.v + inc) & 0x7FFF
	}
}

ppu_read_reg :: proc "contextless" (ppu: ^Ppu2C02, reg: u16) -> u8 {
	switch reg & 7 {
	case 2: // PPUSTATUS ($2002)
		res := ppu.status & 0xE0
		ppu.status &= ~u8(0x80)
		ppu.w = false
		return res
	case 4: // OAMDATA ($2004)
		return ppu.oam[ppu.oam_addr]
	case 7: // PPUDATA ($2007)
		a := ppu.v & 0x3FFF
		res := ppu.data_buf
		ppu.data_buf = ppu_read_vram(ppu, a)
		if a >= 0x3F00 {
			res = ppu.data_buf
		}
		inc: u16 = 32 if (ppu.ctrl & 0x04) != 0 else 1
		ppu.v = (ppu.v + inc) & 0x7FFF
		return res
	}
	return 0
}

loopy_inc_x :: proc "contextless" (ppu: ^Ppu2C02) {
	if (ppu.mask & 0x18) == 0 { return }
	if (ppu.v & 0x001F) == 31 {
		ppu.v &= ~u16(0x001F)
		ppu.v ~= 0x0400
	} else {
		ppu.v += 1
	}
}

loopy_inc_y :: proc "contextless" (ppu: ^Ppu2C02) {
	if (ppu.mask & 0x18) == 0 { return }
	if (ppu.v & 0x7000) != 0x7000 {
		ppu.v += 0x1000
	} else {
		ppu.v &= ~u16(0x7000)
		y := (ppu.v & 0x03E0) >> 5
		if y == 29 {
			y = 0
			ppu.v ~= 0x0800
		} else if y == 31 {
			y = 0
		} else {
			y += 1
		}
		ppu.v = (ppu.v & ~u16(0x03E0)) | (y << 5)
	}
}

loopy_copy_x :: proc "contextless" (ppu: ^Ppu2C02) {
	if (ppu.mask & 0x18) == 0 { return }
	ppu.v = (ppu.v & ~u16(0x041F)) | (ppu.t & 0x041F)
}

loopy_copy_y :: proc "contextless" (ppu: ^Ppu2C02) {
	if (ppu.mask & 0x18) == 0 { return }
	ppu.v = (ppu.v & ~u16(0x7BE0)) | (ppu.t & 0x7BE0)
}
