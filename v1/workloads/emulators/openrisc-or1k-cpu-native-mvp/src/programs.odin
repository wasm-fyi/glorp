package main

Or1kAsm :: struct {
	mem:    ^MemBus,
	base:   u32,
	len:    u32,
	labels: [32]u32,
	fix_w:  [64]u32,
	fix_l:  [64]u8,
	nfix:   u32,
}

asm_emit :: proc "contextless" (a: ^Or1kAsm, w: u32) {
	mem_w32(a.mem, a.base + a.len * 4, w)
	a.len += 1
}

asm_mark :: proc "contextless" (a: ^Or1kAsm, lbl: u8) {
	a.labels[lbl] = a.len
}

asm_resolve :: proc "contextless" (a: ^Or1kAsm) {
	for i: u32 = 0; i < a.nfix; i += 1 {
		widx := a.fix_w[i]
		lbl := a.fix_l[i]
		addr := a.base + widx * 4
		w, _ := mem_r32(a.mem, addr)
		off := i32(a.labels[lbl]) - i32(widx)
		w |= u32(off) & 0x03FFFFFF
		mem_w32(a.mem, addr, w)
	}
}

enc_imm :: proc "contextless" (op: u32, rd: u32, ra: u32, imm: u32) -> u32 {
	return (op << 26) | ((rd & 31) << 21) | ((ra & 31) << 16) | (imm & 0xFFFF)
}

enc_store :: proc "contextless" (op: u32, ra: u32, rb: u32, imm: u32) -> u32 {
	hi := (imm >> 11) & 0x1F
	lo := imm & 0x7FF
	return (op << 26) | (hi << 21) | ((ra & 31) << 16) | ((rb & 31) << 11) | lo
}

enc_alu :: proc "contextless" (rd: u32, ra: u32, rb: u32, op_hi: u32, sub: u32, op_lo: u32) -> u32 {
	return (0x38 << 26) | ((rd & 31) << 21) | ((ra & 31) << 16) | ((rb & 31) << 11) | ((op_hi & 3) << 8) | ((sub & 3) << 6) | (op_lo & 0xF)
}

