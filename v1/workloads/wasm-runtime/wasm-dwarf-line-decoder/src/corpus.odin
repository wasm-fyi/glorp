package main

// Helpers to emit DWARF-4 .debug_line standard/extended/special bytecode into a buffer
emit_ext_set_addr :: proc "contextless" (w: ^ByteWriter, addr: u32) {
	bw_u8(w, 0)
	bw_uleb(w, 5) // 1 byte subop + 4 byte address
	bw_u8(w, DW_LNE_SET_ADDRESS)
	bw_u32_le(w, addr)
}

emit_ext_end_seq :: proc "contextless" (w: ^ByteWriter) {
	bw_u8(w, 0)
	bw_uleb(w, 1)
	bw_u8(w, DW_LNE_END_SEQUENCE)
}

emit_ext_define_file :: proc "contextless" (w: ^ByteWriter, name: string, dir_idx: u32, mtime: u32, size: u32) {
	// Extended length = 1 + len(name) + 1 + uleb_len(dir) + uleb_len(mtime) + uleb_len(size)
	// Use a temporary local buffer to compute exact length
	tmp_buf: [128]u8
	tw := ByteWriter{buf = tmp_buf[:], pos = 0}
	bw_u8(&tw, DW_LNE_DEFINE_FILE)
	bw_cstr(&tw, name)
	bw_uleb(&tw, dir_idx)
	bw_uleb(&tw, mtime)
	bw_uleb(&tw, size)

	bw_u8(w, 0)
	bw_uleb(w, u32(tw.pos))
	for i := 0; i < tw.pos; i += 1 {
		bw_u8(w, tw.buf[i])
	}
}

emit_ext_discriminator :: proc "contextless" (w: ^ByteWriter, disc: u32) {
	tmp_buf: [16]u8
	tw := ByteWriter{buf = tmp_buf[:], pos = 0}
	bw_u8(&tw, DW_LNE_SET_DISCRIMINATOR)
	bw_uleb(&tw, disc)

	bw_u8(w, 0)
	bw_uleb(w, u32(tw.pos))
	for i := 0; i < tw.pos; i += 1 {
		bw_u8(w, tw.buf[i])
	}
}

write_dwarf4_header_begin :: proc "contextless" (
	w: ^ByteWriter,
	min_inst: u8,
	max_ops: u8,
	def_stmt: u8,
	line_base: i8,
	line_range: u8,
	opcode_base: u8,
) -> (int, int) {
	unit_len_at := w.pos
	bw_u32_le(w, 0) // placeholder unit_length
	bw_u16_le(w, 4) // DWARF-4
	hdr_len_at := w.pos
	bw_u32_le(w, 0) // placeholder header_length
	hdr_start := w.pos

	bw_u8(w, min_inst)
	bw_u8(w, max_ops)
	bw_u8(w, def_stmt)
	bw_u8(w, u8(line_base))
	bw_u8(w, line_range)
	bw_u8(w, opcode_base)

	std_lens := [12]u8{0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1}
	for i := 0; i < int(opcode_base) - 1 && i < 12; i += 1 {
		bw_u8(w, std_lens[i])
	}
	return unit_len_at, hdr_start
}

