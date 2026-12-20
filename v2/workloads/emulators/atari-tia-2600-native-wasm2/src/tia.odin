package main

FRAME_W :: 160
FRAME_H :: 192
CLOCKS_PER_LINE :: 228
HBLANK_CLOCKS :: 68

Tia :: struct {
	// Framebuffer (160 x 192 NTSC color indices)
	fb: [FRAME_W * FRAME_H]u8,

	// Beam counters
	scanline: int,
	hclk:     int,
	vis_y:    int,

	// Video sync/blank
	vsync:       u8,
	vblank:      u8,
	hmove_blank: bool,

	// Colors
	colup0: u8,
	colup1: u8,
	colupf: u8,
	colubk: u8,

	// Playfield & control
	ctrlpf: u8,
	pf0:    u8,
	pf1:    u8,
	pf2:    u8,

	// Player 0/1
	grp0:     u8,
	grp0_old: u8,
	grp1:     u8,
	grp1_old: u8,
	vdelp0:   bool,
	vdelp1:   bool,
	refp0:    bool,
	refp1:    bool,
	nusiz0:   u8,
	nusiz1:   u8,

	// Missiles & Ball
	enam0:     bool,
	enam1:     bool,
	enabl:     bool,
	enabl_old: bool,
	vdelbl:    bool,
	resmp0:    bool,
	resmp1:    bool,

	// Horizontal positions (0..159 in visible coordinates)
	pos_p0: int,
	pos_p1: int,
	pos_m0: int,
	pos_m1: int,
	pos_bl: int,

	// Horizontal motion registers (signed -8..+7 stored in upper nibble)
	hmp0: i8,
	hmp1: i8,
	hmm0: i8,
	hmm1: i8,
	hmbl: i8,

	// Collision latches (exact 2600 CX registers)
	cxm0p:  u8, // bit7: M0-P1, bit6: M0-P0
	cxm1p:  u8, // bit7: M1-P0, bit6: M1-P1
	cxp0fb: u8, // bit7: P0-PF, bit6: P0-BL
	cxp1fb: u8, // bit7: P1-PF, bit6: P1-BL
	cxm0fb: u8, // bit7: M0-PF, bit6: M0-BL
	cxm1fb: u8, // bit7: M1-PF, bit6: M1-BL
	cxblpf: u8, // bit7: BL-PF
	cxppmm: u8, // bit7: P0-P1, bit6: M0-M1

	total_cx_hits: u32,
}

tia_reset :: proc "contextless" (t: ^Tia) {
	t^ = Tia{}
}

decode_hm :: proc "contextless" (val: u8) -> i8 {
	// Upper 4 bits are signed two's complement (-8..+7); positive value moves LEFT on 2600!
	raw := i8(bit_cast_i8(val) >> 4)
	return -raw
}

bit_cast_i8 :: proc "contextless" (v: u8) -> i8 {
	return transmute(i8)v
}

wrap_pos160 :: proc "contextless" (p: int) -> int {
	r := p % 160
	if r < 0 do r += 160
	return r
}

