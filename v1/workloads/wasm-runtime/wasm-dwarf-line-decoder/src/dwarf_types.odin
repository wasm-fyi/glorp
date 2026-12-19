package main

// DWARF-4 Section 6.2.5.2 Standard Opcodes
DW_LNS_COPY             :: 1
DW_LNS_ADVANCE_PC       :: 2
DW_LNS_ADVANCE_LINE     :: 3
DW_LNS_SET_FILE         :: 4
DW_LNS_SET_COLUMN       :: 5
DW_LNS_NEGATE_STMT      :: 6
DW_LNS_SET_BASIC_BLOCK  :: 7
DW_LNS_CONST_ADD_PC     :: 8
DW_LNS_FIXED_ADVANCE_PC :: 9
DW_LNS_SET_PROLOGUE_END :: 10
DW_LNS_SET_EPILOGUE_BEG :: 11
DW_LNS_SET_ISA          :: 12

// DWARF-4 Section 6.2.5.3 Extended Opcodes
DW_LNE_END_SEQUENCE      :: 1
DW_LNE_SET_ADDRESS       :: 2
DW_LNE_DEFINE_FILE       :: 3
DW_LNE_SET_DISCRIMINATOR :: 4

MAX_DIRS :: 64
MAX_FILES :: 128
MAX_ROWS :: 2048
MAX_UNIT_BYTES :: 16384

DirEntry :: struct {
	name_len:  u32,
	name_hash: u64,
}

FileEntry :: struct {
	name_len:  u32,
	name_hash: u64,
	dir_idx:   u32,
	mtime:     u32,
	size:      u32,
}

LineHeader :: struct {
	unit_length:       u32,
	version:           u16,
	header_length:     u32,
	min_inst_len:      u8,
	max_ops_per_inst:  u8,
	default_is_stmt:   bool,
	line_base:         i8,
	line_range:        u8,
	opcode_base:       u8,
	std_opcode_lens:   [16]u8,
	dir_count:         u32,
	dirs:              [MAX_DIRS]DirEntry,
	file_count:        u32,
	files:             [MAX_FILES]FileEntry,
}

LineRegisters :: struct {
	address:        u32,
	op_index:       u32,
	file:           u32,
	line:           i32,
	column:         u32,
	is_stmt:        bool,
	basic_block:    bool,
	end_sequence:   bool,
	prologue_end:   bool,
	epilogue_begin: bool,
	isa:            u32,
	discriminator:  u32,
}

LineRow :: struct {
	address:        u32,
	op_index:       u32,
	file:           u32,
	line:           i32,
	column:         u32,
	flags:          u32, // packed is_stmt | basic_block | end_sequence | prologue_end | epilogue_begin
	isa:            u32,
	discriminator:  u32,
}

LineProgramResult :: struct {
	header:    LineHeader,
	rows:      [MAX_ROWS]LineRow,
	row_count: u32,
	seq_count: u32,
	std_ops:   u32,
	ext_ops:   u32,
	spec_ops:  u32,
}

SourceLoc :: struct {
	found:         bool,
	file_idx:      u32,
	file_hash:     u64,
	dir_hash:      u64,
	line:          i32,
	column:        u32,
	discriminator: u32,
	flags:         u32,
}
