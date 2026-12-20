package main

MAX_SECTIONS     :: 16
MAX_SYMBOLS      :: 128
MAX_RELOCS       :: 128
MAX_CODE_BYTES   :: 8192
MAX_RODATA_BYTES :: 4096
MAX_DATA_BYTES   :: 4096
MAX_OUT_ELF      :: 32768

Elf64_Sym_Spec :: struct {
	name_off: u32,
	bind:     u8,
	typ:      u8,
	vis:      u8,
	shndx:    u16,
	value:    u64,
	size:     u64,
}

Elf64_Rela_Spec :: struct {
	offset:   u64,
	sym_idx:  u32,
	rel_type: u32,
	addend:   i64,
}

Elf64_Builder :: struct {
	machine:    u16,
	strtab:     String_Pool,
	shstrtab:   String_Pool,

	text_buf:   [MAX_CODE_BYTES]u8,
	text_len:   u32,
	rodata_buf: [MAX_RODATA_BYTES]u8,
	rodata_len: u32,
	data_buf:   [MAX_DATA_BYTES]u8,
	data_len:   u32,
	bss_size:   u64,
	bss_align:  u64,

	syms:       [MAX_SYMBOLS]Elf64_Sym_Spec,
	num_syms:   u32,

	relas:      [MAX_RELOCS]Elf64_Rela_Spec,
	num_relas:  u32,

	out_buf:    [MAX_OUT_ELF]u8,
	out_len:    u32,
}

builder_reset :: proc "contextless" (b: ^Elf64_Builder, machine: u16) {
	b.machine = machine
	strtab_init(&b.strtab)
	strtab_init(&b.shstrtab)
	b.text_len = 0
	b.rodata_len = 0
	b.data_len = 0
	b.bss_size = 0
	b.bss_align = 16
	b.num_relas = 0

	// Symbol 0 is mandatory STN_UNDEF
	b.syms[0] = Elf64_Sym_Spec{}
	b.num_syms = 1
}

builder_append_text :: proc "contextless" (b: ^Elf64_Builder, bytes: []u8) -> (u64, bool) {
	off := u64(b.text_len)
	if b.text_len + u32(len(bytes)) > MAX_CODE_BYTES {
		return 0, false
	}
	for i := 0; i < len(bytes); i += 1 {
		b.text_buf[b.text_len + u32(i)] = bytes[i]
	}
	b.text_len += u32(len(bytes))
	return off, true
}

builder_append_rodata :: proc "contextless" (b: ^Elf64_Builder, bytes: []u8, align: u32) -> (u64, bool) {
	if align > 1 {
		mask := align - 1
		aligned := (b.rodata_len + mask) & ~mask
		if aligned > MAX_RODATA_BYTES {
			return 0, false
		}
		for b.rodata_len < aligned {
			b.rodata_buf[b.rodata_len] = 0
			b.rodata_len += 1
		}
	}
	off := u64(b.rodata_len)
	if b.rodata_len + u32(len(bytes)) > MAX_RODATA_BYTES {
		return 0, false
	}
	for i := 0; i < len(bytes); i += 1 {
		b.rodata_buf[b.rodata_len + u32(i)] = bytes[i]
	}
	b.rodata_len += u32(len(bytes))
	return off, true
}

builder_append_data :: proc "contextless" (b: ^Elf64_Builder, bytes: []u8, align: u32) -> (u64, bool) {
	if align > 1 {
		mask := align - 1
		aligned := (b.data_len + mask) & ~mask
		if aligned > MAX_DATA_BYTES {
			return 0, false
		}
		for b.data_len < aligned {
			b.data_buf[b.data_len] = 0
			b.data_len += 1
		}
	}
	off := u64(b.data_len)
	if b.data_len + u32(len(bytes)) > MAX_DATA_BYTES {
		return 0, false
	}
	for i := 0; i < len(bytes); i += 1 {
		b.data_buf[b.data_len + u32(i)] = bytes[i]
	}
	b.data_len += u32(len(bytes))
	return off, true
}

builder_add_sym :: proc "contextless" (b: ^Elf64_Builder, name: string, bind, typ, vis: u8, shndx: u16, value, size: u64) -> (u32, bool) {
	if b.num_syms >= MAX_SYMBOLS {
		return 0, false
	}
	name_off, ok := strtab_intern(&b.strtab, name)
	if !ok {
		return 0, false
	}
	idx := b.num_syms
	b.syms[idx] = Elf64_Sym_Spec{
		name_off = name_off,
		bind     = bind,
		typ      = typ,
		vis      = vis,
		shndx    = shndx,
		value    = value,
		size     = size,
	}
	b.num_syms += 1
	return idx, true
}

