package main

reset_registers :: proc "contextless" (regs: ^LineRegisters, default_is_stmt: bool) {
	regs.address = 0
	regs.op_index = 0
	regs.file = 1
	regs.line = 1
	regs.column = 0
	regs.is_stmt = default_is_stmt
	regs.basic_block = false
	regs.end_sequence = false
	regs.prologue_end = false
	regs.epilogue_begin = false
	regs.isa = 0
	regs.discriminator = 0
}

emit_row :: proc "contextless" (res: ^LineProgramResult, regs: ^LineRegisters) -> bool {
	if res.row_count >= MAX_ROWS do return false
	flags: u32 = 0
	if regs.is_stmt do flags |= 1 << 0
	if regs.basic_block do flags |= 1 << 1
	if regs.end_sequence do flags |= 1 << 2
	if regs.prologue_end do flags |= 1 << 3
	if regs.epilogue_begin do flags |= 1 << 4

	res.rows[res.row_count] = LineRow{
		address       = regs.address,
		op_index      = regs.op_index,
		file          = regs.file,
		line          = regs.line,
		column        = regs.column,
		flags         = flags,
		isa           = regs.isa,
		discriminator = regs.discriminator,
	}
	res.row_count += 1

	// DWARF-4 Section 6.2.5.1: reset per-row flags after matrix append
	regs.basic_block = false
	regs.prologue_end = false
	regs.epilogue_begin = false
	regs.discriminator = 0
	return true
}

advance_op_and_pc :: proc "contextless" (hdr: ^LineHeader, regs: ^LineRegisters, op_adv: u32) {
	max_ops := u32(hdr.max_ops_per_inst)
	if max_ops == 0 do max_ops = 1
	min_len := u32(hdr.min_inst_len)
	total_op := regs.op_index + op_adv
	regs.address += min_len * (total_op / max_ops)
	regs.op_index = total_op % max_ops
}

parse_line_header :: proc "contextless" (r: ^ByteReader, hdr: ^LineHeader) -> (int, bool) {
	unit_len, ok0 := br_read_u32_le(r)
	if !ok0 || unit_len < 10 do return 0, false
	unit_end := r.pos + int(unit_len)
	if unit_end > len(r.buf) do return 0, false

	ver, ok1 := br_read_u16_le(r)
	if !ok1 || (ver != 4 && ver != 3) do return 0, false

	hdr_len, ok2 := br_read_u32_le(r)
	if !ok2 do return 0, false
	prog_start := r.pos + int(hdr_len)
	if prog_start > unit_end do return 0, false

	min_inst, ok3 := br_read_u8(r)
	if !ok3 || min_inst == 0 do return 0, false

	max_ops: u8 = 1
	if ver >= 4 {
		ok4: bool
		max_ops, ok4 = br_read_u8(r)
		if !ok4 || max_ops == 0 do return 0, false
	}

	def_stmt, ok5 := br_read_u8(r)
	line_base, ok6 := br_read_i8(r)
	line_range, ok7 := br_read_u8(r)
	opcode_base, ok8 := br_read_u8(r)
	if !ok5 || !ok6 || !ok7 || !ok8 || line_range == 0 || opcode_base == 0 {
		return 0, false
	}

	hdr.unit_length = unit_len
	hdr.version = ver
	hdr.header_length = hdr_len
	hdr.min_inst_len = min_inst
	hdr.max_ops_per_inst = max_ops
	hdr.default_is_stmt = def_stmt != 0
	hdr.line_base = line_base
	hdr.line_range = line_range
	hdr.opcode_base = opcode_base

	for i := 0; i < 16; i += 1 {
		hdr.std_opcode_lens[i] = 0
	}
	for i := 1; i < int(opcode_base); i += 1 {
		l, ok := br_read_u8(r)
		if !ok do return 0, false
		if i < 16 do hdr.std_opcode_lens[i] = l
	}

	// Include directories (null-terminated list terminated by empty string)
	hdr.dir_count = 0
	for {
		slen, shash, ok := br_read_cstr_hash(r)
		if !ok do return 0, false
		if slen == 0 do break
		if hdr.dir_count < MAX_DIRS {
			hdr.dirs[hdr.dir_count] = DirEntry{name_len = slen, name_hash = shash}
			hdr.dir_count += 1
		}
	}

	// File names (1-based index in DWARF; terminated by empty string)
	hdr.file_count = 0
	for {
		slen, shash, ok := br_read_cstr_hash(r)
		if !ok do return 0, false
		if slen == 0 do break
		dir_idx, okd := br_read_uleb(r)
		mtime, okm := br_read_uleb(r)
		fsize, oks := br_read_uleb(r)
		if !okd || !okm || !oks do return 0, false
		if hdr.file_count < MAX_FILES {
			hdr.files[hdr.file_count] = FileEntry{
				name_len  = slen,
				name_hash = shash,
				dir_idx   = dir_idx,
				mtime     = mtime,
				size      = fsize,
			}
			hdr.file_count += 1
		}
	}

	r.pos = prog_start
	return unit_end, true
}

