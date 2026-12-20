package main

// AArch64 condition codes (cond field in B.cond / CSEL / CSINC)
Cond :: enum u32 {
	EQ = 0x0,
	NE = 0x1,
	CS = 0x2,
	CC = 0x3,
	MI = 0x4,
	PL = 0x5,
	VS = 0x6,
	VC = 0x7,
	HI = 0x8,
	LS = 0x9,
	GE = 0xA,
	LT = 0xB,
	GT = 0xC,
	LE = 0xD,
	AL = 0xE,
}

Pair_Mode :: enum u32 {
	Offset    = 0x2, // [Xn, #imm]
	PreIndex  = 0x3, // [Xn, #imm]!
	PostIndex = 0x1, // [Xn], #imm
}

Logical_Op :: enum u32 {
	AND  = 0x0,
	ORR  = 0x1,
	EOR  = 0x2,
	ANDS = 0x3,
}

Shift_Type :: enum u32 {
	LSL = 0,
	LSR = 1,
	ASR = 2,
	ROR = 3,
}

REG_SP  :: u32(31)
REG_XZR :: u32(31)
REG_FP  :: u32(29)
REG_LR  :: u32(30)

enc_movz :: proc "contextless" (sf: u32, rd: u32, imm16: u32, hw: u32) -> u32 {
	return ((sf & 1) << 31) | (0b10 << 29) | (0b100101 << 23) | ((hw & 3) << 21) | ((imm16 & 0xFFFF) << 5) | (rd & 31)
}

enc_movk :: proc "contextless" (sf: u32, rd: u32, imm16: u32, hw: u32) -> u32 {
	return ((sf & 1) << 31) | (0b11 << 29) | (0b100101 << 23) | ((hw & 3) << 21) | ((imm16 & 0xFFFF) << 5) | (rd & 31)
}

enc_movn :: proc "contextless" (sf: u32, rd: u32, imm16: u32, hw: u32) -> u32 {
	return ((sf & 1) << 31) | (0b00 << 29) | (0b100101 << 23) | ((hw & 3) << 21) | ((imm16 & 0xFFFF) << 5) | (rd & 31)
}

enc_add_imm :: proc "contextless" (sf: u32, set_flags: bool, rd: u32, rn: u32, imm12: u32, sh12: bool) -> u32 {
	s_bit: u32 = set_flags ? 1 : 0
	sh: u32 = sh12 ? 1 : 0
	return ((sf & 1) << 31) | (0 << 30) | (s_bit << 29) | (0b100010 << 23) | (sh << 22) | ((imm12 & 0xFFF) << 10) | ((rn & 31) << 5) | (rd & 31)
}

enc_sub_imm :: proc "contextless" (sf: u32, set_flags: bool, rd: u32, rn: u32, imm12: u32, sh12: bool) -> u32 {
	s_bit: u32 = set_flags ? 1 : 0
	sh: u32 = sh12 ? 1 : 0
	return ((sf & 1) << 31) | (1 << 30) | (s_bit << 29) | (0b100010 << 23) | (sh << 22) | ((imm12 & 0xFFF) << 10) | ((rn & 31) << 5) | (rd & 31)
}

enc_add_reg :: proc "contextless" (sf: u32, set_flags: bool, rd: u32, rn: u32, rm: u32, shift: Shift_Type, amount: u32) -> u32 {
	s_bit: u32 = set_flags ? 1 : 0
	return ((sf & 1) << 31) | (0 << 30) | (s_bit << 29) | (0b01011 << 24) | ((u32(shift) & 3) << 22) | (0 << 21) | ((rm & 31) << 16) | ((amount & 0x3F) << 10) | ((rn & 31) << 5) | (rd & 31)
}

enc_sub_reg :: proc "contextless" (sf: u32, set_flags: bool, rd: u32, rn: u32, rm: u32, shift: Shift_Type, amount: u32) -> u32 {
	s_bit: u32 = set_flags ? 1 : 0
	return ((sf & 1) << 31) | (1 << 30) | (s_bit << 29) | (0b01011 << 24) | ((u32(shift) & 3) << 22) | (0 << 21) | ((rm & 31) << 16) | ((amount & 0x3F) << 10) | ((rn & 31) << 5) | (rd & 31)
}