builder_add_rela :: proc "contextless" (b: ^Elf64_Builder, offset: u64, sym_idx, rel_type: u32, addend: i64) -> bool {
	if b.num_relas >= MAX_RELOCS {
		return false
	}
	b.relas[b.num_relas] = Elf64_Rela_Spec{
		offset   = offset,
		sym_idx  = sym_idx,
		rel_type = rel_type,
		addend   = addend,
	}
	b.num_relas += 1
	return true
}

align_up_u32 :: proc "contextless" (v, a: u32) -> u32 {
	if a <= 1 {
		return v
	}
	mask := a - 1
	return (v + mask) & ~mask
}

// Section indices for emitted relocatable object:
// 0: SHT_NULL
// 1: .text
// 2: .rodata
// 3: .data
// 4: .bss
// 5: .symtab
// 6: .strtab
// 7: .rela.text
// 8: .shstrtab
SEC_NULL      :: 0
SEC_TEXT      :: 1
SEC_RODATA    :: 2
SEC_DATA      :: 3
SEC_BSS       :: 4
SEC_SYMTAB    :: 5
SEC_STRTAB    :: 6
SEC_RELA_TEXT :: 7
SEC_SHSTRTAB  :: 8
NUM_SECTIONS  :: 9

builder_emit_elf64 :: proc "contextless" (b: ^Elf64_Builder) -> bool {
	// Ensure ELF64 invariant: all STB_LOCAL symbols must precede non-local symbols,
	// remapping relocation symbol indices accordingly.
	remap: [MAX_SYMBOLS]u32
	sorted_syms: [MAX_SYMBOLS]Elf64_Sym_Spec
	sorted_syms[0] = b.syms[0]
	remap[0] = 0
	write_idx: u32 = 1

	for i: u32 = 1; i < b.num_syms; i += 1 {
		if b.syms[i].bind == STB_LOCAL {
			sorted_syms[write_idx] = b.syms[i]
			remap[i] = write_idx
			write_idx += 1
		}
	}
	first_nonlocal := write_idx
	for i: u32 = 1; i < b.num_syms; i += 1 {
		if b.syms[i].bind != STB_LOCAL {
			sorted_syms[write_idx] = b.syms[i]
			remap[i] = write_idx
			write_idx += 1
		}
	}
	for i: u32 = 0; i < b.num_syms; i += 1 {
		b.syms[i] = sorted_syms[i]
	}
	for r: u32 = 0; r < b.num_relas; r += 1 {
		b.relas[r].sym_idx = remap[b.relas[r].sym_idx]
	}

	// Intern section names into .shstrtab
	sh_names: [NUM_SECTIONS]u32
	sec_name_list := [NUM_SECTIONS]string{
		"", ".text", ".rodata", ".data", ".bss", ".symtab", ".strtab", ".rela.text", ".shstrtab",
	}
	for i := 0; i < NUM_SECTIONS; i += 1 {
		off, ok := strtab_intern(&b.shstrtab, sec_name_list[i])
		if !ok {
			return false
		}
		sh_names[i] = off
	}

	// Compute aligned section file offsets after the 64-byte Elf64_Ehdr
	cursor: u32 = ELF64_EHDR_SIZE

	text_off := align_up_u32(cursor, 16)
	cursor = text_off + b.text_len

	rodata_off := align_up_u32(cursor, 16)
	cursor = rodata_off + b.rodata_len

	data_off := align_up_u32(cursor, 8)
	cursor = data_off + b.data_len

	bss_off := align_up_u32(cursor, u32(b.bss_align))
	// SHT_NOBITS occupies 0 bytes in file

	symtab_off := align_up_u32(cursor, 8)
	symtab_size := b.num_syms * ELF64_SYM_SIZE
	cursor = symtab_off + symtab_size

	strtab_off := cursor
	strtab_size := b.strtab.len
	cursor = strtab_off + strtab_size

	rela_off := align_up_u32(cursor, 8)
	rela_size := b.num_relas * ELF64_RELA_SIZE
	cursor = rela_off + rela_size

	shstrtab_off := cursor
	shstrtab_size := b.shstrtab.len
	cursor = shstrtab_off + shstrtab_size

	shoff := align_up_u32(cursor, 8)
	total_size := shoff + NUM_SECTIONS * ELF64_SHDR_SIZE
	if total_size > MAX_OUT_ELF {
		return false
	}

	for i: u32 = 0; i < total_size; i += 1 {
		b.out_buf[i] = 0
	}
	out := b.out_buf[:total_size]

	// Write Elf64_Ehdr
	out[0] = ELFMAG0
	out[1] = ELFMAG1
	out[2] = ELFMAG2
	out[3] = ELFMAG3
	out[4] = ELFCLASS64
	out[5] = ELFDATA2LSB
	out[6] = EV_CURRENT
	out[7] = ELFOSABI_NONE
	put_u16_le(out, 16, ET_REL)
	put_u16_le(out, 18, b.machine)
	put_u32_le(out, 20, EV_CURRENT)
	put_u64_le(out, 40, u64(shoff))
	put_u16_le(out, 52, ELF64_EHDR_SIZE)
	put_u16_le(out, 58, ELF64_SHDR_SIZE)
	put_u16_le(out, 60, NUM_SECTIONS)
	put_u16_le(out, 62, SEC_SHSTRTAB)

	// Copy section payloads
	for i: u32 = 0; i < b.text_len; i += 1 {
		out[text_off + i] = b.text_buf[i]
	}
	for i: u32 = 0; i < b.rodata_len; i += 1 {
		out[rodata_off + i] = b.rodata_buf[i]
	}
	for i: u32 = 0; i < b.data_len; i += 1 {
		out[data_off + i] = b.data_buf[i]
	}

	// Emit .symtab
	for i: u32 = 0; i < b.num_syms; i += 1 {
		base := int(symtab_off + i * ELF64_SYM_SIZE)
		s := &b.syms[i]
		put_u32_le(out, base + 0, s.name_off)
		out[base + 4] = elf64_st_info(s.bind, s.typ)
		out[base + 5] = s.vis
		put_u16_le(out, base + 6, s.shndx)
		put_u64_le(out, base + 8, s.value)
		put_u64_le(out, base + 16, s.size)
	}

	// Emit .strtab
	for i: u32 = 0; i < strtab_size; i += 1 {
		out[strtab_off + i] = b.strtab.data[i]
	}

	// Emit .rela.text
	for i: u32 = 0; i < b.num_relas; i += 1 {
		base := int(rela_off + i * ELF64_RELA_SIZE)
		r := &b.relas[i]
		put_u64_le(out, base + 0, r.offset)
		put_u64_le(out, base + 8, elf64_r_info(r.sym_idx, r.rel_type))
		put_u64_le(out, base + 16, transmute(u64)r.addend)
	}

	// Emit .shstrtab
	for i: u32 = 0; i < shstrtab_size; i += 1 {
		out[shstrtab_off + i] = b.shstrtab.data[i]
	}

	// Helper to write a section header
	write_shdr :: proc "contextless" (
		buf: []u8, sh_base: int, idx: int,
		name: u32, typ: u32, flags: u64, off: u64, size: u64,
		link: u32, info: u32, addralign: u64, entsize: u64,
	) {
		p := sh_base + idx * ELF64_SHDR_SIZE
		put_u32_le(buf, p + 0, name)
		put_u32_le(buf, p + 4, typ)
		put_u64_le(buf, p + 8, flags)
		put_u64_le(buf, p + 16, 0) // sh_addr = 0 for ET_REL
		put_u64_le(buf, p + 24, off)
		put_u64_le(buf, p + 32, size)
		put_u32_le(buf, p + 40, link)
		put_u32_le(buf, p + 44, info)
		put_u64_le(buf, p + 48, addralign)
		put_u64_le(buf, p + 56, entsize)
	}

	sb := int(shoff)
	write_shdr(out, sb, SEC_NULL, sh_names[SEC_NULL], SHT_NULL, 0, 0, 0, 0, 0, 0, 0)
	write_shdr(out, sb, SEC_TEXT, sh_names[SEC_TEXT], SHT_PROGBITS, SHF_ALLOC | SHF_EXECINSTR, u64(text_off), u64(b.text_len), 0, 0, 16, 0)
	write_shdr(out, sb, SEC_RODATA, sh_names[SEC_RODATA], SHT_PROGBITS, SHF_ALLOC, u64(rodata_off), u64(b.rodata_len), 0, 0, 16, 0)
	write_shdr(out, sb, SEC_DATA, sh_names[SEC_DATA], SHT_PROGBITS, SHF_WRITE | SHF_ALLOC, u64(data_off), u64(b.data_len), 0, 0, 8, 0)
	write_shdr(out, sb, SEC_BSS, sh_names[SEC_BSS], SHT_NOBITS, SHF_WRITE | SHF_ALLOC, u64(bss_off), b.bss_size, 0, 0, b.bss_align, 0)
	write_shdr(out, sb, SEC_SYMTAB, sh_names[SEC_SYMTAB], SHT_SYMTAB, 0, u64(symtab_off), u64(symtab_size), SEC_STRTAB, first_nonlocal, 8, ELF64_SYM_SIZE)
	write_shdr(out, sb, SEC_STRTAB, sh_names[SEC_STRTAB], SHT_STRTAB, 0, u64(strtab_off), u64(strtab_size), 0, 0, 1, 0)
	write_shdr(out, sb, SEC_RELA_TEXT, sh_names[SEC_RELA_TEXT], SHT_RELA, SHF_INFO_LINK, u64(rela_off), u64(rela_size), SEC_SYMTAB, SEC_TEXT, 8, ELF64_RELA_SIZE)
	write_shdr(out, sb, SEC_SHSTRTAB, sh_names[SEC_SHSTRTAB], SHT_STRTAB, 0, u64(shstrtab_off), u64(shstrtab_size), 0, 0, 1, 0)

	b.out_len = total_size
	return true
}