decode_debug_line_unit :: proc "contextless" (unit_bytes: []u8, res: ^LineProgramResult) -> bool {
	res.row_count = 0
	res.seq_count = 0
	res.std_ops = 0
	res.ext_ops = 0
	res.spec_ops = 0

	r := ByteReader{buf = unit_bytes, pos = 0}
	unit_end, ok_hdr := parse_line_header(&r, &res.header)
	if !ok_hdr do return false

	regs: LineRegisters
	reset_registers(&regs, res.header.default_is_stmt)

	for r.pos < unit_end {
		op, ok_op := br_read_u8(&r)
		if !ok_op do return false

		if op == 0 {
			// Extended opcode
			ext_len, ok_el := br_read_uleb(&r)
			if !ok_el || r.pos + int(ext_len) > unit_end || ext_len == 0 do return false
			ext_end := r.pos + int(ext_len)
			sub_op, ok_sub := br_read_u8(&r)
			if !ok_sub do return false
			res.ext_ops += 1

			switch sub_op {
			case DW_LNE_END_SEQUENCE:
				regs.end_sequence = true
				if !emit_row(res, &regs) do return false
				res.seq_count += 1
				reset_registers(&regs, res.header.default_is_stmt)
			case DW_LNE_SET_ADDRESS:
				// 32-bit Wasm address size = 4 bytes
				if ext_end - r.pos == 4 {
					addr, ok_a := br_read_u32_le(&r)
					if !ok_a do return false
					regs.address = addr
					regs.op_index = 0
				} else if ext_end - r.pos == 8 {
					lo, ok_a := br_read_u32_le(&r)
					_, ok_b := br_read_u32_le(&r)
					if !ok_a || !ok_b do return false
					regs.address = lo
					regs.op_index = 0
				} else {
					return false
				}
			case DW_LNE_DEFINE_FILE:
				slen, shash, ok_s := br_read_cstr_hash(&r)
				dir_idx, ok_d := br_read_uleb(&r)
				mtime, ok_m := br_read_uleb(&r)
				fsize, ok_z := br_read_uleb(&r)
				if !ok_s || !ok_d || !ok_m || !ok_z do return false
				if res.header.file_count < MAX_FILES {
					res.header.files[res.header.file_count] = FileEntry{
						name_len  = slen,
						name_hash = shash,
						dir_idx   = dir_idx,
						mtime     = mtime,
						size      = fsize,
					}
					res.header.file_count += 1
				}
			case DW_LNE_SET_DISCRIMINATOR:
				disc, ok_disc := br_read_uleb(&r)
				if !ok_disc do return false
				regs.discriminator = disc
			}
			r.pos = ext_end
		} else if op < res.header.opcode_base {
			// Standard opcode
			res.std_ops += 1
			switch op {
			case DW_LNS_COPY:
				if !emit_row(res, &regs) do return false
			case DW_LNS_ADVANCE_PC:
				adv, ok_adv := br_read_uleb(&r)
				if !ok_adv do return false
				advance_op_and_pc(&res.header, &regs, adv)
			case DW_LNS_ADVANCE_LINE:
				dl, ok_dl := br_read_sleb(&r)
				if !ok_dl do return false
				regs.line += dl
			case DW_LNS_SET_FILE:
				f, ok_f := br_read_uleb(&r)
				if !ok_f do return false
				regs.file = f
			case DW_LNS_SET_COLUMN:
				col, ok_c := br_read_uleb(&r)
				if !ok_c do return false
				regs.column = col
			case DW_LNS_NEGATE_STMT:
				regs.is_stmt = !regs.is_stmt
			case DW_LNS_SET_BASIC_BLOCK:
				regs.basic_block = true
			case DW_LNS_CONST_ADD_PC:
				adj := u32(255 - res.header.opcode_base)
				op_adv := adj / u32(res.header.line_range)
				advance_op_and_pc(&res.header, &regs, op_adv)
			case DW_LNS_FIXED_ADVANCE_PC:
				adv16, ok_16 := br_read_u16_le(&r)
				if !ok_16 do return false
				regs.address += u32(adv16)
				regs.op_index = 0
			case DW_LNS_SET_PROLOGUE_END:
				regs.prologue_end = true
			case DW_LNS_SET_EPILOGUE_BEG:
				regs.epilogue_begin = true
			case DW_LNS_SET_ISA:
				isa, ok_isa := br_read_uleb(&r)
				if !ok_isa do return false
				regs.isa = isa
			case:
				// Unknown standard opcode: skip operand_count ULEB128 args per header table
				n_args: u8 = 0
				if int(op) < 16 do n_args = res.header.std_opcode_lens[op]
				for k: u8 = 0; k < n_args; k += 1 {
					_, ok_skip := br_read_uleb(&r)
					if !ok_skip do return false
				}
			}
		} else {
			// Special opcode
			res.spec_ops += 1
			adj := u32(op - res.header.opcode_base)
			lr := u32(res.header.line_range)
			op_adv := adj / lr
			line_inc := i32(res.header.line_base) + i32(adj % lr)

			advance_op_and_pc(&res.header, &regs, op_adv)
			regs.line += line_inc
			if !emit_row(res, &regs) do return false
		}
	}

	return true
}

