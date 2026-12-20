package main

SPRITE_HERO := [12]u8{
	0b00011000,
	0b00111100,
	0b01111110,
	0b11011011,
	0b11111111,
	0b01111110,
	0b00100100,
	0b01011010,
	0b10011001,
	0b01111110,
	0b00111100,
	0b00011000,
}

SPRITE_ALIEN := [10]u8{
	0b00111100,
	0b01111110,
	0b11011011,
	0b11111111,
	0b10111101,
	0b10100101,
	0b01011010,
	0b00100100,
	0b01000010,
	0b10000001,
}

step_clocks :: proc "contextless" (t: ^Tia, n: int) {
	for _ in 0 ..< n {
		tia_clock_pixel(t)
	}
}

wsync_end_line :: proc "contextless" (t: ^Tia) {
	if t.hclk > 0 {
		rem := CLOCKS_PER_LINE - t.hclk
		step_clocks(t, rem)
	}
}

// Position object coarsely using RESPx mid-HBLANK/visible beam + HMOVE fine offset
beam_position_object :: proc "contextless" (t: ^Tia, res_reg: u8, hm_reg: u8, target_x: int) {
	wsync_end_line(t)
	clks := HBLANK_CLOCKS + (target_x & ~int(15))
	if clks > 200 do clks = 200
	step_clocks(t, clks)
	tia_write(t, res_reg, 0)
	fine := (target_x & 15) - 7
	if fine < -8 do fine = -8
	if fine > 7 do fine = 7
	hm_val := u8((-fine) << 4)
	tia_write(t, hm_reg, hm_val)
	wsync_end_line(t)
}

