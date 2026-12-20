package main

type InsnFormat uint8

const (
	FmtR InsnFormat = iota
	FmtI
	FmtIShift
	FmtILoad
	FmtS
	FmtB
	FmtU
	FmtJ
)

type InsnSpec struct {
	Name   string
	Fmt    InsnFormat
	Opcode uint32
	Funct3 uint32
	Funct7 uint32
}

var rv32imTable = [...]InsnSpec{
	// R-type RV32I
	{"add", FmtR, 0x33, 0x0, 0x00},
	{"sub", FmtR, 0x33, 0x0, 0x20},
	{"sll", FmtR, 0x33, 0x1, 0x00},
	{"slt", FmtR, 0x33, 0x2, 0x00},
	{"sltu", FmtR, 0x33, 0x3, 0x00},
	{"xor", FmtR, 0x33, 0x4, 0x00},
	{"srl", FmtR, 0x33, 0x5, 0x00},
	{"sra", FmtR, 0x33, 0x5, 0x20},
	{"or", FmtR, 0x33, 0x6, 0x00},
	{"and", FmtR, 0x33, 0x7, 0x00},
	// R-type M extension
	{"mul", FmtR, 0x33, 0x0, 0x01},
	{"mulh", FmtR, 0x33, 0x1, 0x01},
	{"mulhsu", FmtR, 0x33, 0x2, 0x01},
	{"mulhu", FmtR, 0x33, 0x3, 0x01},
	{"div", FmtR, 0x33, 0x4, 0x01},
	{"divu", FmtR, 0x33, 0x5, 0x01},
	{"rem", FmtR, 0x33, 0x6, 0x01},
	{"remu", FmtR, 0x33, 0x7, 0x01},
	// I-type arithmetic
	{"addi", FmtI, 0x13, 0x0, 0x00},
	{"slti", FmtI, 0x13, 0x2, 0x00},
	{"sltiu", FmtI, 0x13, 0x3, 0x00},
	{"xori", FmtI, 0x13, 0x4, 0x00},
	{"ori", FmtI, 0x13, 0x6, 0x00},
	{"andi", FmtI, 0x13, 0x7, 0x00},
	{"jalr", FmtILoad, 0x67, 0x0, 0x00},
	// I-type shifts
	{"slli", FmtIShift, 0x13, 0x1, 0x00},
	{"srli", FmtIShift, 0x13, 0x5, 0x00},
	{"srai", FmtIShift, 0x13, 0x5, 0x20},
	// I-type loads
	{"lb", FmtILoad, 0x03, 0x0, 0x00},
	{"lh", FmtILoad, 0x03, 0x1, 0x00},
	{"lw", FmtILoad, 0x03, 0x2, 0x00},
	{"lbu", FmtILoad, 0x03, 0x4, 0x00},
	{"lhu", FmtILoad, 0x03, 0x5, 0x00},
	// S-type stores
	{"sb", FmtS, 0x23, 0x0, 0x00},
	{"sh", FmtS, 0x23, 0x1, 0x00},
	{"sw", FmtS, 0x23, 0x2, 0x00},
	// B-type branches
	{"beq", FmtB, 0x63, 0x0, 0x00},
	{"bne", FmtB, 0x63, 0x1, 0x00},
	{"blt", FmtB, 0x63, 0x4, 0x00},
	{"bge", FmtB, 0x63, 0x5, 0x00},
	{"bltu", FmtB, 0x63, 0x6, 0x00},
	{"bgeu", FmtB, 0x63, 0x7, 0x00},
	// U-type
	{"lui", FmtU, 0x37, 0x0, 0x00},
	{"auipc", FmtU, 0x17, 0x0, 0x00},
	// J-type
	{"jal", FmtJ, 0x6f, 0x0, 0x00},
}

func lookupInsn(mnem string) (InsnSpec, bool) {
	for i := 0; i < len(rv32imTable); i++ {
		if rv32imTable[i].Name == mnem {
			return rv32imTable[i], true
		}
	}
	return InsnSpec{}, false
}

var abiRegNames = [32]string{
	"zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2",
	"s0", "s1", "a0", "a1", "a2", "a3", "a4", "a5",
	"a6", "a7", "s2", "s3", "s4", "s5", "s6", "s7",
	"s8", "s9", "s10", "s11", "t3", "t4", "t5", "t6",
}

func parseReg(s string) (uint32, bool) {
	if s == "fp" {
		return 8, true
	}
	for i := 0; i < 32; i++ {
		if abiRegNames[i] == s {
			return uint32(i), true
		}
	}
	if len(s) >= 2 && s[0] == 'x' {
		v := 0
		for i := 1; i < len(s); i++ {
			c := s[i]
			if c < '0' || c > '9' {
				return 0, false
			}
			v = v*10 + int(c-'0')
		}
		if v >= 0 && v < 32 {
			return uint32(v), true
		}
	}
	return 0, false
}

func encodeR(opcode, rd, funct3, rs1, rs2, funct7 uint32) uint32 {
	return (funct7 << 25) | ((rs2 & 31) << 20) | ((rs1 & 31) << 15) |
		((funct3 & 7) << 12) | ((rd & 31) << 7) | (opcode & 0x7f)
}

func encodeI(opcode, rd, funct3, rs1 uint32, imm int32) uint32 {
	uimm := uint32(imm) & 0xfff
	return (uimm << 20) | ((rs1 & 31) << 15) | ((funct3 & 7) << 12) |
		((rd & 31) << 7) | (opcode & 0x7f)
}

func encodeS(opcode, funct3, rs1, rs2 uint32, imm int32) uint32 {
	uimm := uint32(imm) & 0xfff
	imm11_5 := (uimm >> 5) & 0x7f
	imm4_0 := uimm & 0x1f
	return (imm11_5 << 25) | ((rs2 & 31) << 20) | ((rs1 & 31) << 15) |
		((funct3 & 7) << 12) | (imm4_0 << 7) | (opcode & 0x7f)
}

func encodeB(opcode, funct3, rs1, rs2 uint32, offset int32) uint32 {
	u := uint32(offset)
	b12 := (u >> 12) & 1
	b10_5 := (u >> 5) & 0x3f
	b4_1 := (u >> 1) & 0xf
	b11 := (u >> 11) & 1
	return (b12 << 31) | (b10_5 << 25) | ((rs2 & 31) << 20) | ((rs1 & 31) << 15) |
		((funct3 & 7) << 12) | (b4_1 << 8) | (b11 << 7) | (opcode & 0x7f)
}

func encodeU(opcode, rd uint32, imm20 uint32) uint32 {
	return ((imm20 & 0xfffff) << 12) | ((rd & 31) << 7) | (opcode & 0x7f)
}

func encodeJ(opcode, rd uint32, offset int32) uint32 {
	u := uint32(offset)
	j20 := (u >> 20) & 1
	j10_1 := (u >> 1) & 0x3ff
	j11 := (u >> 11) & 1
	j19_12 := (u >> 12) & 0xff
	return (j20 << 31) | (j10_1 << 21) | (j11 << 20) | (j19_12 << 12) |
		((rd & 31) << 7) | (opcode & 0x7f)
}

// splitHiLo computes RISC-V %hi(addr) (upper 20 bits adjusted for signed 12-bit %lo)
// and signed 12-bit %lo(addr) such that (hi << 12) + lo == addr.
func splitHiLo(addr uint32) (uint32, int32) {
	hi := ((addr + 0x800) >> 12) & 0xfffff
	lo := int32(addr<<20) >> 20
	return hi, lo
}
