package main

populate_chr_tiles :: proc "contextless" (ppu: ^Ppu2C02) {
	// Tile 0: transparent; Tile 1: solid HUD bar; Tile 2: brick pattern;
	// Tile 3: checkerboard; Tile 4: Sprite-0 coin/bar; Tile 5: Hero 8x8; Tile 6..7: 8x16 enemy
	for row in 0 ..< 8 {
		// Tile 1 ($0010): solid color 3
		ppu.chr_rom[0x0010 + row] = 0xFF
		ppu.chr_rom[0x0018 + row] = 0xFF

		// Tile 2 ($0020): brick texture
		ppu.chr_rom[0x0020 + row] = 0x00 if (row == 3 || row == 7) else 0x7E
		ppu.chr_rom[0x0028 + row] = 0xFF if (row == 3 || row == 7) else 0x81

		// Tile 3 ($0030): diagonal / checkerboard
		p := u8(0xAA) if (row & 1) == 0 else u8(0x55)
		ppu.chr_rom[0x0030 + row] = p
		ppu.chr_rom[0x0038 + row] = p ~ 0xFF

		// Tile 4 ($1040, sprite table): solid bar for Sprite-0 hit
		ppu.chr_rom[0x1040 + row] = 0xFF
		ppu.chr_rom[0x1048 + row] = 0x00

		// Tile 5 ($1050): asymmetric hero sprite (tests H/V flip)
		ppu.chr_rom[0x1050 + row] = u8(0x18 + row * 7)
		ppu.chr_rom[0x1058 + row] = u8(0x3C ~ (row * 11))

		// Tile 6 & 7 ($1060..$107F): 8x16 tall sprite pair
		ppu.chr_rom[0x1060 + row] = u8(0x7E - row * 4)
		ppu.chr_rom[0x1068 + row] = u8(0x3C)
		ppu.chr_rom[0x1070 + row] = u8(0xC3)
		ppu.chr_rom[0x1078 + row] = u8(0x66 + row)
	}
}

setup_palettes :: proc "contextless" (ppu: ^Ppu2C02) {
	pal := [32]u8{
		0x0F, 0x01, 0x11, 0x30, // BG 0
		0x0F, 0x06, 0x16, 0x26, // BG 1
		0x0F, 0x0A, 0x1A, 0x2A, // BG 2
		0x0F, 0x02, 0x21, 0x31, // BG 3
		0x0F, 0x16, 0x27, 0x37, // SP 0
		0x0F, 0x12, 0x22, 0x32, // SP 1
		0x0F, 0x1A, 0x2A, 0x3A, // SP 2
		0x0F, 0x00, 0x10, 0x30, // SP 3
	}
	ppu_write_reg(ppu, 6, 0x3F)
	ppu_write_reg(ppu, 6, 0x00)
	for i in 0 ..< 32 {
		ppu_write_reg(ppu, 7, pal[i])
	}
}

setup_nametables :: proc "contextless" (ppu: ^Ppu2C02) {
	// Fill NT0 ($2000) and NT1 ($2400) via PPUDATA ($2006/$2007)
	ppu_write_reg(ppu, 6, 0x20)
	ppu_write_reg(ppu, 6, 0x00)
	for row in 0 ..< 30 {
		for col in 0 ..< 32 {
			tile: u8 = 0
			if row == 3 {
				tile = 1 // Solid HUD separator bar at scanlines 24..31
			} else if row > 3 && ((row + col) & 3) == 0 {
				tile = 2
			} else if row > 3 && ((row ~ col) & 1) == 1 {
				tile = 3
			}
			ppu_write_reg(ppu, 7, tile)
		}
	}
	// Attributes for NT0
	for i in 0 ..< 64 {
		ppu_write_reg(ppu, 7, u8((i * 29 + 7) & 0xFF))
	}

	// Second nametable ($2400 for Vertical, $2800 for Horizontal)
	base_hi: u8 = 0x24 if ppu.mirror == .Vertical else 0x28
	ppu_write_reg(ppu, 6, base_hi)
	ppu_write_reg(ppu, 6, 0x00)
	for row in 0 ..< 30 {
		for col in 0 ..< 32 {
			tile: u8 = 2 if ((row + col) & 1) == 0 else 3
			ppu_write_reg(ppu, 7, tile)
		}
	}
	for i in 0 ..< 64 {
		ppu_write_reg(ppu, 7, u8((i * 53 + 11) & 0xFF))
	}
}

setup_oam :: proc "contextless" (ppu: ^Ppu2C02, frame: int, use_8x16: bool) {
	// Sprite 0: positioned at Y=28, X=40 over the solid HUD bar (row 3 -> Y=24..31) -> triggers Sprite-0 Hit!
	// In 8x16 mode, bit 0 selects pattern table $1000 so tile 0x05 maps to $1040.
	ppu_write_reg(ppu, 3, 0)
	ppu_write_reg(ppu, 4, 28)   // Y
	ppu_write_reg(ppu, 4, 0x05 if use_8x16 else 0x04) // Tile 4 in $1000
	ppu_write_reg(ppu, 4, 0x00) // Attr
	ppu_write_reg(ppu, 4, 40)   // X

	// Place 11 sprites on scanline ~120 to trigger 8-sprite-per-line overflow!
	for i in 1 ..< 12 {
		ppu_write_reg(ppu, 4, 118)
		ppu_write_reg(ppu, 4, 0x05)
		attr := u8((i & 3) | ((i & 1) << 6) | ((i & 2) << 4)) // mix H-flip & priority
		ppu_write_reg(ppu, 4, attr)
		ppu_write_reg(ppu, 4, u8((16 + i * 19 + frame * 5) & 0xFF))
	}

	// Scatter additional sprites with V-flip & behind-background priority
	for i in 12 ..< 24 {
		ppu_write_reg(ppu, 4, u8(60 + (i - 12) * 12))
		ppu_write_reg(ppu, 4, u8(0x05 if (i & 1) == 0 else 0x06))
		attr := u8((i & 3) | 0x20 | (0x80 if (i & 1) != 0 else 0x00))
		ppu_write_reg(ppu, 4, attr)
		ppu_write_reg(ppu, 4, u8((i * 23 + frame * 7) & 0xFF))
	}
}