or_movhi :: proc "contextless" (a: ^Or1kAsm, rd: u32, imm16: u32) { asm_emit(a, enc_imm(0x06, rd, 0, imm16)) }
or_ori   :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32, imm16: u32) { asm_emit(a, enc_imm(0x2A, rd, ra, imm16)) }
or_addi  :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32, imm16: i32) { asm_emit(a, enc_imm(0x27, rd, ra, u32(imm16))) }
or_andi  :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32, imm16: u32) { asm_emit(a, enc_imm(0x29, rd, ra, imm16)) }
or_li    :: proc "contextless" (a: ^Or1kAsm, rd: u32, val: u32) {
	hi := val >> 16
	lo := val & 0xFFFF
	if hi == 0 {
		or_ori(a, rd, 0, lo)
	} else {
		or_movhi(a, rd, hi)
		if lo != 0 { or_ori(a, rd, rd, lo) }
	}
}
or_nop   :: proc "contextless" (a: ^Or1kAsm, k: u32 = 0) { asm_emit(a, (0x05 << 26) | (k & 0xFFFF)) }
or_sys   :: proc "contextless" (a: ^Or1kAsm) { asm_emit(a, 0x08 << 26) }
or_rfe   :: proc "contextless" (a: ^Or1kAsm) { asm_emit(a, 0x09 << 26) }
or_mfspr :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32, imm: u32) { asm_emit(a, enc_imm(0x2D, rd, ra, imm)) }
or_mtspr :: proc "contextless" (a: ^Or1kAsm, ra: u32, rb: u32, imm: u32) { asm_emit(a, enc_store(0x30, ra, rb, imm)) }
or_lwz   :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32, imm: i32) { asm_emit(a, enc_imm(0x21, rd, ra, u32(imm))) }
or_lbs   :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32, imm: i32) { asm_emit(a, enc_imm(0x24, rd, ra, u32(imm))) }
or_sw    :: proc "contextless" (a: ^Or1kAsm, ra: u32, rb: u32, imm: i32) { asm_emit(a, enc_store(0x35, ra, rb, u32(imm))) }
or_sb    :: proc "contextless" (a: ^Or1kAsm, ra: u32, rb: u32, imm: i32) { asm_emit(a, enc_store(0x36, ra, rb, u32(imm))) }
or_add   :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32, rb: u32) { asm_emit(a, enc_alu(rd, ra, rb, 0, 0, 0)) }
or_sub   :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32, rb: u32) { asm_emit(a, enc_alu(rd, ra, rb, 0, 0, 2)) }
or_cmov  :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32, rb: u32) { asm_emit(a, enc_alu(rd, ra, rb, 0, 0, 0xE)) }
or_ff1   :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32) { asm_emit(a, enc_alu(rd, ra, 0, 0, 0, 0xF)) }
or_fl1   :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32) { asm_emit(a, enc_alu(rd, ra, 0, 1, 0, 0xF)) }
or_extbs :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32) { asm_emit(a, enc_alu(rd, ra, 0, 0, 1, 0xC)) }
or_slli  :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32, sh: u32) { asm_emit(a, enc_imm(0x2E, rd, ra, sh & 31)) }
or_srli  :: proc "contextless" (a: ^Or1kAsm, rd: u32, ra: u32, sh: u32) { asm_emit(a, enc_imm(0x2E, rd, ra, (1 << 6) | (sh & 31))) }
or_mac   :: proc "contextless" (a: ^Or1kAsm, ra: u32, rb: u32) { asm_emit(a, (0x31 << 26) | (ra << 16) | (rb << 11) | 1) }
or_msb   :: proc "contextless" (a: ^Or1kAsm, ra: u32, rb: u32) { asm_emit(a, (0x31 << 26) | (ra << 16) | (rb << 11) | 2) }
or_macrc :: proc "contextless" (a: ^Or1kAsm, rd: u32) { asm_emit(a, (0x06 << 26) | (rd << 21) | (1 << 16)) }
or_sf    :: proc "contextless" (a: ^Or1kAsm, sf_op: u32, ra: u32, rb: u32) { asm_emit(a, (0x39 << 26) | ((sf_op & 31) << 21) | (ra << 16) | (rb << 11)) }
or_sfi   :: proc "contextless" (a: ^Or1kAsm, sf_op: u32, ra: u32, imm: i32) { asm_emit(a, (0x2F << 26) | ((sf_op & 31) << 21) | (ra << 16) | (u32(imm) & 0xFFFF)) }

or_branch :: proc "contextless" (a: ^Or1kAsm, op: u32, lbl: u8) {
	a.fix_w[a.nfix] = a.len
	a.fix_l[a.nfix] = lbl
	a.nfix += 1
	asm_emit(a, op << 26)
}