enc_logical_imm :: proc "contextless" (sf: u32, op: Logical_Op, rd: u32, rn: u32, imm: u64) -> (u32, bool) {
	reg_size: u32 = sf == 1 ? 64 : 32
	bm := encode_bitmask(imm, reg_size)
	if !bm.valid do return 0, false
	insn := ((sf & 1) << 31) | ((u32(op) & 3) << 29) | (0b100100 << 23) | (bm.n << 22) | (bm.immr << 16) | (bm.imms << 10) | ((rn & 31) << 5) | (rd & 31)
	return insn, true
}

enc_logical_reg :: proc "contextless" (sf: u32, op: Logical_Op, invert_rm: bool, rd: u32, rn: u32, rm: u32, shift: Shift_Type, amount: u32) -> u32 {
	n_bit: u32 = invert_rm ? 1 : 0
	return ((sf & 1) << 31) | ((u32(op) & 3) << 29) | (0b01010 << 24) | ((u32(shift) & 3) << 22) | (n_bit << 21) | ((rm & 31) << 16) | ((amount & 0x3F) << 10) | ((rn & 31) << 5) | (rd & 31)
}

// 64-bit / 32-bit unsigned offset LDR / STR (size=3 for 64-bit, size=2 for 32-bit)
enc_ldr_str_uoff :: proc "contextless" (is_64: bool, is_load: bool, rt: u32, rn: u32, byte_offset: u32) -> u32 {
	size: u32 = is_64 ? 3 : 2
	opc: u32 = is_load ? 1 : 0
	imm12 := (byte_offset >> size) & 0xFFF
	return (size << 30) | (0b111 << 27) | (0 << 26) | (0b01 << 24) | (opc << 22) | (imm12 << 10) | ((rn & 31) << 5) | (rt & 31)
}

// STP / LDP for 64-bit (opc=10) or 32-bit (opc=00) registers
enc_stp_ldp :: proc "contextless" (is_64: bool, is_load: bool, mode: Pair_Mode, rt: u32, rt2: u32, rn: u32, byte_offset: i32) -> u32 {
	opc: u32 = is_64 ? 0b10 : 0b00
	shift: u32 = is_64 ? 3 : 2
	imm7 := u32(byte_offset >> shift) & 0x7F
	l_bit: u32 = is_load ? 1 : 0
	return (opc << 30) | (0b101 << 27) | (0 << 26) | ((u32(mode) & 3) << 23) | (l_bit << 22) | (imm7 << 15) | ((rt2 & 31) << 10) | ((rn & 31) << 5) | (rt & 31)
}

enc_b :: proc "contextless" (imm26: i32) -> u32 {
	return (0b000101 << 26) | (u32(imm26) & 0x03FFFFFF)
}

enc_bl :: proc "contextless" (imm26: i32) -> u32 {
	return (0b100101 << 26) | (u32(imm26) & 0x03FFFFFF)
}

enc_b_cond :: proc "contextless" (cond: Cond, imm19: i32) -> u32 {
	return (0b01010100 << 24) | ((u32(imm19) & 0x7FFFF) << 5) | (0 << 4) | (u32(cond) & 0xF)
}

enc_cbz :: proc "contextless" (sf: u32, is_nz: bool, rt: u32, imm19: i32) -> u32 {
	op: u32 = is_nz ? 1 : 0
	return ((sf & 1) << 31) | (0b011010 << 25) | (op << 24) | ((u32(imm19) & 0x7FFFF) << 5) | (rt & 31)
}

enc_ret :: proc "contextless" (rn: u32 = REG_LR) -> u32 {
	return (0b1101011 << 25) | (0b0010 << 21) | (0b11111 << 16) | (0b000000 << 10) | ((rn & 31) << 5) | 0
}

enc_adrp :: proc "contextless" (rd: u32, page_delta: i32) -> u32 {
	u := u32(page_delta)
	immlo := u & 0x3
	immhi := (u >> 2) & 0x7FFFF
	return (1 << 31) | (immlo << 29) | (0b10000 << 24) | (immhi << 5) | (rd & 31)
}

enc_adr :: proc "contextless" (rd: u32, byte_delta: i32) -> u32 {
	u := u32(byte_delta)
	immlo := u & 0x3
	immhi := (u >> 2) & 0x7FFFF
	return (0 << 31) | (immlo << 29) | (0b10000 << 24) | (immhi << 5) | (rd & 31)
}
