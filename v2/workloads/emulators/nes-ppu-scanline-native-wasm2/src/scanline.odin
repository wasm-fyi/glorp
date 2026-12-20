package main

SpriteShift :: struct {
	pat_lo: u8,
	pat_hi: u8,
	attr:   u8,
	x:      u8,
	is_s0:  bool,
}

evaluate_sprites :: proc "contextless" (ppu: ^Ppu2C02, scanline: int) {
	ppu.sec_count = 0
	ppu.sprite0_on_line = false
	for i in 0 ..< 32 {
		ppu.sec_oam[i] = 0xFF
	}

	sprite_h := 16 if (ppu.ctrl & 0x20) != 0 else 8

	for i in 0 ..< 64 {
		base := i * 4
		sy := int(ppu.oam[base]) + 1 // OAM Y is displayed at Y+1
		diff := scanline - sy
		if diff >= 0 && diff < sprite_h {
			if ppu.sec_count < 8 {
				dst := int(ppu.sec_count) * 4
				ppu.sec_oam[dst + 0] = ppu.oam[base + 0]
				ppu.sec_oam[dst + 1] = ppu.oam[base + 1]
				ppu.sec_oam[dst + 2] = ppu.oam[base + 2]
				ppu.sec_oam[dst + 3] = ppu.oam[base + 3]
				ppu.sec_sprite_idx[ppu.sec_count] = u8(i)
				if i == 0 {
					ppu.sprite0_on_line = true
				}
				ppu.sec_count += 1
			} else {
				if (ppu.status & 0x20) == 0 {
					ppu.status |= 0x20
					ppu.sprite_overflow_count += 1
				}
				break
			}
		}
	}
}

load_scanline_sprites :: proc "contextless" (ppu: ^Ppu2C02, scanline: int, slots: ^[8]SpriteShift) {
	is_8x16 := (ppu.ctrl & 0x20) != 0
	sp_table: u16 = 0x1000 if (ppu.ctrl & 0x08) != 0 else 0x0000

	for i in 0 ..< int(ppu.sec_count) {
		base := i * 4
		sy := int(ppu.sec_oam[base + 0]) + 1
		tile := ppu.sec_oam[base + 1]
		attr := ppu.sec_oam[base + 2]
		sx := ppu.sec_oam[base + 3]

		row := scanline - sy
		flip_v := (attr & 0x80) != 0
		flip_h := (attr & 0x40) != 0

		addr: u16
		if is_8x16 {
			if flip_v { row = 15 - row }
			tbl := u16(tile & 0x01) << 12
			t_idx := u16(tile & 0xFE)
			if row >= 8 {
				t_idx += 1
				row -= 8
			}
			addr = tbl + (t_idx << 4) + u16(row)
		} else {
			if flip_v { row = 7 - row }
			addr = sp_table + (u16(tile) << 4) + u16(row)
		}

		lo := ppu_read_vram(ppu, addr)
		hi := ppu_read_vram(ppu, addr + 8)
		if flip_h {
			lo = reverse_bits8(lo)
			hi = reverse_bits8(hi)
		}

		slots[i] = SpriteShift{
			pat_lo = lo,
			pat_hi = hi,
			attr   = attr,
			x      = sx,
			is_s0  = (ppu.sec_sprite_idx[i] == 0),
		}
	}
}

reverse_bits8 :: #force_inline proc "contextless" (b: u8) -> u8 {
	v := b
	v = ((v & 0xF0) >> 4) | ((v & 0x0F) << 4)
	v = ((v & 0xCC) >> 2) | ((v & 0x33) << 2)
	v = ((v & 0xAA) >> 1) | ((v & 0x55) << 1)
	return v
}

fetch_bg_tile :: proc "contextless" (ppu: ^Ppu2C02) -> (lo: u8, hi: u8, attr: u8) {
	v := ppu.v
	nt_addr := 0x2000 | (v & 0x0FFF)
	tile_id := ppu_read_vram(ppu, nt_addr)

	at_addr := 0x23C0 | (v & 0x0C00) | ((v >> 4) & 0x38) | ((v >> 2) & 0x07)
	at_byte := ppu_read_vram(ppu, at_addr)
	shift := ((v >> 4) & 4) | (v & 2)
	pal := (at_byte >> shift) & 0x03

	bg_table: u16 = 0x1000 if (ppu.ctrl & 0x10) != 0 else 0x0000
	fine_y := (v >> 12) & 0x07
	pat_addr := bg_table + (u16(tile_id) << 4) + fine_y

	lo = ppu_read_vram(ppu, pat_addr)
	hi = ppu_read_vram(ppu, pat_addr + 8)
	attr = pal
	return
}