load_or1k_vectors_and_program :: proc "contextless" (c: ^Or1kCpu) {
	// Stats struct at 0x010000: [0]=tt_irqs, [4]=align_faults, [8]=syscalls, [12]=last_eear, [16]=mac_lo, [20]=mac_hi, [24]=bsearch_sum
	// 1) Tick Timer Exception Vector at 0x0500: clear TTMR_IP, increment [0x010000+0], l.rfe
	{
		a := Or1kAsm{mem = &c.mem, base = VEC_TICK_TIMER}
		or_li(&a, 20, 0x010000)
		or_lwz(&a, 21, 20, 0)
		or_addi(&a, 21, 21, 1)
		or_sw(&a, 20, 21, 0)
		// Clear TTMR.IP (bit 28)
		or_mfspr(&a, 21, 0, SPR_TTMR)
		or_li(&a, 22, ~TTMR_IP)
		or_alu := enc_alu(21, 21, 22, 0, 0, 3) // l.and
		asm_emit(&a, or_alu)
		or_mtspr(&a, 0, 21, SPR_TTMR)
		or_rfe(&a)
	}
	// 2) Alignment Exception Vector at 0x0600: capture EEAR0 -> [0x010000+12], inc [0x010000+4], EPCR0 += 4, l.rfe
	{
		a := Or1kAsm{mem = &c.mem, base = VEC_ALIGNMENT}
		or_li(&a, 20, 0x010000)
		or_lwz(&a, 21, 20, 4)
		or_addi(&a, 21, 21, 1)
		or_sw(&a, 20, 21, 4)
		or_mfspr(&a, 21, 0, SPR_EEAR0)
		or_sw(&a, 20, 21, 12)
		or_mfspr(&a, 21, 0, SPR_EPCR0)
		or_addi(&a, 21, 21, 4)
		or_mtspr(&a, 0, 21, SPR_EPCR0)
		or_rfe(&a)
	}
	// 3) Syscall Vector at 0x0C00: inc [0x010000+8], l.rfe
	{
		a := Or1kAsm{mem = &c.mem, base = VEC_SYSCALL}
		or_li(&a, 20, 0x010000)
		or_lwz(&a, 21, 20, 8)
		or_addi(&a, 21, 21, 1)
		or_sw(&a, 20, 21, 8)
		or_rfe(&a)
	}

	// Seed FIR taps (16 x i32 at 0x011000) & signal samples (256 x i32 at 0x012000)
	rng: u32 = 0xCAFE55AA
	for i: u32 = 0; i < 16; i += 1 {
		mem_w32(&c.mem, 0x011000 + i * 4, u32(i32(i * 19) - 140))
	}
	for i: u32 = 0; i < 256; i += 1 {
		rng ~= rng << 13
		rng ~= rng >> 17
		rng ~= rng << 5
		mem_w32(&c.mem, 0x012000 + i * 4, u32(i32(rng & 0xFFF) - 2048))
	}
	// Seed sorted array of 64 values at 0x013000 for branchless l.cmov binary search
	for i: u32 = 0; i < 64; i += 1 {
		mem_w32(&c.mem, 0x013000 + i * 4, i * 17 + 5)
	}

	// Main OR1K program at 0x001000
	a := Or1kAsm{mem = &c.mem, base = 0x001000}

	// Program Tick Timer: auto-restart (M=1 << 30) | IE (1 << 29) | period = 60
	or_li(&a, 3, (1 << 30) | TTMR_IE | 60)
	or_mtspr(&a, 0, 3, SPR_TTMR)
	// Enable TEE (Tick Timer Exception Enable) in SR
	or_mfspr(&a, 3, 0, SPR_SR)
	or_ori(&a, 3, 3, SR_TEE)
	or_mtspr(&a, 0, 3, SPR_SR)

	// Trigger l.sys and an unaligned l.lwz (at 0x011002) to test SPR exception vectors
	or_sys(&a)
	or_li(&a, 3, 0x011002)
	or_lwz(&a, 4, 3, 0) // traps to VEC_ALIGNMENT with EEAR0 = 0x011002!

	// Part A: 16-tap FIR filter over 128 output samples using l.mac / l.msb / l.macrc -> output at 0x014000
	or_li(&a, 10, 0x011000) // taps
	or_li(&a, 11, 0x012000) // signal
	or_li(&a, 12, 0x014000) // output
	or_ori(&a, 13, 0, 0)    // n = 0
	or_ori(&a, 14, 0, 128)  // N = 128

	asm_mark(&a, 1) // outer loop
	or_macrc(&a, 0) // clear MAC accumulator (discard into r0)
	or_ori(&a, 15, 0, 0) // k = 0
	or_ori(&a, 16, 0, 16) // K = 16

	asm_mark(&a, 2) // inner MAC loop
	or_slli(&a, 17, 15, 2)
	or_add(&a, 18, 10, 17)
	or_lwz(&a, 5, 18, 0) // tap[k]
	or_add(&a, 18, 13, 15)
	or_slli(&a, 18, 18, 2)
	or_add(&a, 18, 11, 18)
	or_lwz(&a, 6, 18, 0) // x[n + k]
	or_mac(&a, 5, 6)
	or_addi(&a, 15, 15, 1)
	or_sf(&a, 0x4, 15, 16) // l.sfltu k, 16
	or_branch(&a, 0x04, 2) // l.bf inner
	or_nop(&a)

	// Subtract slight bias using l.msb, save MACHI/MACLO, then l.macrc -> store to out[n]
	or_ori(&a, 5, 0, 3)
	or_msb(&a, 5, 5)
	or_mfspr(&a, 7, 0, SPR_MACHI)
	or_macrc(&a, 6) // read MACLO and clear
	or_slli(&a, 17, 13, 2)
	or_add(&a, 18, 12, 17)
	or_sw(&a, 18, 6, 0)

	or_addi(&a, 13, 13, 1)
	or_sf(&a, 0x4, 13, 14) // n < 128
	or_branch(&a, 0x04, 1)
	or_nop(&a)

	// Save last MACHI & MACLO snapshot
	or_li(&a, 20, 0x010000)
	or_sw(&a, 20, 6, 16)
	or_sw(&a, 20, 7, 20)

	// Part B: Branchless binary search with l.cmov + l.ff1 / l.fl1 / l.extbs across 32 queries
	or_li(&a, 10, 0x013000)
	or_ori(&a, 11, 0, 0) // acc = 0
	or_ori(&a, 12, 0, 0) // q = 0
	or_ori(&a, 13, 0, 32)

	asm_mark(&a, 3)
	// target = ((q * 2) % 64) * 17 + 5
	or_slli(&a, 14, 12, 1)
	or_andi(&a, 14, 14, 63)
	or_addi(&a, 15, 0, 17)
	asm_emit(&a, enc_alu(14, 14, 15, 3, 1, 0x6)) // wait: use l.muli instead of enc_alu mul!
	asm_emit(&a, enc_imm(0x2C, 14, 14, 17)) // l.muli? Wait: undo previous word!
	a.len -= 2
	// Clean l.muli r14, r12, 17:
	or_slli(&a, 14, 12, 1)
	or_andi(&a, 14, 14, 63)
	asm_emit(&a, enc_imm(0x2C, 14, 14, 17))
	or_addi(&a, 14, 14, 5) // target value

	or_ori(&a, 4, 0, 0)  // lo = 0
	or_ori(&a, 5, 0, 63) // hi = 63
	or_ori(&a, 6, 0, 0)  // iter = 0
	or_ori(&a, 7, 0, 6)  // 6 steps for 64 elems

	asm_mark(&a, 4)
	or_add(&a, 8, 4, 5)
	or_srli(&a, 8, 8, 1) // mid = (lo + hi) >> 1
	or_slli(&a, 15, 8, 2)
	or_add(&a, 15, 10, 15)
	or_lwz(&a, 16, 15, 0) // arr[mid]
	or_sf(&a, 0x4, 16, 14) // arr[mid] < target ?
	or_addi(&a, 17, 8, 1)
	or_cmov(&a, 4, 17, 4) // lo = flag ? mid+1 : lo
	or_sf(&a, 0x2, 16, 14) // arr[mid] > target ?
	or_addi(&a, 17, 8, -1)
	or_cmov(&a, 5, 17, 5) // hi = flag ? mid-1 : hi
	or_addi(&a, 6, 6, 1)
	or_sf(&a, 0x4, 6, 7)
	or_branch(&a, 0x04, 4)
	or_nop(&a)

	// Mix found index + l.ff1 + l.fl1 + l.extbs into r11
	or_ff1(&a, 17, 14)
	or_fl1(&a, 18, 14)
	or_extbs(&a, 19, 14)
	or_add(&a, 11, 11, 4)
	or_add(&a, 11, 11, 17)
	or_add(&a, 11, 11, 18)
	or_add(&a, 11, 11, 19)

	or_addi(&a, 12, 12, 1)
	or_sf(&a, 0x4, 12, 13)
	or_branch(&a, 0x04, 3)
	or_nop(&a)

	or_li(&a, 20, 0x010000)
	or_sw(&a, 20, 11, 24)

	// Disable timer before halt
	or_mtspr(&a, 0, 0, SPR_TTMR)
	or_nop(&a, 1) // halt

	asm_resolve(&a)
}
