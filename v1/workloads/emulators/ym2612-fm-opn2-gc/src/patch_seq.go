package main

type FmPatch struct {
	alg byte
	fb  byte
	ams byte
	pms byte
	pan byte
	dt  [4]byte
	mul [4]byte
	tl  [4]byte
	rs  [4]byte
	ar  [4]byte
	am  [4]byte
	d1r [4]byte
	d2r [4]byte
	sl  [4]byte
	rr  [4]byte
}

// 8 instruments covering all 8 YM2612 connection algorithms (ALG 0..7)
var patchBank = [8]FmPatch{
	// 0: ALG 0 Distortion Lead
	{alg: 0, fb: 6, ams: 1, pms: 3, pan: 0xC0,
		dt: [4]byte{3, 5, 2, 0}, mul: [4]byte{1, 2, 1, 1}, tl: [4]byte{28, 22, 18, 8},
		rs: [4]byte{1, 1, 1, 2}, ar: [4]byte{31, 29, 28, 31}, am: [4]byte{0, 1, 0, 0},
		d1r: [4]byte{10, 8, 9, 6}, d2r: [4]byte{4, 3, 4, 2}, sl: [4]byte{3, 4, 2, 1}, rr: [4]byte{6, 6, 7, 7}},
	// 1: ALG 1 Metallic Gong
	{alg: 1, fb: 5, ams: 0, pms: 1, pan: 0x80,
		dt: [4]byte{1, 7, 4, 0}, mul: [4]byte{3, 7, 1, 1}, tl: [4]byte{20, 24, 16, 6},
		rs: [4]byte{2, 2, 1, 1}, ar: [4]byte{31, 31, 30, 31}, am: [4]byte{0, 0, 1, 0},
		d1r: [4]byte{12, 14, 10, 8}, d2r: [4]byte{5, 6, 4, 3}, sl: [4]byte{4, 5, 3, 2}, rr: [4]byte{5, 5, 5, 6}},
	// 2: ALG 2 Slap FM Bass
	{alg: 2, fb: 7, ams: 0, pms: 0, pan: 0xC0,
		dt: [4]byte{2, 0, 6, 0}, mul: [4]byte{1, 4, 2, 1}, tl: [4]byte{18, 30, 22, 4},
		rs: [4]byte{2, 1, 2, 1}, ar: [4]byte{31, 31, 31, 31}, am: [4]byte{0, 0, 0, 0},
		d1r: [4]byte{14, 16, 12, 7}, d2r: [4]byte{6, 8, 5, 2}, sl: [4]byte{5, 6, 4, 1}, rr: [4]byte{8, 8, 8, 9}},
	// 3: ALG 3 Warm Pad
	{alg: 3, fb: 3, ams: 2, pms: 4, pan: 0x40,
		dt: [4]byte{1, 5, 3, 0}, mul: [4]byte{2, 1, 3, 1}, tl: [4]byte{32, 24, 28, 10},
		rs: [4]byte{0, 1, 0, 1}, ar: [4]byte{19, 21, 20, 22}, am: [4]byte{1, 0, 1, 1},
		d1r: [4]byte{5, 6, 7, 4}, d2r: [4]byte{2, 2, 3, 2}, sl: [4]byte{2, 2, 3, 1}, rr: [4]byte{4, 4, 5, 5}},
	// 4: ALG 4 Electric Piano
	{alg: 4, fb: 4, ams: 1, pms: 2, pan: 0xC0,
		dt: [4]byte{0, 3, 5, 0}, mul: [4]byte{1, 1, 14, 1}, tl: [4]byte{22, 10, 36, 8},
		rs: [4]byte{1, 1, 2, 1}, ar: [4]byte{31, 31, 31, 31}, am: [4]byte{0, 1, 0, 1},
		d1r: [4]byte{9, 7, 15, 8}, d2r: [4]byte{3, 2, 6, 3}, sl: [4]byte{3, 2, 5, 2}, rr: [4]byte{7, 7, 8, 7}},
	// 5: ALG 5 Brass Ensemble
	{alg: 5, fb: 5, ams: 1, pms: 3, pan: 0xC0,
		dt: [4]byte{2, 1, 6, 0}, mul: [4]byte{1, 1, 2, 1}, tl: [4]byte{24, 12, 14, 10},
		rs: [4]byte{1, 1, 1, 1}, ar: [4]byte{24, 26, 26, 27}, am: [4]byte{0, 1, 0, 1},
		d1r: [4]byte{6, 5, 6, 5}, d2r: [4]byte{2, 2, 2, 2}, sl: [4]byte{2, 1, 2, 1}, rr: [4]byte{6, 6, 6, 6}},
	// 6: ALG 6 Bright Organ
	{alg: 6, fb: 4, ams: 2, pms: 2, pan: 0x80,
		dt: [4]byte{0, 2, 4, 6}, mul: [4]byte{2, 1, 2, 4}, tl: [4]byte{20, 12, 16, 18},
		rs: [4]byte{1, 1, 1, 1}, ar: [4]byte{31, 31, 31, 31}, am: [4]byte{0, 1, 1, 0},
		d1r: [4]byte{8, 4, 5, 6}, d2r: [4]byte{3, 1, 2, 2}, sl: [4]byte{3, 1, 2, 2}, rr: [4]byte{8, 8, 8, 8}},
	// 7: ALG 7 Additive Chime
	{alg: 7, fb: 2, ams: 3, pms: 5, pan: 0x40,
		dt: [4]byte{1, 3, 5, 7}, mul: [4]byte{1, 2, 3, 5}, tl: [4]byte{14, 18, 22, 26},
		rs: [4]byte{1, 1, 2, 2}, ar: [4]byte{31, 31, 31, 31}, am: [4]byte{1, 1, 1, 1},
		d1r: [4]byte{7, 9, 11, 13}, d2r: [4]byte{2, 3, 4, 5}, sl: [4]byte{2, 3, 4, 5}, rr: [4]byte{7, 7, 7, 7}},
}

