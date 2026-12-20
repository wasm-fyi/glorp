package main

fnv1a64_u32 :: proc "contextless" (h: u64, v: u32) -> u64 {
	acc := h
	for s: u32 = 0; s < 32; s += 8 {
		acc ~= u64((v >> s) & 0xFF)
		acc *= 0x100000001b3
	}
	return acc
}

verify_known_encodings :: proc "contextless" () -> bool {
	// RET (x30) == 0xD65F03C0
	if enc_ret(REG_LR) != 0xD65F03C0 do return false
	// STP x29, x30, [sp, #-16]! == 0xA9BF7BFD
	if enc_stp_ldp(true, false, .PreIndex, REG_FP, REG_LR, REG_SP, -16) != 0xA9BF7BFD do return false
	// LDP x29, x30, [sp], #16 == 0xA8C17BFD
	if enc_stp_ldp(true, true, .PostIndex, REG_FP, REG_LR, REG_SP, 16) != 0xA8C17BFD do return false
	// MOV x29, sp -> ADD x29, sp, #0 == 0x910003FD
	if enc_add_imm(1, false, REG_FP, REG_SP, 0, false) != 0x910003FD do return false

	// Bitmask round-trip checks across 64-bit & 32-bit repeating patterns
	masks_64 := [?]u64{
		0x5555555555555555,
		0xAAAAAAAAAAAAAAAA,
		0x00FF00FF00FF00FF,
		0xFFFFFFFFFFFFF000,
		0x000000000000FFFF,
		0x8000000000000000,
		0x0F0F0F0F0F0F0F0F,
		0x0000FFFF0000FFFF,
		0x7FFFFFFFFFFFFFFE,
	}
	for m in masks_64 {
		bm := encode_bitmask(m, 64)
		if !bm.valid do return false
		dec, ok := decode_bitmask(bm.n, bm.immr, bm.imms, 64)
		if !ok || dec != m do return false
	}

	// Non-encodable patterns must be rejected
	if encode_bitmask(0, 64).valid do return false
	if encode_bitmask(~u64(0), 64).valid do return false
	if encode_bitmask(0x0001000000000003, 64).valid do return false // disjoint runs
	if encode_bitmask(0x123456789ABCDEF0, 64).valid do return false

	masks_32 := [?]u64{
		0x000000FF,
		0xFFFFF000,
		0x33333333,
		0x0F0F0F0F,
		0x00FF00FF,
	}
	for m in masks_32 {
		bm := encode_bitmask(m, 32)
		if !bm.valid do return false
		dec, ok := decode_bitmask(bm.n, bm.immr, bm.imms, 32)
		if !ok || dec != m do return false
	}

	return true
}

