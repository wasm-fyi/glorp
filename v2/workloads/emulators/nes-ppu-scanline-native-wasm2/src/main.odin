package main

g_ppu: Ppu2C02

fnv1a_u64 :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

render_scene_frames :: proc "contextless" (ppu: ^Ppu2C02, mirror: MirrorMode, use_8x16: bool, h0: u64) -> u64 {
	h := h0
	ppu_init(ppu, mirror)
	populate_chr_tiles(ppu)
	setup_palettes(ppu)
	setup_nametables(ppu)

	// Verify PPUDATA buffered readback at $2060 (row 3, col 0 -> tile 1)
	ppu_write_reg(ppu, 6, 0x20)
	ppu_write_reg(ppu, 6, 0x60)
	_ = ppu_read_reg(ppu, 7) // dummy buffered read
	tile_check := ppu_read_reg(ppu, 7)
	h = fnv1a_u64(h, u64(tile_check))

	for frame in 0 ..< 3 {
		setup_oam(ppu, frame, use_8x16)

		// Begin frame: clear VBlank, Sprite-0 Hit, Sprite Overflow
		ppu.status = 0
		ctrl_base: u8 = 0x08 | (0x20 if use_8x16 else 0x00)
		ppu_write_reg(ppu, 0, ctrl_base)
		ppu_write_reg(ppu, 1, 0x1E) // Show BG + Sprites + left 8px

		// Top HUD scroll = (0, 0)
		_ = ppu_read_reg(ppu, 2) // reset w latch
		ppu_write_reg(ppu, 5, 0)
		ppu_write_reg(ppu, 5, 0)
		loopy_copy_x(ppu)
		loopy_copy_y(ppu)

		hit_seen := false
		for sl in 0 ..< SCREEN_H {
			render_scanline(ppu, sl)
			// Mid-frame split-screen scroll right after Sprite-0 hit!
			if !hit_seen && (ppu_read_reg(ppu, 2) & 0x40) != 0 {
				hit_seen = true
				scroll_x := u8((frame * 29 + 13) & 0xFF)
				ppu_write_reg(ppu, 0, ctrl_base | u8(frame & 1))
				ppu_write_reg(ppu, 5, scroll_x)
				ppu_write_reg(ppu, 5, 0)
				loopy_copy_x(ppu)
			}
		}

		// Enter VBlank at scanline 241
		ppu.status |= 0x80
		h = fnv1a_u64(h, u64(ppu.status))
		h = fnv1a_u64(h, u64(ppu.sprite0_hit_count))
		h = fnv1a_u64(h, u64(ppu.sprite_overflow_count))

		// Sample every 4th pixel for fast deterministic framebuffer digest
		for i := 0; i < SCREEN_W * SCREEN_H; i += 4 {
			w := u32(ppu.framebuffer[i]) |
				(u32(ppu.framebuffer[i + 1]) << 8) |
				(u32(ppu.framebuffer[i + 2]) << 16) |
				(u32(ppu.framebuffer[i + 3]) << 24)
			h = fnv1a_u64(h, u64(w))
		}
	}

	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037
	h = render_scene_frames(&g_ppu, .Vertical, false, h)
	if g_ppu.sprite0_hit_count != 3 || g_ppu.sprite_overflow_count == 0 {
		return 0xDEAD_0001
	}
	h = render_scene_frames(&g_ppu, .Horizontal, true, h)
	if g_ppu.sprite0_hit_count != 3 || g_ppu.sprite_overflow_count == 0 {
		return 0xDEAD_0002
	}
	return h
}