func loadPatch(y *YM2612, chIdx int, p *FmPatch) {
	port := uint32(0)
	chOff := uint32(chIdx)
	if chIdx >= 3 {
		port = 1
		chOff = uint32(chIdx - 3)
	}
	slotOffs := [4]uint32{0x00, 0x08, 0x04, 0x0C} // S1, S2, S3, S4
	for s := 0; s < 4; s++ {
		so := slotOffs[s] | chOff
		y.WritePort(port, 0x30|so, (uint32(p.dt[s])<<4)|uint32(p.mul[s]))
		y.WritePort(port, 0x40|so, uint32(p.tl[s]))
		y.WritePort(port, 0x50|so, (uint32(p.rs[s])<<6)|uint32(p.ar[s]))
		y.WritePort(port, 0x60|so, (uint32(p.am[s])<<7)|uint32(p.d1r[s]))
		y.WritePort(port, 0x70|so, uint32(p.d2r[s]))
		y.WritePort(port, 0x80|so, (uint32(p.sl[s])<<4)|uint32(p.rr[s]))
	}
	y.WritePort(port, 0xB0|chOff, (uint32(p.fb)<<3)|uint32(p.alg))
	y.WritePort(port, 0xB4|chOff, uint32(p.pan)|(uint32(p.ams)<<4)|uint32(p.pms))
}

func setNote(y *YM2612, chIdx int, block byte, fnum uint16) {
	port := uint32(0)
	chOff := uint32(chIdx)
	if chIdx >= 3 {
		port = 1
		chOff = uint32(chIdx - 3)
	}
	y.WritePort(port, 0xA4|chOff, (uint32(block)<<3)|uint32((fnum>>8)&7))
	y.WritePort(port, 0xA0|chOff, uint32(fnum&0xFF))
}

func keyControl(y *YM2612, chIdx int, mask byte) {
	chCode := uint32(chIdx)
	if chIdx >= 3 {
		chCode = uint32(4 + (chIdx - 3))
	}
	y.WritePort(0, 0x28, (uint32(mask)<<4)|chCode)
}
