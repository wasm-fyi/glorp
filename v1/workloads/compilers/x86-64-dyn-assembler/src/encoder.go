package main

import "encoding/binary"

type Reg uint8

const (
	RAX   Reg = 0
	RCX   Reg = 1
	RDX   Reg = 2
	RBX   Reg = 3
	RSP   Reg = 4
	RBP   Reg = 5
	RSI   Reg = 6
	RDI   Reg = 7
	R8    Reg = 8
	R9    Reg = 9
	R10   Reg = 10
	R11   Reg = 11
	R12   Reg = 12
	R13   Reg = 13
	R14   Reg = 14
	R15   Reg = 15
	NoReg Reg = 255
)

type CondCode uint8

const (
	CC_O  CondCode = 0x0
	CC_NO CondCode = 0x1
	CC_B  CondCode = 0x2
	CC_AE CondCode = 0x3
	CC_E  CondCode = 0x4
	CC_NE CondCode = 0x5
	CC_BE CondCode = 0x6
	CC_A  CondCode = 0x7
	CC_L  CondCode = 0xC
	CC_GE CondCode = 0xD
	CC_LE CondCode = 0xE
	CC_G  CondCode = 0xF
)

type MemOp struct {
	Base    Reg
	Index   Reg
	Scale   uint8 // 1, 2, 4, 8
	Disp    int32
	RipRel  bool
	LabelID int32 // >= 0 when RIP-relative to a label
}

func MemBaseDisp(base Reg, disp int32) MemOp {
	return MemOp{Base: base, Index: NoReg, Scale: 1, Disp: disp, LabelID: -1}
}

func MemSIB(base, index Reg, scale uint8, disp int32) MemOp {
	return MemOp{Base: base, Index: index, Scale: scale, Disp: disp, LabelID: -1}
}

func MemRipLabel(lbl int32) MemOp {
	return MemOp{Base: NoReg, Index: NoReg, Scale: 1, RipRel: true, LabelID: lbl}
}

const (
	MaxCodeBytes = 8192
	MaxLabels    = 128
	MaxFixups    = 256
)

type Fixup struct {
	PatchOff int32 // offset of the 4-byte rel32 field in Code
	LabelID  int32
}

type Assembler struct {
	Code       [MaxCodeBytes]byte
	Len        int32
	Labels     [MaxLabels]int32 // -1 if unbound
	NumLabels  int32
	Fixups     [MaxFixups]Fixup
	NumFixups  int32
	InsnCount  int32
}

func (a *Assembler) Reset() {
	a.Len = 0
	a.NumLabels = 0
	a.NumFixups = 0
	a.InsnCount = 0
}

func (a *Assembler) NewLabel() int32 {
	if a.NumLabels >= MaxLabels {
		return -1
	}
	id := a.NumLabels
	a.Labels[id] = -1
	a.NumLabels++
	return id
}

func (a *Assembler) BindLabel(id int32) {
	if id >= 0 && id < a.NumLabels {
		a.Labels[id] = a.Len
	}
}

func (a *Assembler) emit1(b byte) {
	if a.Len < MaxCodeBytes {
		a.Code[a.Len] = b
		a.Len++
	}
}

func (a *Assembler) emit32(v uint32) {
	if a.Len+4 <= MaxCodeBytes {
		binary.LittleEndian.PutUint32(a.Code[a.Len:a.Len+4], v)
		a.Len += 4
	}
}

func (a *Assembler) emit64(v uint64) {
	if a.Len+8 <= MaxCodeBytes {
		binary.LittleEndian.PutUint64(a.Code[a.Len:a.Len+8], v)
		a.Len += 8
	}
}

func (a *Assembler) emitREX(w, r, x, b bool) {
	var rex byte = 0x40
	if w {
		rex |= 0x08
	}
	if r {
		rex |= 0x04
	}
	if x {
		rex |= 0x02
	}
	if b {
		rex |= 0x01
	}
	if rex != 0x40 {
		a.emit1(rex)
	}
}

func (a *Assembler) emitModRM(mod, reg, rm byte) {
	a.emit1(((mod & 3) << 6) | ((reg & 7) << 3) | (rm & 7))
}