tia_write :: proc "contextless" (t: ^Tia, reg: u8, val: u8) {
	switch reg & 0x3f {
	case 0x00: // VSYNC
		t.vsync = val & 0x02
	case 0x01: // VBLANK
		t.vblank = val & 0x02
	case 0x02: // WSYNC (handled by kernel loop)
	case 0x03: // RSYNC
		t.hclk = 0
	case 0x04: // NUSIZ0
		t.nusiz0 = val & 0x37
	case 0x05: // NUSIZ1
		t.nusiz1 = val & 0x37
	case 0x06: // COLUP0
		t.colup0 = val
	case 0x07: // COLUP1
		t.colup1 = val
	case 0x08: // COLUPF
		t.colupf = val
	case 0x09: // COLUBK
		t.colubk = val
	case 0x0a: // CTRLPF
		t.ctrlpf = val
	case 0x0b: // REFP0
		t.refp0 = (val & 0x08) != 0
	case 0x0c: // REFP1
		t.refp1 = (val & 0x08) != 0
	case 0x0d: // PF0
		t.pf0 = val
	case 0x0e: // PF1
		t.pf1 = val
	case 0x0f: // PF2
		t.pf2 = val
	case 0x10: // RESP0
		vis := t.hclk - HBLANK_CLOCKS
		if vis < 0 do vis = 3
		t.pos_p0 = wrap_pos160(vis + 5)
	case 0x11: // RESP1
		vis := t.hclk - HBLANK_CLOCKS
		if vis < 0 do vis = 3
		t.pos_p1 = wrap_pos160(vis + 5)
	case 0x12: // RESM0
		vis := t.hclk - HBLANK_CLOCKS
		if vis < 0 do vis = 3
		t.pos_m0 = wrap_pos160(vis + 4)
	case 0x13: // RESM1
		vis := t.hclk - HBLANK_CLOCKS
		if vis < 0 do vis = 3
		t.pos_m1 = wrap_pos160(vis + 4)
	case 0x14: // RESBL
		vis := t.hclk - HBLANK_CLOCKS
		if vis < 0 do vis = 3
		t.pos_bl = wrap_pos160(vis + 4)
	case 0x1b: // GRP0
		t.grp0 = val
		t.grp1_old = t.grp1
	case 0x1c: // GRP1
		t.grp1 = val
		t.grp0_old = t.grp0
		t.enabl_old = t.enabl
	case 0x1d: // ENAM0
		t.enam0 = (val & 0x02) != 0
	case 0x1e: // ENAM1
		t.enam1 = (val & 0x02) != 0
	case 0x1f: // ENABL
		t.enabl = (val & 0x02) != 0
	case 0x20: // HMP0
		t.hmp0 = decode_hm(val)
	case 0x21: // HMP1
		t.hmp1 = decode_hm(val)
	case 0x22: // HMM0
		t.hmm0 = decode_hm(val)
	case 0x23: // HMM1
		t.hmm1 = decode_hm(val)
	case 0x24: // HMBL
		t.hmbl = decode_hm(val)
	case 0x25: // VDELP0
		t.vdelp0 = (val & 0x01) != 0
	case 0x26: // VDELP1
		t.vdelp1 = (val & 0x01) != 0
	case 0x27: // VDELBL
		t.vdelbl = (val & 0x01) != 0
	case 0x28: // RESMP0
		t.resmp0 = (val & 0x02) != 0
		if t.resmp0 {
			t.pos_m0 = wrap_pos160(t.pos_p0 + 4)
		}
	case 0x29: // RESMP1
		t.resmp1 = (val & 0x02) != 0
		if t.resmp1 {
			t.pos_m1 = wrap_pos160(t.pos_p1 + 4)
		}
	case 0x2a: // HMOVE
		t.pos_p0 = wrap_pos160(t.pos_p0 + int(t.hmp0))
		t.pos_p1 = wrap_pos160(t.pos_p1 + int(t.hmp1))
		t.pos_m0 = wrap_pos160(t.pos_m0 + int(t.hmm0))
		t.pos_m1 = wrap_pos160(t.pos_m1 + int(t.hmm1))
		t.pos_bl = wrap_pos160(t.pos_bl + int(t.hmbl))
		if t.resmp0 do t.pos_m0 = wrap_pos160(t.pos_p0 + 4)
		if t.resmp1 do t.pos_m1 = wrap_pos160(t.pos_p1 + 4)
		if t.hclk < HBLANK_CLOCKS {
			t.hmove_blank = true
		}
	case 0x2b: // HMCLR
		t.hmp0 = 0
		t.hmp1 = 0
		t.hmm0 = 0
		t.hmm1 = 0
		t.hmbl = 0
	case 0x2c: // CXCLR
		t.cxm0p = 0
		t.cxm1p = 0
		t.cxp0fb = 0
		t.cxp1fb = 0
		t.cxm0fb = 0
		t.cxm1fb = 0
		t.cxblpf = 0
		t.cxppmm = 0
	}
}

eval_pf_bit :: proc "contextless" (t: ^Tia, vis_x: int) -> (on: bool, right_half: bool) {
	pf_clk := vis_x >> 2 // 0..39
	right := pf_clk >= 20
	idx := pf_clk
	if right {
		if (t.ctrlpf & 0x01) != 0 {
			// Reflect
			idx = 39 - pf_clk
		} else {
			idx = pf_clk - 20
		}
	}
	if idx < 4 {
		// PF0 bits 4..7 in normal order
		return ((t.pf0 >> u8(4 + idx)) & 1) != 0, right
	} else if idx < 12 {
		// PF1 bits 7..0 MSB first
		return ((t.pf1 >> u8(7 - (idx - 4))) & 1) != 0, right
	} else {
		// PF2 bits 0..7 LSB first
		return ((t.pf2 >> u8(idx - 12)) & 1) != 0, right
	}
}

player_copies_and_scale :: proc "contextless" (nusiz: u8) -> (count: int, spacing: int, scale: int) {
	switch nusiz & 0x07 {
	case 0:
		return 1, 0, 1
	case 1:
		return 2, 16, 1
	case 2:
		return 2, 32, 1
	case 3:
		return 3, 16, 1
	case 4:
		return 2, 64, 1
	case 5:
		return 1, 0, 2
	case 6:
		return 3, 32, 1
	case 7:
		return 1, 0, 4
	}
	return 1, 0, 1
}

eval_player_pixel :: proc "contextless" (vis_x: int, pos: int, grp: u8, refl: bool, nusiz: u8) -> bool {
	if grp == 0 do return false
	count, spacing, scale := player_copies_and_scale(nusiz)
	width := 8 * scale
	for c in 0 ..< count {
		start := wrap_pos160(pos + c * spacing)
		dx := vis_x - start
		if dx >= 0 && dx < width {
			px := dx / scale
			bit := refl ? u8(px) : u8(7 - px)
			if ((grp >> bit) & 1) != 0 {
				return true
			}
		}
	}
	return false
}

