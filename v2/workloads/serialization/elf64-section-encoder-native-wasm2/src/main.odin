package main

g_builder: Elf64_Builder

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

fnv1a64_bytes :: proc "contextless" (h_in: u64, data: []u8) -> u64 {
	h := h_in
	for i := 0; i < len(data); i += 1 {
		h ~= u64(data[i])
		h *= 1099511628211
	}
	return h
}

verify_strtab_dedup_kat :: proc "contextless" () -> bool {
	b := &g_builder
	builder_reset(b, EM_X86_64)

	off_a, ok1 := strtab_intern(&b.strtab, "glorp_dispatch")
	off_b, ok2 := strtab_intern(&b.strtab, "glorp_helper")
	off_c, ok3 := strtab_intern(&b.strtab, "glorp_dispatch")
	if !ok1 || !ok2 || !ok3 {
		return false
	}
	// Deduplicated pool must return identical offset for identical string
	if off_a != off_c || off_a == off_b || off_a != 1 {
		return false
	}
	return true
}

build_object_round :: proc "contextless" (round: int, rng: ^u64) -> bool {
	b := &g_builder
	is_arm64 := (round & 1) == 1
	machine := u16(EM_AARCH64 if is_arm64 else EM_X86_64)
	builder_reset(b, machine)

	// Mandatory FILE and SECTION local symbols
	_, ok := builder_add_sym(b, "module_unit.c", STB_LOCAL, STT_FILE, STV_DEFAULT, SHN_ABS, 0, 0)
	if !ok do return false
	sym_sec_text, ok1 := builder_add_sym(b, "", STB_LOCAL, STT_SECTION, STV_DEFAULT, SEC_TEXT, 0, 0)
	sym_sec_rodata, ok2 := builder_add_sym(b, "", STB_LOCAL, STT_SECTION, STV_DEFAULT, SEC_RODATA, 0, 0)
	sym_sec_data, ok3 := builder_add_sym(b, "", STB_LOCAL, STT_SECTION, STV_DEFAULT, SEC_DATA, 0, 0)
	if !ok1 || !ok2 || !ok3 do return false

	// Populate .rodata strings and constants with varied alignment
	ro_banner := [?]u8{'g', 'l', 'o', 'r', 'p', '_', 'e', 'l', 'f', '6', '4', 0}
	ro_off, ok_ro := builder_append_rodata(b, ro_banner[:], 16)
	if !ok_ro do return false

	ro_table: [32]u8
	for i := 0; i < 32; i += 1 {
		ro_table[i] = u8(splitmix64(rng) & 0xFF)
	}
	ro_tbl_off, ok_rt := builder_append_rodata(b, ro_table[:], 16)
	if !ok_rt do return false

	_, ok_rl1 := builder_add_sym(b, ".Lro_banner", STB_LOCAL, STT_OBJECT, STV_DEFAULT, SEC_RODATA, ro_off, u64(len(ro_banner)))
	_, ok_rl2 := builder_add_sym(b, "k_crc_lut", STB_GLOBAL, STT_OBJECT, STV_DEFAULT, SEC_RODATA, ro_tbl_off, 32)
	if !ok_rl1 || !ok_rl2 do return false

	// Populate .data and .bss
	data_init: [16]u8
	put_u64_le(data_init[:], 0, 0xCAFEBABE_00000001 + u64(round))
	put_u64_le(data_init[:], 8, splitmix64(rng))
	data_off, ok_d := builder_append_data(b, data_init[:], 8)
	if !ok_d do return false
	sym_state, ok_st := builder_add_sym(b, "g_runtime_state", STB_GLOBAL, STT_OBJECT, STV_HIDDEN, SEC_DATA, data_off, 16)
	if !ok_st do return false

	b.bss_size = 256 + u64(round * 32)
	b.bss_align = 16
	_, ok_bss := builder_add_sym(b, "g_scratch_arena", STB_LOCAL, STT_OBJECT, STV_DEFAULT, SEC_BSS, 0, b.bss_size)
	if !ok_bss do return false

	// External undefined symbols (added deliberately interleaved with locals to test symtab sorting)
	sym_ext_alloc, ok_e1 := builder_add_sym(b, "ext_arena_alloc", STB_GLOBAL, STT_NOTYPE, STV_DEFAULT, SHN_UNDEF, 0, 0)
	sym_ext_hash, ok_e2 := builder_add_sym(b, "ext_fnv_digest", STB_GLOBAL, STT_NOTYPE, STV_DEFAULT, SHN_UNDEF, 0, 0)
	sym_ext_hook, ok_e3 := builder_add_sym(b, "ext_weak_hook", STB_WEAK, STT_FUNC, STV_DEFAULT, SHN_UNDEF, 0, 0)
	if !ok_e1 || !ok_e2 || !ok_e3 do return false

	// Emit machine-code functions into .text and wire .rela.text relocations
	n_funcs := 4 + (round % 5)
	for f := 0; f < n_funcs; f += 1 {
		// Align function entry to 16 bytes using NOPs
		for (b.text_len & 15) != 0 {
			nop := [?]u8{0x90}
			if _, ok_n := builder_append_text(b, nop[:]); !ok_n do return false
		}
		fn_off := u64(b.text_len)

		code_chunk: [36]u8
		for k := 0; k < len(code_chunk); k += 1 {
			code_chunk[k] = u8(splitmix64(rng) & 0xFF)
		}
		if _, ok_c := builder_append_text(b, code_chunk[:]); !ok_c do return false
		fn_size := u64(len(code_chunk))

		fn_names := [8]string{
			"fn_entry", "fn_crc_fold", "fn_parse_hdr", "fn_dispatch",
			"fn_emit_block", "fn_flush_ring", "fn_verify_sig", "fn_teardown",
		}
		// Interleave local static helpers and global exported symbols
		bind := u8(STB_LOCAL if (f & 1) == 1 else STB_GLOBAL)
		_, ok_fn := builder_add_sym(b, fn_names[f & 7], bind, STT_FUNC, STV_DEFAULT, SEC_TEXT, fn_off, fn_size)
		if !ok_fn do return false

		// Deliberately intern duplicate symbol name to verify strtab deduplication under ELF emission
		if f == 0 {
			if _, ok_dup := strtab_intern(&b.strtab, "ext_arena_alloc"); !ok_dup do return false
		}

		if is_arm64 {
			if !builder_add_rela(b, fn_off + 4, sym_sec_rodata, R_AARCH64_ADR_PREL_PG_HI21, i64(ro_tbl_off)) do return false
			if !builder_add_rela(b, fn_off + 8, sym_sec_rodata, R_AARCH64_ADD_ABS_LO12_NC, i64(ro_tbl_off)) do return false
			if !builder_add_rela(b, fn_off + 16, sym_ext_alloc, R_AARCH64_CALL26, 0) do return false
			if !builder_add_rela(b, fn_off + 24, sym_state, R_AARCH64_ADR_PREL_PG_HI21, 0) do return false
		} else {
			if !builder_add_rela(b, fn_off + 3, sym_sec_rodata, R_X86_64_PC32, i64(ro_tbl_off) - 4) do return false
			if !builder_add_rela(b, fn_off + 12, sym_ext_hash, R_X86_64_PLT32, -4) do return false
			if !builder_add_rela(b, fn_off + 20, sym_sec_data, R_X86_64_PC32, i64(data_off) - 4) do return false
			if !builder_add_rela(b, fn_off + 28, sym_ext_hook, R_X86_64_64, 0) do return false
		}
		_ = sym_sec_text
	}

	if !builder_emit_elf64(b) do return false
	return validate_elf64_object(b.out_buf[:b.out_len])
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_strtab_dedup_kat() {
		return 0xDEAD0001
	}

	checksum: u64 = 14695981039346656037
	rng: u64 = 0x454C4636345F4F44

	for round := 0; round < 32; round += 1 {
		if !build_object_round(round, &rng) {
			return 0xDEAD0002 ~ u64(round)
		}
		checksum = fnv1a64_bytes(checksum, g_builder.out_buf[:g_builder.out_len])
		checksum ~= u64(g_builder.out_len) | (u64(g_builder.strtab.len) << 32)
		checksum *= 1099511628211
	}

	return checksum
}