func (a *Assembler) emitSIB(scale uint8, index, base byte) {
	var ss byte
	switch scale {
	case 2:
		ss = 1
	case 4:
		ss = 2
	case 8:
		ss = 3
	default:
		ss = 0
	}
	a.emit1((ss << 6) | ((index & 7) << 3) | (base & 7))
}

func (a *Assembler) emitREXForRegMem(w bool, reg Reg, mem MemOp) {
	r := reg != NoReg && (reg&8) != 0
	x := mem.Index != NoReg && (mem.Index&8) != 0
	b := mem.Base != NoReg && (mem.Base&8) != 0
	a.emitREX(w, r, x, b)
}

func (a *Assembler) addFixup(patchOff, labelID int32) {
	if a.NumFixups < MaxFixups {
		a.Fixups[a.NumFixups] = Fixup{PatchOff: patchOff, LabelID: labelID}
		a.NumFixups++
	}
}

func (a *Assembler) emitModRM_Mem(regField byte, mem MemOp) {
	if mem.RipRel {
		a.emitModRM(0, regField&7, 5)
		patchOff := a.Len
		a.emit32(uint32(mem.Disp))
		if mem.LabelID >= 0 {
			a.addFixup(patchOff, mem.LabelID)
		}
		return
	}

	if mem.Base == NoReg && mem.Index == NoReg {
		// Absolute disp32 via SIB(0, 4, 5)
		a.emitModRM(0, regField&7, 4)
		a.emitSIB(1, 4, 5)
		a.emit32(uint32(mem.Disp))
		return
	}

	needSIB := mem.Index != NoReg || (mem.Base != NoReg && (mem.Base&7) == 4)

	var mod byte
	if mem.Base == NoReg {
		// [index*scale + disp32] uses mod=00, SIB base=5
		mod = 0
		a.emitModRM(0, regField&7, 4)
		a.emitSIB(mem.Scale, byte(mem.Index&7), 5)
		a.emit32(uint32(mem.Disp))
		return
	}

	if mem.Disp == 0 && (mem.Base&7) != 5 {
		mod = 0
	} else if mem.Disp >= -128 && mem.Disp <= 127 {
		mod = 1
	} else {
		mod = 2
	}

	if needSIB {
		a.emitModRM(mod, regField&7, 4)
		idxBits := byte(4)
		if mem.Index != NoReg {
			idxBits = byte(mem.Index & 7)
		}
		a.emitSIB(mem.Scale, idxBits, byte(mem.Base&7))
	} else {
		a.emitModRM(mod, regField&7, byte(mem.Base&7))
	}

	if mod == 1 {
		a.emit1(byte(int8(mem.Disp)))
	} else if mod == 2 {
		a.emit32(uint32(mem.Disp))
	}
}

func (a *Assembler) MovRR(dst, src Reg) {
	a.emitREX(true, (src&8) != 0, false, (dst&8) != 0)
	a.emit1(0x89)
	a.emitModRM(3, byte(src&7), byte(dst&7))
	a.InsnCount++
}

func (a *Assembler) MovRI64(dst Reg, imm uint64) {
	a.emitREX(true, false, false, (dst&8) != 0)
	a.emit1(0xB8 + byte(dst&7))
	a.emit64(imm)
	a.InsnCount++
}

func (a *Assembler) MovRI32(dst Reg, imm int32) {
	a.emitREX(true, false, false, (dst&8) != 0)
	a.emit1(0xC7)
	a.emitModRM(3, 0, byte(dst&7))
	a.emit32(uint32(imm))
	a.InsnCount++
}

func (a *Assembler) MovRM(dst Reg, mem MemOp) {
	a.emitREXForRegMem(true, dst, mem)
	a.emit1(0x8B)
	a.emitModRM_Mem(byte(dst&7), mem)
	a.InsnCount++
}

func (a *Assembler) MovMR(mem MemOp, src Reg) {
	a.emitREXForRegMem(true, src, mem)
	a.emit1(0x89)
	a.emitModRM_Mem(byte(src&7), mem)
	a.InsnCount++
}

func (a *Assembler) Lea(dst Reg, mem MemOp) {
	a.emitREXForRegMem(true, dst, mem)
	a.emit1(0x8D)
	a.emitModRM_Mem(byte(dst&7), mem)
	a.InsnCount++
}