build_kat_dwarf_unit :: proc "contextless" (out: []u8) -> int {
	w := ByteWriter{buf = out, pos = 0}
	// line_base = -5, line_range = 14, opcode_base = 13, min_inst = 1, max_ops = 4 (VLIW multi-op!)
	unit_len_at, hdr_start := write_dwarf4_header_begin(&w, 1, 4, 1, -5, 14, 13)

	// Directories (1..2)
	bw_cstr(&w, "src/runtime")
	bw_cstr(&w, "src/codegen")
	bw_u8(&w, 0)

	// Files (1..2)
	bw_cstr(&w, "vm_loop.c")
	bw_uleb(&w, 1)
	bw_uleb(&w, 100)
	bw_uleb(&w, 4096)
	bw_cstr(&w, "jit_emit.c")
	bw_uleb(&w, 2)
	bw_uleb(&w, 200)
	bw_uleb(&w, 8192)
	bw_u8(&w, 0)

	// Patch header_length (measured from right after header_length field)
	bw_patch_u32_le(&w, hdr_start - 4, u32(w.pos - hdr_start))

	// Sequence 1: base addr 0x1000
	emit_ext_set_addr(&w, 0x1000)
	bw_u8(&w, DW_LNS_SET_PROLOGUE_END)
	bw_u8(&w, DW_LNS_ADVANCE_LINE)
	bw_sleb(&w, 9) // line 1 -> 10
	bw_u8(&w, DW_LNS_SET_COLUMN)
	bw_uleb(&w, 4)
	bw_u8(&w, DW_LNS_COPY) // row 0: addr=0x1000, op=0, file=1, line=10, col=4, prologue_end

	// Special opcode with op_adv = 6, line_inc = +2 -> adj = 6*14 + (2 - (-5)) = 84 + 7 = 91 -> op = 13 + 91 = 104
	// op_index = 0 + 6 = 6 -> addr += 1 * (6 / 4) = +1 (0x1001), op_index = 2, line = 12
	bw_u8(&w, 104)

	// DW_LNE_define_file adds file 3 ("inline_fast.h"), switch to it, set discriminator=7, epilogue_begin
	emit_ext_define_file(&w, "inline_fast.h", 2, 300, 1024)
	bw_u8(&w, DW_LNS_SET_FILE)
	bw_uleb(&w, 3)
	emit_ext_discriminator(&w, 7)
	bw_u8(&w, DW_LNS_SET_EPILOGUE_BEG)
	bw_u8(&w, DW_LNS_CONST_ADD_PC) // adj = 255 - 13 = 242 -> op_adv = 242 / 14 = 17 -> total_op = 2+17=19 -> addr += 4 (0x1005), op_index = 3
	bw_u8(&w, DW_LNS_ADVANCE_LINE)
	bw_sleb(&w, -4) // line 12 -> 8
	bw_u8(&w, DW_LNS_COPY)

	bw_u8(&w, DW_LNS_FIXED_ADVANCE_PC)
	bw_u16_le(&w, 0x001B) // addr += 27 -> 0x1020, op_index = 0
	emit_ext_end_seq(&w) // row at 0x1020 with end_sequence=true

	// Sequence 2: base addr 0x2000
	emit_ext_set_addr(&w, 0x2000)
	bw_u8(&w, DW_LNS_SET_FILE)
	bw_uleb(&w, 2)
	bw_u8(&w, DW_LNS_SET_ISA)
	bw_uleb(&w, 2)
	bw_u8(&w, DW_LNS_ADVANCE_LINE)
	bw_sleb(&w, 41) // line 1 -> 42
	bw_u8(&w, DW_LNS_COPY)
	bw_u8(&w, DW_LNS_ADVANCE_PC)
	bw_uleb(&w, 16) // +4 bytes -> 0x2004
	emit_ext_end_seq(&w)

	bw_patch_u32_le(&w, unit_len_at, u32(w.pos - (unit_len_at + 4)))
	return w.pos
}

