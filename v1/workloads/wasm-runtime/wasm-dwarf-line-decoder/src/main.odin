package main

g_unit_buf: [MAX_UNIT_BYTES]u8
g_res: LineProgramResult

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

verify_dwarf_kat :: proc "contextless" () -> u64 {
	n := build_kat_dwarf_unit(g_unit_buf[:])
	if n <= 0 do return 0xDEAD0001
	if !decode_debug_line_unit(g_unit_buf[:n], &g_res) do return 0xDEAD0002

	// Expected: 6 rows total across 2 sequences, 3 files (2 header + 1 DW_LNE_define_file)
	if g_res.row_count != 6 || g_res.seq_count != 2 || g_res.header.file_count != 3 {
		return 0xDEAD0003
	}

	// Row 0: addr=0x1000, line=10, col=4, prologue_end (bit 3)
	r0 := g_res.rows[0]
	if r0.address != 0x1000 || r0.line != 10 || r0.column != 4 || (r0.flags & (1 << 3)) == 0 {
		return 0xDEAD0004
	}

	// Row 1: special op 104 with max_ops=4 -> addr=0x1001, op_index=2, line=12, prologue_end cleared
	r1 := g_res.rows[1]
	if r1.address != 0x1001 || r1.op_index != 2 || r1.line != 12 || (r1.flags & (1 << 3)) != 0 {
		return 0xDEAD0005
	}

	// Row 2: DW_LNE_define_file file=3, disc=7, epilogue_begin (bit 4), const_add_pc -> addr=0x1005, op=3, line=8
	r2 := g_res.rows[2]
	if r2.address != 0x1005 || r2.op_index != 3 || r2.file != 3 || r2.line != 8 || r2.discriminator != 7 || (r2.flags & (1 << 4)) == 0 {
		return 0xDEAD0006
	}

	// PC Lookup tests:
	// 1. 0x1003 falls in Row 1 (0x1001..0x1005) -> line 12, file 1
	loc1 := lookup_pc_location(&g_res, 0x1003)
	if !loc1.found || loc1.line != 12 || loc1.file_idx != 1 do return 0xDEAD0007

	// 2. 0x1020 is end_sequence -> MUST return found == false!
	loc_end := lookup_pc_location(&g_res, 0x1020)
	if loc_end.found do return 0xDEAD0008

	// 3. 0x2002 falls in Sequence 2 (addr 0x2000) -> line 42, file 2
	loc2 := lookup_pc_location(&g_res, 0x2002)
	if !loc2.found || loc2.line != 42 || loc2.file_idx != 2 do return 0xDEAD0009

	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	kat_err := verify_dwarf_kat()
	if kat_err != 0 do return kat_err

	h: u64 = 14695981039346656037
	for unit_idx: u32 = 0; unit_idx < 12; unit_idx += 1 {
		seed := 0xD4AF_4C1E ~ (unit_idx * 0x9E37_79B9)
		n := build_procedural_dwarf_unit(g_unit_buf[:], seed, 8, 22)
		if n <= 0 do return 0xDEAD0100 | u64(unit_idx)
		if !decode_debug_line_unit(g_unit_buf[:n], &g_res) do return 0xDEAD0200 | u64(unit_idx)

		h = fnv1a64_u64(h, u64(g_res.row_count))
		h = fnv1a64_u64(h, u64(g_res.seq_count))
		h = fnv1a64_u64(h, (u64(g_res.std_ops) << 32) | u64(g_res.spec_ops))

		for i: u32 = 0; i < g_res.row_count; i += 1 {
			row := g_res.rows[i]
			h = fnv1a64_u64(h, (u64(row.address) << 32) | u64(u32(row.line)))
			h = fnv1a64_u64(h, (u64(row.file) << 32) | (u64(row.column) << 16) | u64(row.flags))
			if row.discriminator != 0 {
				h = fnv1a64_u64(h, u64(row.discriminator))
			}
		}

		// Perform 200 PC-to-source-location binary search queries per compilation unit
		if g_res.row_count > 0 {
			min_pc := g_res.rows[0].address
			max_pc := g_res.rows[g_res.row_count - 1].address + 16
			span := max_pc - min_pc
			for q: u32 = 0; q < 200; q += 1 {
				pc := min_pc + ((q * 0x9E3779B9) % span)
				loc := lookup_pc_location(&g_res, pc)
				if loc.found {
					h = fnv1a64_u64(h, loc.file_hash ~ loc.dir_hash ~ u64(u32(loc.line)))
					h = fnv1a64_u64(h, (u64(loc.column) << 16) | u64(loc.flags))
				} else {
					h = fnv1a64_u64(h, 0xF00D_0000 | u64(q))
				}
			}
		}
	}

	return h
}