func (a *Assembler) aluRR(opcode byte, dst, src Reg) {
	a.emitREX(true, (src&8) != 0, false, (dst&8) != 0)
	a.emit1(opcode)
	a.emitModRM(3, byte(src&7), byte(dst&7))
	a.InsnCount++
}

func (a *Assembler) AddRR(dst, src Reg) { a.aluRR(0x01, dst, src) }
func (a *Assembler) SubRR(dst, src Reg) { a.aluRR(0x29, dst, src) }
func (a *Assembler) XorRR(dst, src Reg) { a.aluRR(0x31, dst, src) }
func (a *Assembler) CmpRR(dst, src Reg) { a.aluRR(0x39, dst, src) }

func (a *Assembler) aluRI(subop byte, dst Reg, imm int32) {
	a.emitREX(true, false, false, (dst&8) != 0)
	if imm >= -128 && imm <= 127 {
		a.emit1(0x83)
		a.emitModRM(3, subop, byte(dst&7))
		a.emit1(byte(int8(imm)))
	} else {
		a.emit1(0x81)
		a.emitModRM(3, subop, byte(dst&7))
		a.emit32(uint32(imm))
	}
	a.InsnCount++
}

func (a *Assembler) AddRI(dst Reg, imm int32) { a.aluRI(0, dst, imm) }
func (a *Assembler) SubRI(dst Reg, imm int32) { a.aluRI(5, dst, imm) }
func (a *Assembler) CmpRI(dst Reg, imm int32) { a.aluRI(7, dst, imm) }

func (a *Assembler) ImulRR(dst, src Reg) {
	a.emitREX(true, (dst&8) != 0, false, (src&8) != 0)
	a.emit1(0x0F)
	a.emit1(0xAF)
	a.emitModRM(3, byte(dst&7), byte(src&7))
	a.InsnCount++
}

func (a *Assembler) ImulRRI(dst, src Reg, imm int32) {
	a.emitREX(true, (dst&8) != 0, false, (src&8) != 0)
	if imm >= -128 && imm <= 127 {
		a.emit1(0x6B)
		a.emitModRM(3, byte(dst&7), byte(src&7))
		a.emit1(byte(int8(imm)))
	} else {
		a.emit1(0x69)
		a.emitModRM(3, byte(dst&7), byte(src&7))
		a.emit32(uint32(imm))
	}
	a.InsnCount++
}

func (a *Assembler) Push(reg Reg) {
	a.emitREX(false, false, false, (reg&8) != 0)
	a.emit1(0x50 + byte(reg&7))
	a.InsnCount++
}

func (a *Assembler) Pop(reg Reg) {
	a.emitREX(false, false, false, (reg&8) != 0)
	a.emit1(0x58 + byte(reg&7))
	a.InsnCount++
}

func (a *Assembler) Ret() {
	a.emit1(0xC3)
	a.InsnCount++
}

func (a *Assembler) JmpLabel(lbl int32) {
	a.emit1(0xE9)
	off := a.Len
	a.emit32(0)
	a.addFixup(off, lbl)
	a.InsnCount++
}

func (a *Assembler) JccLabel(cc CondCode, lbl int32) {
	a.emit1(0x0F)
	a.emit1(0x80 | byte(cc))
	off := a.Len
	a.emit32(0)
	a.addFixup(off, lbl)
	a.InsnCount++
}

func (a *Assembler) CallLabel(lbl int32) {
	a.emit1(0xE8)
	off := a.Len
	a.emit32(0)
	a.addFixup(off, lbl)
	a.InsnCount++
}

func (a *Assembler) CallReg(reg Reg) {
	a.emitREX(false, false, false, (reg&8) != 0)
	a.emit1(0xFF)
	a.emitModRM(3, 2, byte(reg&7))
	a.InsnCount++
}

func (a *Assembler) PatchFixups() bool {
	for i := int32(0); i < a.NumFixups; i++ {
		f := a.Fixups[i]
		if f.LabelID < 0 || f.LabelID >= a.NumLabels {
			return false
		}
		target := a.Labels[f.LabelID]
		if target < 0 {
			return false
		}
		rel := target - (f.PatchOff + 4)
		binary.LittleEndian.PutUint32(a.Code[f.PatchOff:f.PatchOff+4], uint32(rel))
	}
	return true
}