build_procedural_dwarf_unit :: proc "contextless" (out: []u8, seed: u32, num_seqs: u32, ops_per_seq: u32) -> int {
	w := ByteWriter{buf = out, pos = 0}
	max_ops := u8(1 + (seed & 3))
	line_base := i8(-3 - int(seed & 3))
	line_range: u8 = 14
	opcode_base: u8 = 13

	unit_len_at, hdr_start := write_dwarf4_header_begin(&w, 1, max_ops, 1, line_base, line_range, opcode_base)

	dir_names := [4]string{"src/core", "src/wasm", "include/sys", "third_party/libc"}
	for d := 0; d < 4; d += 1 {
		bw_cstr(&w, dir_names[d])
	}
	bw_u8(&w, 0)

	file_names := [6]string{"interp.c", "memory.c", "decoder.c", "table.c", "trap.c", "gc.c"}
	for f := 0; f < 6; f += 1 {
		bw_cstr(&w, file_names[f])
		bw_uleb(&w, u32(1 + (f % 4)))
		bw_uleb(&w, 1700000000 + u32(f)*100)
		bw_uleb(&w, 2048 + u32(f)*512)
	}
	bw_u8(&w, 0)

	bw_patch_u32_le(&w, hdr_start - 4, u32(w.pos - hdr_start))

	rng := seed | 1
	next_u32 :: proc "contextless" (s: ^u32) -> u32 {
		x := s^
		x ~= x << 13
		x ~= x >> 17
		x ~= x << 5
		s^ = x
		return x
	}

	base_addr: u32 = 0x10000
	for seq: u32 = 0; seq < num_seqs; seq += 1 {
		emit_ext_set_addr(&w, base_addr)
		bw_u8(&w, DW_LNS_SET_PROLOGUE_END)
		bw_u8(&w, DW_LNS_SET_FILE)
		bw_uleb(&w, 1 + (next_u32(&rng) % 6))
		bw_u8(&w, DW_LNS_ADVANCE_LINE)
		bw_sleb(&w, i32(10 + (next_u32(&rng) % 80)))
		bw_u8(&w, DW_LNS_COPY)

		for op_idx: u32 = 0; op_idx < ops_per_seq; op_idx += 1 {
			r := next_u32(&rng)
			mode := r % 10
			if mode < 6 {
				// Emit special opcode advancing PC and +/- line
				op_adv := 1 + ((r >> 4) % 6)
				line_off := (r >> 8) % u32(line_range)
				adj := op_adv * u32(line_range) + line_off
				if adj <= u32(255 - opcode_base) {
					bw_u8(&w, opcode_base + u8(adj))
				} else {
					bw_u8(&w, opcode_base + 18)
				}
			} else if mode == 6 {
				bw_u8(&w, DW_LNS_ADVANCE_PC)
				bw_uleb(&w, 2 + ((r >> 4) % 12))
				bw_u8(&w, DW_LNS_ADVANCE_LINE)
				dl := i32((r >> 8) % 9) - 3
				bw_sleb(&w, dl)
				bw_u8(&w, DW_LNS_COPY)
			} else if mode == 7 {
				bw_u8(&w, DW_LNS_SET_COLUMN)
				bw_uleb(&w, 1 + ((r >> 4) % 72))
				bw_u8(&w, DW_LNS_NEGATE_STMT)
				bw_u8(&w, DW_LNS_SET_BASIC_BLOCK)
				bw_u8(&w, opcode_base + u8(u32(line_range) + 4))
			} else if mode == 8 {
				emit_ext_discriminator(&w, 1 + ((r >> 4) % 5))
				bw_u8(&w, DW_LNS_CONST_ADD_PC)
				bw_u8(&w, DW_LNS_COPY)
			} else {
				bw_u8(&w, DW_LNS_SET_FILE)
				bw_uleb(&w, 1 + ((r >> 4) % 6))
				bw_u8(&w, DW_LNS_FIXED_ADVANCE_PC)
				bw_u16_le(&w, u16(4 + ((r >> 8) % 12)))
				bw_u8(&w, DW_LNS_SET_EPILOGUE_BEG)
				bw_u8(&w, DW_LNS_COPY)
			}
		}

		bw_u8(&w, DW_LNS_ADVANCE_PC)
		bw_uleb(&w, 4)
		emit_ext_end_seq(&w)
		base_addr += 0x4000
	}

	bw_patch_u32_le(&w, unit_len_at, u32(w.pos - (unit_len_at + 4)))
	return w.pos
}
