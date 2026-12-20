package main

MAX_INSNS   :: 1024
MAX_SYMBOLS :: 64
MAX_RELOCS  :: 256

Reloc_Kind :: enum u8 {
	CALL26,          // BL imm26
	JUMP26,          // B imm26
	CONDBR19,        // B.cond / CBZ / CBNZ imm19
	ADR_PREL_PG_HI21,// ADRP 4KB page delta
	ADD_ABS_LO12_NC, // ADD low 12 bits of symbol address
}

Symbol :: struct {
	id:      u32,
	vaddr:   u64,
	defined: bool,
}

Reloc :: struct {
	insn_idx: u32,
	sym_id:   u32,
	addend:   i64,
	kind:     Reloc_Kind,
}

Asm_Buffer :: struct {
	code:       [MAX_INSNS]u32,
	count:      u32,
	base_vaddr: u64,
	syms:       [MAX_SYMBOLS]Symbol,
	sym_count:  u32,
	relocs:     [MAX_RELOCS]Reloc,
	reloc_count: u32,
}

asm_init :: proc "contextless" (buf: ^Asm_Buffer, base_vaddr: u64) {
	buf.count = 0
	buf.base_vaddr = base_vaddr
	buf.sym_count = 0
	buf.reloc_count = 0
}

asm_alloc_sym :: proc "contextless" (buf: ^Asm_Buffer) -> u32 {
	id := buf.sym_count
	if id < MAX_SYMBOLS {
		buf.syms[id] = Symbol{id = id, vaddr = 0, defined = false}
		buf.sym_count += 1
	}
	return id
}

asm_bind_here :: proc "contextless" (buf: ^Asm_Buffer, sym_id: u32) {
	if sym_id < buf.sym_count {
		buf.syms[sym_id].vaddr = buf.base_vaddr + u64(buf.count) * 4
		buf.syms[sym_id].defined = true
	}
}

asm_define_extern :: proc "contextless" (buf: ^Asm_Buffer, sym_id: u32, vaddr: u64) {
	if sym_id < buf.sym_count {
		buf.syms[sym_id].vaddr = vaddr
		buf.syms[sym_id].defined = true
	}
}

asm_emit :: proc "contextless" (buf: ^Asm_Buffer, insn: u32) -> u32 {
	idx := buf.count
	if idx < MAX_INSNS {
		buf.code[idx] = insn
		buf.count += 1
	}
	return idx
}

asm_add_reloc :: proc "contextless" (buf: ^Asm_Buffer, insn_idx: u32, sym_id: u32, addend: i64, kind: Reloc_Kind) {
	if buf.reloc_count < MAX_RELOCS {
		buf.relocs[buf.reloc_count] = Reloc{
			insn_idx = insn_idx,
			sym_id   = sym_id,
			addend   = addend,
			kind     = kind,
		}
		buf.reloc_count += 1
	}
}

asm_link_relocs :: proc "contextless" (buf: ^Asm_Buffer) -> bool {
	for i: u32 = 0; i < buf.reloc_count; i += 1 {
		r := buf.relocs[i]
		if r.sym_id >= buf.sym_count || !buf.syms[r.sym_id].defined {
			return false
		}
		if r.insn_idx >= buf.count do return false

		p_addr := buf.base_vaddr + u64(r.insn_idx) * 4
		s_addr := i64(buf.syms[r.sym_id].vaddr) + r.addend
		insn := buf.code[r.insn_idx]

		switch r.kind {
		case .CALL26, .JUMP26:
			delta := s_addr - i64(p_addr)
			if (delta & 3) != 0 do return false
			imm26 := delta >> 2
			if imm26 < -(1 << 25) || imm26 >= (1 << 25) do return false
			insn = (insn & ~u32(0x03FFFFFF)) | (u32(imm26) & 0x03FFFFFF)
		case .CONDBR19:
			delta := s_addr - i64(p_addr)
			if (delta & 3) != 0 do return false
			imm19 := delta >> 2
			if imm19 < -(1 << 18) || imm19 >= (1 << 18) do return false
			insn = (insn & ~(u32(0x7FFFF) << 5)) | ((u32(imm19) & 0x7FFFF) << 5)
		case .ADR_PREL_PG_HI21:
			s_page := s_addr & ~i64(0xFFF)
			p_page := i64(p_addr) & ~i64(0xFFF)
			page_delta := (s_page - p_page) >> 12
			if page_delta < -(1 << 20) || page_delta >= (1 << 20) do return false
			u := u32(page_delta)
			immlo := u & 0x3
			immhi := (u >> 2) & 0x7FFFF
			insn = (insn & ~((u32(0x3) << 29) | (u32(0x7FFFF) << 5))) | (immlo << 29) | (immhi << 5)
		case .ADD_ABS_LO12_NC:
			lo12 := u32(s_addr) & 0xFFF
			insn = (insn & ~(u32(0xFFF) << 10)) | (lo12 << 10)
		}

		buf.code[r.insn_idx] = insn
	}
	return true
}