// Emits a realistic AArch64 function sequence with prologue, ADRP/ADD GOT/rodata loads,
// bitmask masking loops, conditional branches, BL calls, and epilogue, then links relocations.
assemble_program :: proc "contextless" (buf: ^Asm_Buffer, seed: u64) -> bool {
	base := u64(0x400000) + ((seed & 0xFF) << 12)
	asm_init(buf, base)

	sym_entry   := asm_alloc_sym(buf)
	sym_loop    := asm_alloc_sym(buf)
	sym_done    := asm_alloc_sym(buf)
	sym_helper  := asm_alloc_sym(buf)
	sym_rodata  := asm_alloc_sym(buf)
	sym_got_sym := asm_alloc_sym(buf)

	asm_define_extern(buf, sym_rodata, base + 0x12348)
	asm_define_extern(buf, sym_got_sym, base + 0x200890)

	// Function entry
	asm_bind_here(buf, sym_entry)
	asm_emit(buf, enc_stp_ldp(true, false, .PreIndex, REG_FP, REG_LR, REG_SP, -32))
	asm_emit(buf, enc_add_imm(1, false, REG_FP, REG_SP, 0, false))
	asm_emit(buf, enc_stp_ldp(true, false, .Offset, 19, 20, REG_SP, 16))

	// Load address of rodata via ADRP + ADD
	adrp_idx := asm_emit(buf, enc_adrp(19, 0))
	asm_add_reloc(buf, adrp_idx, sym_rodata, 0, .ADR_PREL_PG_HI21)
	add_lo_idx := asm_emit(buf, enc_add_imm(1, false, 19, 19, 0, false))
	asm_add_reloc(buf, add_lo_idx, sym_rodata, 0, .ADD_ABS_LO12_NC)

	// Load external table pointer via ADRP + ADD with non-zero addend
	adrp_got := asm_emit(buf, enc_adrp(20, 0))
	asm_add_reloc(buf, adrp_got, sym_got_sym, 128, .ADR_PREL_PG_HI21)
	add_got := asm_emit(buf, enc_add_imm(1, false, 20, 20, 0, false))
	asm_add_reloc(buf, add_got, sym_got_sym, 128, .ADD_ABS_LO12_NC)

	// Mask & initialize loop counter
	mask_insn, ok1 := enc_logical_imm(1, .AND, 1, 0, 0x00FF00FF00FF00FF)
	if !ok1 do return false
	asm_emit(buf, mask_insn)

	cbz_idx := asm_emit(buf, enc_cbz(1, false, 1, 0))
	asm_add_reloc(buf, cbz_idx, sym_done, 0, .CONDBR19)

	asm_emit(buf, enc_movz(1, 2, 0, 0))

	// Loop body
	asm_bind_here(buf, sym_loop)
	asm_emit(buf, enc_ldr_str_uoff(true, true, 3, 19, 8))
	eor_insn, ok2 := enc_logical_imm(1, .EOR, 3, 3, 0x5555555555555555)
	if !ok2 do return false
	asm_emit(buf, eor_insn)
	asm_emit(buf, enc_add_reg(1, false, 2, 2, 3, .LSL, 3))

	bl_idx := asm_emit(buf, enc_bl(0))
	asm_add_reloc(buf, bl_idx, sym_helper, 0, .CALL26)

	asm_emit(buf, enc_sub_imm(1, true, 1, 1, 1, false))
	bne_idx := asm_emit(buf, enc_b_cond(.NE, 0))
	asm_add_reloc(buf, bne_idx, sym_loop, 0, .CONDBR19)

	// Epilogue
	asm_bind_here(buf, sym_done)
	asm_emit(buf, enc_movz(1, 0, u32(seed & 0xFFFF), 0))
	asm_emit(buf, enc_movk(1, 0, u32((seed >> 16) & 0xFFFF), 1))
	asm_emit(buf, enc_add_reg(1, false, 0, 0, 2, .LSR, 1))
	asm_emit(buf, enc_ldp_epilogue_helper())
	asm_emit(buf, enc_stp_ldp(true, true, .PostIndex, REG_FP, REG_LR, REG_SP, 32))
	asm_emit(buf, enc_ret(REG_LR))

	// Helper leaf function
	asm_bind_here(buf, sym_helper)
	tst_insn, ok3 := enc_logical_imm(1, .ANDS, REG_XZR, 0, 0xFFFFFFFFFFFFF000)
	if !ok3 do return false
	asm_emit(buf, tst_insn)
	asm_emit(buf, enc_add_imm(1, false, 0, 0, 17, false))
	asm_emit(buf, enc_ret(REG_LR))

	return asm_link_relocs(buf)
}

enc_ldp_epilogue_helper :: proc "contextless" () -> u32 {
	return enc_stp_ldp(true, true, .Offset, 19, 20, REG_SP, 16)
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_known_encodings() do return 0

	checksum: u64 = 0xcbf29ce484222325
	buf: Asm_Buffer

	// Assemble 24 parameterized programs and hash all emitted instructions
	for r: u64 = 0; r < 24; r += 1 {
		seed := 0x9e3779b97f4a7c15 * (r + 1)
		if !assemble_program(&buf, seed) do return 0
		for i: u32 = 0; i < buf.count; i += 1 {
			checksum = fnv1a64_u32(checksum, buf.code[i])
		}
	}

	// Exhaustive bitmask encoder/decoder sweep across element sizes & rotations
	sizes := [6]u32{2, 4, 8, 16, 32, 64}
	for s in sizes {
		for ones: u32 = 1; ones < s; ones += 1 {
			if s > 16 && ones > 8 && ones < s - 4 && (ones & 3) != 1 do continue
			elem_mask := s == 64 ? ~u64(0) : ((u64(1) << s) - 1)
			base_elem := ones == 64 ? ~u64(0) : ((u64(1) << ones) - 1)
			for rot: u32 = 0; rot < s; rot += (s > 16 ? 7 : 1) {
				elem := rotr_size(base_elem, rot, s) & elem_mask
				pattern: u64 = 0
				for sh: u32 = 0; sh < 64; sh += s {
					pattern |= elem << sh
				}
				bm := encode_bitmask(pattern, 64)
				if !bm.valid do return 0
				dec, ok := decode_bitmask(bm.n, bm.immr, bm.imms, 64)
				if !ok || dec != pattern do return 0
				packed := (bm.n << 12) | (bm.immr << 6) | bm.imms
				checksum = fnv1a64_u32(checksum, packed)
			}
		}
	}

	return checksum
}