run_frame_kernel :: proc "contextless" (t: ^Tia, frame_idx: int) -> u64 {
	t.scanline = 0
	t.hclk = 0
	t.vis_y = -1
	t.hmove_blank = false

	// 3 VSYNC lines
	tia_write(t, 0x01, 0x02) // VBLANK on
	tia_write(t, 0x00, 0x02) // VSYNC on
	for _ in 0 ..< 3 do wsync_end_line(t)
	tia_write(t, 0x00, 0x00) // VSYNC off

	// 37 VBLANK lines: position objects during VBLANK
	tia_write(t, 0x2b, 0x00) // HMCLR
	tia_write(t, 0x2c, 0x00) // CXCLR
	tia_write(t, 0x06, 0x38) // COLUP0 (red/orange)
	tia_write(t, 0x07, 0x9c) // COLUP1 (cyan)
	tia_write(t, 0x08, 0x1e) // COLUPF (gold)
	tia_write(t, 0x09, 0x80) // COLUBK (deep blue)

	hero_x := 36 + frame_idx * 11
	alien_x := 28 + ((frame_idx * 7) % 60)
	m0_x := 40 + frame_idx * 10
	m1_x := 96 - frame_idx * 5
	bl_x := 76 + ((frame_idx * 9) % 40)

	beam_position_object(t, 0x10, 0x20, hero_x)  // P0
	beam_position_object(t, 0x11, 0x21, alien_x) // P1
	beam_position_object(t, 0x12, 0x22, m0_x)    // M0
	beam_position_object(t, 0x13, 0x23, m1_x)    // M1
	beam_position_object(t, 0x14, 0x24, bl_x)    // BL

	// Strobe HMOVE during HBLANK
	step_clocks(t, 12)
	tia_write(t, 0x2a, 0)
	wsync_end_line(t)
	tia_write(t, 0x2b, 0) // HMCLR

	// Finish remaining VBLANK lines
	for t.scanline < 40 {
		step_clocks(t, CLOCKS_PER_LINE)
	}

	// Visible 192 scanlines
	tia_write(t, 0x01, 0x00) // VBLANK off
	t.vis_y = 0

	cx_acc: u64 = 0

	// Zone A (lines 0..23): Scoreboard header using CTRLPF score mode (bit 1) + reflected PF
	tia_write(t, 0x0a, 0x03) // reflect + score mode
	tia_write(t, 0x04, 0x00)
	tia_write(t, 0x05, 0x00)
	for y in 0 ..< 24 {
		// Strobe HMOVE on odd lines to exercise HMOVE comb + fine offsets
		if (y & 7) == 0 {
			tia_write(t, 0x20, u8((1) << 4))
			tia_write(t, 0x2a, 0)
		}
		tia_write(t, 0x0d, 0x00)
		tia_write(t, 0x0e, u8((0x55 + frame_idx * 13 + y) & 0xff))
		tia_write(t, 0x0f, u8((0xaa ~ (y * 7)) & 0xff))
		wsync_end_line(t)
	}

	// Zone B (lines 24..167): Asymmetrical Playfield + multi-copy P1 + VDEL hero P0 + missiles + ball
	tia_write(t, 0x0a, 0x20) // non-reflected, ball width 4, normal priority
	tia_write(t, 0x0b, (frame_idx & 1) != 0 ? 0x08 : 0x00) // REFP0 flip every other frame
	tia_write(t, 0x0c, 0x00)
	tia_write(t, 0x04, 0x25) // P0 double-width (5), M0 width 4
	tia_write(t, 0x05, 0x13) // P1 3-copies close (3), M1 width 2
	tia_write(t, 0x25, 0x01) // VDELP0 on
	tia_write(t, 0x26, 0x00)

	hero_y := 72 + frame_idx * 3
	alien_y := 76 + (frame_idx % 3) * 4

	for y in 24 ..< 168 {
		// Pre-HBLANK register updates
		if y >= hero_y && y < hero_y + len(SPRITE_HERO) {
			tia_write(t, 0x1b, SPRITE_HERO[y - hero_y])
		} else {
			tia_write(t, 0x1b, 0x00)
		}
		if y >= alien_y && y < alien_y + len(SPRITE_ALIEN) {
			tia_write(t, 0x1c, SPRITE_ALIEN[y - alien_y])
		} else {
			tia_write(t, 0x1c, 0x00)
		}

		// Enable missiles and ball in overlapping bands to guarantee collisions
		tia_write(t, 0x1d, (y >= 70 && y < 96) ? 0x02 : 0x00)
		tia_write(t, 0x1e, (y >= 74 && y < 92) ? 0x02 : 0x00)
		tia_write(t, 0x1f, (y >= 64 && y < 104) ? 0x02 : 0x00)

		// Left-half playfield (written during HBLANK)
		tia_write(t, 0x0d, 0xf0) // solid left border wall
		tia_write(t, 0x0e, (y >= 60 && y < 110) ? 0x3c : 0x00)
		tia_write(t, 0x0f, (y & 8) != 0 ? 0x66 : 0x18)

		// Race the beam to mid-scanline (clock 140) and rewrite PF0/PF1/PF2 for asymmetrical right half!
		step_clocks(t, 140)
		tia_write(t, 0x0d, 0x90)
		tia_write(t, 0x0e, (y & 16) != 0 ? 0xc3 : 0x24)
		tia_write(t, 0x0f, 0xff)

		wsync_end_line(t)
	}

	// Zone C (lines 168..191): Floor + priority-flipped status bar
	tia_write(t, 0x0a, 0x05) // reflect + PF priority over sprites
	tia_write(t, 0x1b, 0x00)
	tia_write(t, 0x1c, 0x00)
	tia_write(t, 0x1d, 0x00)
	tia_write(t, 0x1e, 0x00)
	tia_write(t, 0x1f, 0x00)
	for y in 168 ..< 192 {
		tia_write(t, 0x0d, 0xf0)
		tia_write(t, 0x0e, 0xff)
		tia_write(t, 0x0f, (y < 176) ? 0xff : 0x0f)
		wsync_end_line(t)
	}

	// Capture frame collision latches before 30-line overscan
	cx_acc ~= u64(t.cxm0p)
	cx_acc = (cx_acc << 8) | u64(t.cxm1p)
	cx_acc = (cx_acc << 8) | u64(t.cxp0fb)
	cx_acc = (cx_acc << 8) | u64(t.cxp1fb)
	cx_acc = (cx_acc << 8) | u64(t.cxm0fb)
	cx_acc = (cx_acc << 8) | u64(t.cxm1fb)
	cx_acc = (cx_acc << 8) | u64(t.cxblpf)
	cx_acc = (cx_acc << 8) | u64(t.cxppmm)

	tia_write(t, 0x01, 0x02) // VBLANK on for overscan
	for _ in 0 ..< 30 do wsync_end_line(t)

	return cx_acc
}