// Binary-search PC lookup across non-decreasing address sequences in the decoded line matrix
lookup_pc_location :: proc "contextless" (res: ^LineProgramResult, pc: u32) -> SourceLoc {
	n := int(res.row_count)
	if n == 0 do return SourceLoc{found = false}

	// Find last row with row.address <= pc
	lo := 0
	hi := n - 1
	best := -1
	for lo <= hi {
		mid := lo + (hi - lo) / 2
		if res.rows[mid].address <= pc {
			best = mid
			lo = mid + 1
		} else {
			hi = mid - 1
		}
	}
	if best < 0 do return SourceLoc{found = false}

	// If the matching row is an end_sequence marker (exclusive end of sequence), pc is unmapped
	row := res.rows[best]
	if (row.flags & (1 << 2)) != 0 {
		return SourceLoc{found = false}
	}

	fhash: u64 = 0
	dhash: u64 = 0
	if row.file >= 1 && row.file <= res.header.file_count {
		fe := res.header.files[row.file - 1]
		fhash = fe.name_hash
		if fe.dir_idx >= 1 && fe.dir_idx <= res.header.dir_count {
			dhash = res.header.dirs[fe.dir_idx - 1].name_hash
		}
	}

	return SourceLoc{
		found         = true,
		file_idx      = row.file,
		file_hash     = fhash,
		dir_hash      = dhash,
		line          = row.line,
		column        = row.column,
		discriminator = row.discriminator,
		flags         = row.flags,
	}
}
