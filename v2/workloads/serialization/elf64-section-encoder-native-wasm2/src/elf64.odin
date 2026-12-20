package main

// ELF64 constants (System V ABI)
EI_NIDENT     :: 16
ELFMAG0       :: 0x7F
ELFMAG1       :: 'E'
ELFMAG2       :: 'L'
ELFMAG3       :: 'F'
ELFCLASS64    :: 2
ELFDATA2LSB   :: 1
EV_CURRENT    :: 1
ELFOSABI_NONE :: 0

ET_REL        :: 1
EM_X86_64     :: 62
EM_AARCH64    :: 183

// Section types
SHT_NULL     :: 0
SHT_PROGBITS :: 1
SHT_SYMTAB   :: 2
SHT_STRTAB   :: 3
SHT_RELA     :: 4
SHT_NOBITS   :: 8

// Section flags
SHF_WRITE     :: 0x1
SHF_ALLOC     :: 0x2
SHF_EXECINSTR :: 0x4
SHF_INFO_LINK :: 0x40

// Symbol bindings & types
STB_LOCAL  :: 0
STB_GLOBAL :: 1
STB_WEAK   :: 2

STT_NOTYPE  :: 0
STT_OBJECT  :: 1
STT_FUNC    :: 2
STT_SECTION :: 3
STT_FILE    :: 4

STV_DEFAULT :: 0
STV_HIDDEN  :: 2

SHN_UNDEF :: 0
SHN_ABS   :: 0xFFF1

// x86-64 relocations
R_X86_64_64    :: 1
R_X86_64_PC32  :: 2
R_X86_64_PLT32 :: 4

// AArch64 relocations
R_AARCH64_ADR_PREL_PG_HI21 :: 275
R_AARCH64_ADD_ABS_LO12_NC  :: 277
R_AARCH64_CALL26           :: 283

ELF64_EHDR_SIZE :: 64
ELF64_SHDR_SIZE :: 64
ELF64_SYM_SIZE  :: 24
ELF64_RELA_SIZE :: 24

elf64_st_info :: proc "contextless" (bind, typ: u8) -> u8 {
	return ((bind & 0xF) << 4) | (typ & 0xF)
}

elf64_r_info :: proc "contextless" (sym, typ: u32) -> u64 {
	return (u64(sym) << 32) | u64(typ)
}

put_u16_le :: proc "contextless" (buf: []u8, off: int, v: u16) {
	buf[off]   = u8(v & 0xFF)
	buf[off+1] = u8((v >> 8) & 0xFF)
}

put_u32_le :: proc "contextless" (buf: []u8, off: int, v: u32) {
	buf[off]   = u8(v & 0xFF)
	buf[off+1] = u8((v >> 8) & 0xFF)
	buf[off+2] = u8((v >> 16) & 0xFF)
	buf[off+3] = u8((v >> 24) & 0xFF)
}

put_u64_le :: proc "contextless" (buf: []u8, off: int, v: u64) {
	put_u32_le(buf, off, u32(v & 0xFFFFFFFF))
	put_u32_le(buf, off + 4, u32(v >> 32))
}

get_u16_le :: proc "contextless" (buf: []u8, off: int) -> u16 {
	return u16(buf[off]) | (u16(buf[off+1]) << 8)
}

get_u32_le :: proc "contextless" (buf: []u8, off: int) -> u32 {
	return u32(buf[off]) | (u32(buf[off+1]) << 8) | (u32(buf[off+2]) << 16) | (u32(buf[off+3]) << 24)
}

get_u64_le :: proc "contextless" (buf: []u8, off: int) -> u64 {
	lo := u64(get_u32_le(buf, off))
	hi := u64(get_u32_le(buf, off + 4))
	return lo | (hi << 32)
}