// Self-validating ELF64 structural parser checking header, section offsets/alignments,
// symtab local/global partition, relocation bounds, and NUL-terminated string pools.
validate_elf64_object :: proc "contextless" (buf: []u8) -> bool {
	if len(buf) < ELF64_EHDR_SIZE {
		return false
	}
	if buf[0] != ELFMAG0 || buf[1] != ELFMAG1 || buf[2] != ELFMAG2 || buf[3] != ELFMAG3 {
		return false
	}
	if buf[4] != ELFCLASS64 || buf[5] != ELFDATA2LSB || buf[6] != EV_CURRENT {
		return false
	}
	if get_u16_le(buf, 16) != ET_REL {
		return false
	}
	shoff := get_u64_le(buf, 40)
	ehsize := get_u16_le(buf, 52)
	shentsize := get_u16_le(buf, 58)
	shnum := get_u16_le(buf, 60)
	shstrndx := get_u16_le(buf, 62)

	if ehsize != ELF64_EHDR_SIZE || shentsize != ELF64_SHDR_SIZE || shnum != NUM_SECTIONS || shstrndx >= shnum {
		return false
	}
	if shoff + u64(shnum) * u64(shentsize) > u64(len(buf)) {
		return false
	}

	// Verify each section alignment & bounds
	for i := 0; i < int(shnum); i += 1 {
		p := int(shoff) + i * ELF64_SHDR_SIZE
		typ := get_u32_le(buf, p + 4)
		off := get_u64_le(buf, p + 24)
		size := get_u64_le(buf, p + 32)
		align := get_u64_le(buf, p + 48)
		if align > 1 && (off & (align - 1)) != 0 {
			return false
		}
		if typ != SHT_NULL && typ != SHT_NOBITS {
			if off + size > u64(len(buf)) {
				return false
			}
		}
		if typ == SHT_STRTAB {
			if size == 0 || buf[off] != 0 || buf[off+size-1] != 0 {
				return false
			}
		}
	}

	// Verify .symtab local-before-global invariant and string table offsets
	sym_hdr := int(shoff) + SEC_SYMTAB * ELF64_SHDR_SIZE
	sym_off := get_u64_le(buf, sym_hdr + 24)
	sym_size := get_u64_le(buf, sym_hdr + 32)
	first_nonlocal := get_u32_le(buf, sym_hdr + 44)
	str_hdr := int(shoff) + SEC_STRTAB * ELF64_SHDR_SIZE
	str_size := get_u64_le(buf, str_hdr + 32)

	n_syms := u32(sym_size / ELF64_SYM_SIZE)
	if first_nonlocal > n_syms {
		return false
	}
	for i: u32 = 0; i < n_syms; i += 1 {
		sp := int(sym_off + u64(i) * ELF64_SYM_SIZE)
		name_off := get_u32_le(buf, sp)
		if u64(name_off) >= str_size {
			return false
		}
		bind := buf[sp + 4] >> 4
		if i < first_nonlocal && bind != STB_LOCAL {
			return false
		}
		if i >= first_nonlocal && bind == STB_LOCAL {
			return false
		}
	}

	// Verify .rela.text symbol indices
	rela_hdr := int(shoff) + SEC_RELA_TEXT * ELF64_SHDR_SIZE
	rela_off := get_u64_le(buf, rela_hdr + 24)
	rela_size := get_u64_le(buf, rela_hdr + 32)
	n_relas := u32(rela_size / ELF64_RELA_SIZE)
	for i: u32 = 0; i < n_relas; i += 1 {
		rp := int(rela_off + u64(i) * ELF64_RELA_SIZE)
		r_info := get_u64_le(buf, rp + 8)
		sym_idx := u32(r_info >> 32)
		if sym_idx >= n_syms {
			return false
		}
	}

	return true
}