render_scanline :: proc "contextless" (ppu: ^Ppu2C02, scanline: int) {
	evaluate_sprites(ppu, scanline)

	slots: [8]SpriteShift
	load_scanline_sprites(ppu, scanline, &slots)

	bg_shift_lo: u16 = 0
	bg_shift_hi: u16 = 0
	at_shift_lo: u16 = 0
	at_shift_hi: u16 = 0

	// Pre-fetch first two tiles for scanline shift registers
	for _ in 0 ..< 2 {
		lo, hi, pal := fetch_bg_tile(ppu)
		bg_shift_lo = (bg_shift_lo << 8) | u16(lo)
		bg_shift_hi = (bg_shift_hi << 8) | u16(hi)
		at_shift_lo = (at_shift_lo << 8) | (0xFF if (pal & 1) != 0 else 0x00)
		at_shift_hi = (at_shift_hi << 8) | (0xFF if (pal & 2) != 0 else 0x00)
		loopy_inc_x(ppu)
	}

	show_bg := (ppu.mask & 0x08) != 0
	show_sp := (ppu.mask & 0x10) != 0
	show_bg_left := (ppu.mask & 0x02) != 0
	show_sp_left := (ppu.mask & 0x04) != 0
	row_off := scanline * SCREEN_W

	for x in 0 ..< SCREEN_W {
		// Background pixel via fine_x mux
		bg_px: u8 = 0
		bg_pal: u8 = 0
		if show_bg && (x >= 8 || show_bg_left) {
			mux := u16(0x8000) >> ppu.fine_x
			p0: u8 = 1 if (bg_shift_lo & mux) != 0 else 0
			p1: u8 = 2 if (bg_shift_hi & mux) != 0 else 0
			bg_px = p0 | p1
			a0: u8 = 1 if (at_shift_lo & mux) != 0 else 0
			a1: u8 = 2 if (at_shift_hi & mux) != 0 else 0
			bg_pal = a0 | a1
		}

		// Sprite pixel from first non-transparent sprite in secondary OAM
		sp_px: u8 = 0
		sp_pal: u8 = 0
		sp_behind := false
		sp_is_s0 := false

		if show_sp && (x >= 8 || show_sp_left) {
			for i in 0 ..< int(ppu.sec_count) {
				sx := int(slots[i].x)
				if x >= sx && x < sx + 8 {
					bit := u8(0x80) >> u8(x - sx)
					c0: u8 = 1 if (slots[i].pat_lo & bit) != 0 else 0
					c1: u8 = 2 if (slots[i].pat_hi & bit) != 0 else 0
					px := c0 | c1
					if px != 0 {
						sp_px = px
						sp_pal = (slots[i].attr & 0x03) + 4
						sp_behind = (slots[i].attr & 0x20) != 0
						sp_is_s0 = slots[i].is_s0
						break
					}
				}
			}
		}

		// Priority multiplexer & Sprite-0 Hit detection
		final_addr: u16 = 0
		if bg_px == 0 && sp_px == 0 {
			final_addr = 0
		} else if bg_px == 0 && sp_px != 0 {
			final_addr = (u16(sp_pal) << 2) | u16(sp_px)
		} else if bg_px != 0 && sp_px == 0 {
			final_addr = (u16(bg_pal) << 2) | u16(bg_px)
		} else {
			if sp_is_s0 && x < 255 {
				if (ppu.status & 0x40) == 0 {
					ppu.status |= 0x40
					ppu.sprite0_hit_count += 1
				}
			}
			if sp_behind {
				final_addr = (u16(bg_pal) << 2) | u16(bg_px)
			} else {
				final_addr = (u16(sp_pal) << 2) | u16(sp_px)
			}
		}

		ppu.framebuffer[row_off + x] = ppu.palette[final_addr] & 0x3F

		// Shift background registers by 1
		bg_shift_lo <<= 1
		bg_shift_hi <<= 1
		at_shift_lo <<= 1
		at_shift_hi <<= 1

		// Every 8 pixels, latch next tile into lower 8 bits of shift registers
		if (x & 7) == 7 {
			lo, hi, pal := fetch_bg_tile(ppu)
			bg_shift_lo = (bg_shift_lo & 0xFF00) | u16(lo)
			bg_shift_hi = (bg_shift_hi & 0xFF00) | u16(hi)
			at_shift_lo = (at_shift_lo & 0xFF00) | (0xFF if (pal & 1) != 0 else 0x00)
			at_shift_hi = (at_shift_hi & 0xFF00) | (0xFF if (pal & 2) != 0 else 0x00)
			loopy_inc_x(ppu)
		}
	}

	loopy_inc_y(ppu)
	loopy_copy_x(ppu)
}