eval_missile_pixel :: proc "contextless" (vis_x: int, pos: int, enabled: bool, resmp: bool, nusiz: u8) -> bool {
	if !enabled || resmp do return false
	w := 1 << ((nusiz >> 4) & 0x03) // 1, 2, 4, 8
	count, spacing, _ := player_copies_and_scale(nusiz)
	for c in 0 ..< count {
		start := wrap_pos160(pos + c * spacing)
		dx := vis_x - start
		if dx >= 0 && dx < w {
			return true
		}
	}
	return false
}

eval_ball_pixel :: proc "contextless" (vis_x: int, pos: int, enabled: bool, ctrlpf: u8) -> bool {
	if !enabled do return false
	w := 1 << ((ctrlpf >> 4) & 0x03) // 1, 2, 4, 8
	dx := vis_x - pos
	return dx >= 0 && dx < w
}

tia_clock_pixel :: proc "contextless" (t: ^Tia) {
	if t.hclk >= HBLANK_CLOCKS && t.vblank == 0 && t.vis_y >= 0 && t.vis_y < FRAME_H {
		vis_x := t.hclk - HBLANK_CLOCKS
		if t.hmove_blank && vis_x < 8 {
			t.fb[t.vis_y * FRAME_W + vis_x] = 0x00
		} else {
			pf_on, pf_right := eval_pf_bit(t, vis_x)
			g0 := t.vdelp0 ? t.grp0_old : t.grp0
			g1 := t.vdelp1 ? t.grp1_old : t.grp1
			bl_en := t.vdelbl ? t.enabl_old : t.enabl

			p0_on := eval_player_pixel(vis_x, t.pos_p0, g0, t.refp0, t.nusiz0)
			p1_on := eval_player_pixel(vis_x, t.pos_p1, g1, t.refp1, t.nusiz1)
			m0_on := eval_missile_pixel(vis_x, t.pos_m0, t.enam0, t.resmp0, t.nusiz0)
			m1_on := eval_missile_pixel(vis_x, t.pos_m1, t.enam1, t.resmp1, t.nusiz1)
			bl_on := eval_ball_pixel(vis_x, t.pos_bl, bl_en, t.ctrlpf)

			// Latch 15 collision bits
			if m0_on && p1_on { t.cxm0p |= 0x80; t.total_cx_hits += 1 }
			if m0_on && p0_on { t.cxm0p |= 0x40; t.total_cx_hits += 1 }
			if m1_on && p0_on { t.cxm1p |= 0x80; t.total_cx_hits += 1 }
			if m1_on && p1_on { t.cxm1p |= 0x40; t.total_cx_hits += 1 }
			if p0_on && pf_on { t.cxp0fb |= 0x80; t.total_cx_hits += 1 }
			if p0_on && bl_on { t.cxp0fb |= 0x40; t.total_cx_hits += 1 }
			if p1_on && pf_on { t.cxp1fb |= 0x80; t.total_cx_hits += 1 }
			if p1_on && bl_on { t.cxp1fb |= 0x40; t.total_cx_hits += 1 }
			if m0_on && pf_on { t.cxm0fb |= 0x80; t.total_cx_hits += 1 }
			if m0_on && bl_on { t.cxm0fb |= 0x40; t.total_cx_hits += 1 }
			if m1_on && pf_on { t.cxm1fb |= 0x80; t.total_cx_hits += 1 }
			if m1_on && bl_on { t.cxm1fb |= 0x40; t.total_cx_hits += 1 }
			if bl_on && pf_on { t.cxblpf |= 0x80; t.total_cx_hits += 1 }
			if p0_on && p1_on { t.cxppmm |= 0x80; t.total_cx_hits += 1 }
			if m0_on && m1_on { t.cxppmm |= 0x40; t.total_cx_hits += 1 }

			pf_col := t.colupf
			if (t.ctrlpf & 0x02) != 0 {
				// Score mode
				pf_col = pf_right ? t.colup1 : t.colup0
			}

			color := t.colubk
			if (t.ctrlpf & 0x04) != 0 {
				// PF & BL priority over players/missiles
				if p1_on || m1_on do color = t.colup1
				if p0_on || m0_on do color = t.colup0
				if pf_on || bl_on do color = pf_col
			} else {
				if pf_on || bl_on do color = pf_col
				if p1_on || m1_on do color = t.colup1
				if p0_on || m0_on do color = t.colup0
			}
			t.fb[t.vis_y * FRAME_W + vis_x] = color
		}
	}

	t.hclk += 1
	if t.hclk >= CLOCKS_PER_LINE {
		t.hclk = 0
		t.hmove_blank = false
		t.scanline += 1
		if t.vblank == 0 && t.scanline >= 40 && t.scanline < 232 {
			t.vis_y = t.scanline - 40
		} else {
			t.vis_y = -1
		}
	}
}
