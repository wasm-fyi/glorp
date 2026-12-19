package main

import "encoding/binary"

// ARM Condition codes
const (
	CondEQ uint32 = 0x0
	CondNE uint32 = 0x1
	CondCS uint32 = 0x2
	CondCC uint32 = 0x3
	CondMI uint32 = 0x4
	CondPL uint32 = 0x5
	CondHI uint32 = 0x8
	CondLS uint32 = 0x9
	CondGE uint32 = 0xA
	CondLT uint32 = 0xB
	CondGT uint32 = 0xC
	CondLE uint32 = 0xD
	CondAL uint32 = 0xE
)

// ARM instruction encoders
func armDPImm(cond, op, s, rn, rd, rot, imm uint32) uint32 {
	return (cond << 28) | (1 << 25) | (op << 21) | (s << 20) | (rn << 16) | (rd << 12) | ((rot & 0xF) << 8) | (imm & 0xFF)
}

func armDPReg(cond, op, s, rn, rd, shiftAmt, shiftType, rm uint32) uint32 {
	return (cond << 28) | (op << 21) | (s << 20) | (rn << 16) | (rd << 12) | ((shiftAmt & 0x1F) << 7) | ((shiftType & 3) << 5) | (rm & 0xF)
}

func armDPRegShift(cond, op, s, rn, rd, rs, shiftType, rm uint32) uint32 {
	return (cond << 28) | (op << 21) | (s << 20) | (rn << 16) | (rd << 12) | ((rs & 0xF) << 8) | ((shiftType & 3) << 5) | (1 << 4) | (rm & 0xF)
}

func armBranch(cond uint32, link bool, curPC, targetPC uint32) uint32 {
	off := (int32(targetPC) - int32(curPC+8)) >> 2
	l := uint32(0)
	if link {
		l = 1 << 24
	}
	return (cond << 28) | (0xA << 24) | l | (uint32(off) & 0x00FFFFFF)
}

func armBX(cond, rm uint32) uint32 {
	return (cond << 28) | 0x012FFF10 | (rm & 0xF)
}

func armLDRImm(cond, isLoad, isByte, pre, up, wb, rn, rd, imm12 uint32) uint32 {
	return (cond << 28) | (1 << 26) | (pre << 24) | (up << 23) | (isByte << 22) | (wb << 21) | (isLoad << 20) | (rn << 16) | (rd << 12) | (imm12 & 0xFFF)
}

func armLDRHImm(cond, isLoad, sh, pre, up, wb, rn, rd, imm8 uint32) uint32 {
	hi := (imm8 >> 4) & 0xF
	lo := imm8 & 0xF
	return (cond << 28) | (pre << 24) | (up << 23) | (1 << 22) | (wb << 21) | (isLoad << 20) | (rn << 16) | (rd << 12) | (hi << 8) | (1 << 7) | ((sh & 3) << 5) | (1 << 4) | lo
}

func armLDM(cond, isLoad, pre, up, sBit, wb, rn, rlist uint32) uint32 {
	return (cond << 28) | (4 << 25) | (pre << 24) | (up << 23) | (sBit << 22) | (wb << 21) | (isLoad << 20) | (rn << 16) | (rlist & 0xFFFF)
}

func armMulLong(cond, signed, acc, sBit, rdHi, rdLo, rs, rm uint32) uint32 {
	return (cond << 28) | (1 << 23) | (signed << 22) | (acc << 21) | (sBit << 20) | (rdHi << 16) | (rdLo << 12) | (rs << 8) | (9 << 4) | rm
}

func armSWP(cond, isByte, rn, rd, rm uint32) uint32 {
	return (cond << 28) | (1 << 24) | (isByte << 22) | (rn << 16) | (rd << 12) | (9 << 4) | rm
}

func armSWI(cond, comment uint32) uint32 {
	return (cond << 28) | (0xF << 24) | (comment & 0x00FFFFFF)
}

func armMRS(cond, useSPSR, rd uint32) uint32 {
	return (cond << 28) | (1 << 24) | (useSPSR << 22) | (0xF << 16) | (rd << 12)
}

func armMSRImm(cond, useSPSR, fields, rot, imm uint32) uint32 {
	return (cond << 28) | (0x32 << 20) | (useSPSR << 22) | (fields << 16) | (0xF << 12) | ((rot & 0xF) << 8) | (imm & 0xFF)
}

// Thumb 16-bit encoders
func thmShiftImm(op, imm5, rs, rd uint16) uint16 {
	return (op << 11) | ((imm5 & 0x1F) << 6) | ((rs & 7) << 3) | (rd & 7)
}

func thmAddSub(isImm, isSub, rnImm, rs, rd uint16) uint16 {
	return 0x1800 | (isImm << 10) | (isSub << 9) | ((rnImm & 7) << 6) | ((rs & 7) << 3) | (rd & 7)
}

func thmImm8(op, rd, imm8 uint16) uint16 {
	return 0x2000 | (op << 11) | ((rd & 7) << 8) | (imm8 & 0xFF)
}

func thmALU(op, rs, rd uint16) uint16 {
	return 0x4000 | ((op & 0xF) << 6) | ((rs & 7) << 3) | (rd & 7)
}

func thmBX(rs uint16) uint16 {
	h2 := (rs >> 3) & 1
	return 0x4700 | (h2 << 6) | ((rs & 7) << 3)
}

func thmLDRImm(isByte, isLoad, off5, rb, rd uint16) uint16 {
	return 0x6000 | (isByte << 12) | (isLoad << 11) | ((off5 & 0x1F) << 6) | ((rb & 7) << 3) | (rd & 7)
}

func thmLDRReg(isByte, isLoad, ro, rb, rd uint16) uint16 {
	op := (isLoad << 1) | isByte
	return 0x5000 | (op << 10) | ((ro & 7) << 6) | ((rb & 7) << 3) | (rd & 7)
}

func thmPush(lr uint16, rlist uint16) uint16 {
	return 0xB400 | (lr << 8) | (rlist & 0xFF)
}

func thmPop(pc uint16, rlist uint16) uint16 {
	return 0xBC00 | (pc << 8) | (rlist & 0xFF)
}

func thmBCond(cond uint16, curPC, targetPC uint32) uint16 {
	off := (int32(targetPC) - int32(curPC+4)) >> 1
	return 0xD000 | ((cond & 0xF) << 8) | uint16(off&0xFF)
}

func thmB(curPC, targetPC uint32) uint16 {
	off := (int32(targetPC) - int32(curPC+4)) >> 1
	return 0xE000 | uint16(off&0x7FF)
}

func thmSWI(comment uint16) uint16 {
	return 0xDF00 | (comment & 0xFF)
}

type romWriter struct {
	buf []byte
	pos uint32
}

func (w *romWriter) emit32(v uint32) {
	binary.LittleEndian.PutUint32(w.buf[w.pos:w.pos+4], v)
	w.pos += 4
}

func (w *romWriter) emit16(v uint16) {
	binary.LittleEndian.PutUint16(w.buf[w.pos:w.pos+2], v)
	w.pos += 2
}

// loadGBAProgram installs BIOS exception vectors (SWI/IRQ/FIQ handlers) and a multi-stage
// GBA ARM+Thumb benchmark cartridge into ROM + EWRAM compressed test stream.
func loadGBAProgram(cpu *ARM7CPU) {
	// -------------------------------------------------------------------------
	// 1. BIOS Exception Vectors & Handlers (0x00000000 .. 0x00000200)
	// -------------------------------------------------------------------------
	bios := &romWriter{buf: cpu.Bus.BIOS[:], pos: 0}
	// Vector table (0x00..0x1C)
	bios.emit32(armBranch(CondAL, false, 0x00, 0x00)) // 0x00 Reset
	bios.emit32(armBranch(CondAL, false, 0x04, 0x40)) // 0x04 UND -> 0x40
	bios.emit32(armBranch(CondAL, false, 0x08, 0x60)) // 0x08 SWI -> 0x60
	bios.emit32(armBranch(CondAL, false, 0x0C, 0x40)) // 0x0C PABT
	bios.emit32(armBranch(CondAL, false, 0x10, 0x40)) // 0x10 DABT
	bios.emit32(0xE1A00000)                           // 0x14 Reserved (NOP)
	bios.emit32(armBranch(CondAL, false, 0x18, 0xA0)) // 0x18 IRQ -> 0xA0
	bios.emit32(armBranch(CondAL, false, 0x1C, 0xE0)) // 0x1C FIQ -> 0xE0

	// UND handler @ 0x40: MOVS PC, LR
	bios.pos = 0x40
	bios.emit32(armDPReg(CondAL, 0xD, 1, 0, 15, 0, ShiftLSL, 14))

	// SWI handler @ 0x60 (runs in SVC mode with SP_svc / LR_svc / SPSR_svc!):
	// Computes deterministic Feistel mix of R0, R1 using barrel-shifter ROR & EOR,
	// increments SVC call counter in IWRAM[0x03000000], and returns via MOVS PC, LR.
	bios.pos = 0x60
	bios.emit32(armLDM(CondAL, 0, 1, 0, 0, 1, 13, (1<<2)|(1<<3))) // STMFD SP!, {R2, R3}
	// R2 = 0x03000000 (MOV R2, #3, ROR 8)
	bios.emit32(armDPImm(CondAL, 0xD, 0, 0, 2, 4, 0x03)) // 0x03 ROR 8 = 0x03000000
	bios.emit32(armLDRImm(CondAL, 1, 0, 1, 1, 0, 2, 3, 0))
	bios.emit32(armDPImm(CondAL, 0x4, 0, 3, 3, 0, 1))
	bios.emit32(armLDRImm(CondAL, 0, 0, 1, 1, 0, 2, 3, 0))
	// Mix R0 ^= (R1 ROR #7); R0 += (R0 LSL #3); R1 ^= (R0 LSR #5)
	bios.emit32(armDPReg(CondAL, 0x1, 0, 0, 0, 7, ShiftROR, 1))
	bios.emit32(armDPReg(CondAL, 0x4, 0, 0, 0, 3, ShiftLSL, 0))
	bios.emit32(armDPReg(CondAL, 0x1, 0, 1, 1, 5, ShiftLSR, 0))
	bios.emit32(armLDM(CondAL, 1, 0, 1, 0, 1, 13, (1<<2)|(1<<3))) // LDMFD SP!, {R2, R3}
	bios.emit32(armDPReg(CondAL, 0xD, 1, 0, 15, 0, ShiftLSL, 14)) // MOVS PC, LR (restores CPSR!)

	// IRQ handler @ 0xA0 (runs in IRQ mode with SP_irq / LR_irq / SPSR_irq!):
	// Saves {R0-R3}, acknowledges IF bit (0x0018), increments IWRAM[0x03000004] IRQ counter
	// and updates IWRAM[0x03000008] rolling IRQ hash, restores {R0-R3}, returns via SUBS PC, LR, #4!
	bios.pos = 0xA0
	bios.emit32(armLDM(CondAL, 0, 1, 0, 0, 1, 13, 0x000F)) // STMFD SP!, {R0-R3}
	// R0 = 0x04000200 (IE/IF base)
	bios.emit32(armDPImm(CondAL, 0xD, 0, 0, 0, 4, 0x04))  // 0x04000000
	bios.emit32(armDPImm(CondAL, 0xC, 0, 0, 0, 12, 0x02)) // |= 0x00000200
	bios.emit32(armDPImm(CondAL, 0xD, 0, 0, 1, 0, 0x18))  // ack TM0 & TM1
	bios.emit32(armLDRHImm(CondAL, 0, 1, 1, 1, 0, 0, 1, 2)) // STRH R1, [R0, #2] (RegIF)
	// Update IWRAM[0x03000004] count and IWRAM[0x03000008] rolling digest
	bios.emit32(armDPImm(CondAL, 0xD, 0, 0, 0, 4, 0x03)) // 0x03000000
	bios.emit32(armLDRImm(CondAL, 1, 0, 1, 1, 0, 0, 1, 4))
	bios.emit32(armDPImm(CondAL, 0x4, 0, 1, 1, 0, 1))
	bios.emit32(armLDRImm(CondAL, 0, 0, 1, 1, 0, 0, 1, 4))
	bios.emit32(armLDRImm(CondAL, 1, 0, 1, 1, 0, 0, 2, 8))
	bios.emit32(armDPReg(CondAL, 0x4, 0, 2, 2, 5, ShiftLSL, 1))
	bios.emit32(armDPReg(CondAL, 0x1, 0, 2, 2, 11, ShiftROR, 14)) // fold LR_irq into IRQ hash!
	bios.emit32(armLDRImm(CondAL, 0, 0, 1, 1, 0, 0, 2, 8))
	bios.emit32(armLDM(CondAL, 1, 0, 1, 0, 1, 13, 0x000F))        // LDMFD SP!, {R0-R3}
	bios.emit32(armDPImm(CondAL, 0x2, 1, 14, 15, 0, 4))           // SUBS PC, LR, #4

	// FIQ handler @ 0xE0 (runs in FIQ mode using private banked R8_fiq..R12_fiq with ZERO stack pushes!):
	// Demonstrates ARM7TDMI's signature fast-interrupt register bank: modifies R8..R12 directly without
	// saving them, writes R10 accumulator to IWRAM[0x0300000C], and returns via SUBS PC, LR, #4!
	bios.pos = 0xE0
	bios.emit32(armDPImm(CondAL, 0xD, 0, 0, 8, 4, 0x03))       // R8_fiq = 0x03000000
	bios.emit32(armDPImm(CondAL, 0x4, 0, 9, 9, 0, 1))          // R9_fiq++ (FIQ counter in banked reg!)
	bios.emit32(armDPReg(CondAL, 0x4, 0, 10, 10, 3, ShiftLSL, 9))
	bios.emit32(armDPReg(CondAL, 0x1, 0, 10, 10, 13, ShiftROR, 14)) // mix LR_fiq
	bios.emit32(armDPImm(CondAL, 0x4, 0, 11, 11, 0, 0x5A))
	bios.emit32(armDPReg(CondAL, 0x1, 0, 10, 12, 7, ShiftROR, 11))
	bios.emit32(armLDRImm(CondAL, 0, 0, 1, 1, 0, 8, 9, 12))    // IWRAM[0x0C] = R9_fiq
	bios.emit32(armLDRImm(CondAL, 0, 0, 1, 1, 0, 8, 12, 16))   // IWRAM[0x10] = R12_fiq
	bios.emit32(armDPImm(CondAL, 0x2, 1, 14, 15, 0, 4))        // SUBS PC, LR, #4

	// -------------------------------------------------------------------------
	// 2. Seed deterministic compressed LZ77/RLE payload in EWRAM (0x02000000)
	//    and 32-bit DSP input array in EWRAM (0x02010000)
	// -------------------------------------------------------------------------
	// Compressed packet stream at EWRAM[0x0000]:
	//   Each token byte:
	//     bit 7 == 0: literal run of (tok & 0x7F) + 1 bytes
	//     bit 7 == 1: RLE repeat of (tok & 0x7F) + 3 copies of next byte
	//   Terminator: 0x00
	pos := 0
	var rng uint32 = 0xA511E9B3
	nextRand := func() uint32 {
		rng ^= rng << 13
		rng ^= rng >> 17
		rng ^= rng << 5
		return rng
	}
	for blk := 0; blk < 280; blk++ {
		if (blk & 1) == 0 {
			litLen := int((nextRand() & 15) + 4) // 4..19 literals
			cpu.Bus.EWRAM[pos] = byte(litLen - 1)
			pos++
			for j := 0; j < litLen; j++ {
				cpu.Bus.EWRAM[pos] = byte(nextRand() & 0xFF)
				pos++
			}
		} else {
			repLen := int((nextRand() & 15) + 3) // 3..18 repeats
			cpu.Bus.EWRAM[pos] = byte(0x80 | (repLen - 3))
			pos++
			cpu.Bus.EWRAM[pos] = byte(nextRand() & 0xFF)
			pos++
		}
	}
	cpu.Bus.EWRAM[pos] = 0x00 // end-of-stream marker (special 0xFF) -> wait, 0x00 is litLen=1! Use 0xFF as sentinel!
	cpu.Bus.EWRAM[pos] = 0xFF

	// Seed 1024 signed 32-bit words at EWRAM[0x10000] for ARM DSP + Barrel-Shifter + SMULL/SMLAL kernel
	for i := 0; i < 1024; i++ {
		v := nextRand()
		binary.LittleEndian.PutUint32(cpu.Bus.EWRAM[0x10000+i*4:], v)
	}
	// Seed 128 signed 16-bit filter coefficients at EWRAM[0x14000] for LDRSH/LDRSB tests
	for i := 0; i < 128; i++ {
		v := uint16(nextRand())
		binary.LittleEndian.PutUint16(cpu.Bus.EWRAM[0x14000+i*2:], v)
	}

	// -------------------------------------------------------------------------
	// 3. GBA Cartridge ROM Program (0x08000000)
	// -------------------------------------------------------------------------
	rom := &romWriter{buf: cpu.Bus.ROM[:], pos: 0}
	const romBase uint32 = 0x08000000

	// ---- Entry @ 0x08000000 (ARM mode) ----
	// Configure Timer 0 (periodic IRQ every 64 cycles) & Timer 1 (periodic FIQ every 96 cycles)
	// R12 = 0x04000000 (IO Base)
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 12, 4, 0x04)) // MOV R12, #0x04000000
	// Timer 0 reload = 0xFFC0 (-64), ctrl = 0x00C2 (enable + IRQ, prescale 16 -> ~512 insns/IRQ)
	rom.emit32(armDPImm(CondAL, 0xF, 0, 0, 0, 0, 0x3F))     // MVN R0, #0x3F = 0xFFFFFFC0
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 1, 12, 0x01))    // R1 = 0x00000100
	rom.emit32(armDPReg(CondAL, 0x4, 0, 12, 2, 0, 0, 1))    // R2 = 0x04000100
	rom.emit32(armLDRHImm(CondAL, 0, 1, 1, 1, 0, 2, 0, 0))  // TM0CNT = 0xFFC0
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 0, 0, 0xC2))     // R0 = 0x00C2
	rom.emit32(armLDRHImm(CondAL, 0, 1, 1, 1, 0, 2, 0, 2))  // TM0CTRL = 0x00C2
	// Timer 1 reload = 0xFFA0 (-96), ctrl = 0x01C2 (enable + FIQ, prescale 16 -> ~768 insns/FIQ)
	rom.emit32(armDPImm(CondAL, 0xF, 0, 0, 0, 0, 0x5F))     // MVN R0, #0x5F = 0xFFFFFFA0
	rom.emit32(armLDRHImm(CondAL, 0, 1, 1, 1, 0, 2, 0, 4))  // TM1CNT = 0xFFA0
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 0, 0, 0xC2))     // R0 = 0xC2
	rom.emit32(armDPImm(CondAL, 0xC, 0, 0, 0, 12, 0x01))    // R0 |= 0x100 -> 0x01C2
	rom.emit32(armLDRHImm(CondAL, 0, 1, 1, 1, 0, 2, 0, 6))  // TM1CTRL = 0x01C2
	// Enable IE = 0x0018, IME = 1
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 1, 12, 0x02))    // R1 = 0x200
	rom.emit32(armDPReg(CondAL, 0x4, 0, 12, 2, 0, 0, 1))    // R2 = 0x04000200
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 0, 0, 0x18))     // IE = TM0 | TM1
	rom.emit32(armLDRHImm(CondAL, 0, 1, 1, 1, 0, 2, 0, 0))  // RegIE
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 0, 0, 1))        // IME = 1
	rom.emit32(armLDRHImm(CondAL, 0, 1, 1, 1, 0, 2, 0, 8))  // RegIME

	// Enable IRQ & FIQ in CPSR (MSR CPSR_c, #0x1F -> SYS mode, IRQ=0, FIQ=0)
	rom.emit32(armMSRImm(CondAL, 0, 1, 0, ModeSYS))

	// Put distinctive sentinel values in USR/SYS R8..R11 to verify FIQ banking never clobbers them!
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 8, 12, 0xA8))  // R8  = 0x0000A800
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 9, 12, 0xB9))  // R9  = 0x0000B900
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 10, 12, 0xCA)) // R10 = 0x0000CA00
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 11, 12, 0xDB)) // R11 = 0x0000DB00

	// ---- Stage A (ARM): 64-bit Fixed-Point DSP & Barrel-Shifter Kernel ----
	// Iterates 4 outer rounds over 1024 words at EWRAM[0x10000], computing:
	//   - Signed 64-bit MAC via SMLAL (R4=lo, R5=hi)
	//   - Barrel-shifter carry-out chain (LSL, LSR, ASR, ROR, RRX with S-bit & ADC/SBC)
	//   - Conditional branchless clamp & abs (CMP, RSBMI, CMP, MOVGT)
	//   - Block load/store LDMIA / STMIA 4 words at a time + SWP atomic swap
	//   - Periodic SWI #0x01 into SVC mode
	//   - Writes transformed buffer to EWRAM[0x20000]
	// Register allocation:
	//   R0 = src ptr (0x02010000), R1 = dst ptr (0x02020000)
	//   R2 = coeff ptr (0x02014000), R3 = loop counter
	//   R4 = accLo, R5 = accHi, R6 = barrel-shift state, R7 = outer round counter
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 4, 0, 0x13)) // R4 = 0x13
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 5, 0, 0x37)) // R5 = 0x37
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 6, 0, 0x5A)) // R6 = 0x5A
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 7, 0, 8))    // R7 = 8 outer rounds

	outerLoopPC := romBase + rom.pos
	// R0 = 0x02010000, R1 = 0x02020000, R2 = 0x02014000, R3 = 256 (256 * 4 words = 1024 words)
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 0, 4, 0x02))  // 0x02000000
	rom.emit32(armDPImm(CondAL, 0xC, 0, 0, 0, 8, 0x01))  // |= 0x00010000
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 1, 4, 0x02))  // 0x02000000
	rom.emit32(armDPImm(CondAL, 0xC, 0, 0, 1, 8, 0x02))  // |= 0x00020000
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 2, 4, 0x02))  // 0x02000000
	rom.emit32(armDPImm(CondAL, 0xC, 0, 0, 2, 8, 0x01))  // |= 0x00010000
	rom.emit32(armDPImm(CondAL, 0xC, 0, 2, 2, 10, 0x04)) // |= 0x00004000 (0x04 ROR 20 = 0x4000)
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 3, 12, 0x01)) // R3 = 256 (0x01 ROR 24 = 0x100)

	innerLoopPC := romBase + rom.pos
	// Save {R8-R11} on stack? No, keep R8-R11 untouched as FIQ canary! Use stack for temp regs via STMFD/LDMFD?
	// Even better: load 4 words from [R0]! into IWRAM scratch, or use R12 + stack!
	// Let's push {R0, R1} or load directly via LDR post-increment and LDMIA into {R0..R3} using a helper!
	// Wait: we can use R12 as temp and LDR post-inc for 4 elements cleanly:
	// First load signed 16-bit coeff from [R2], #2 (modulo 256 bytes via BIC)
	rom.emit32(armLDRHImm(CondAL, 1, 3, 0, 1, 0, 2, 12, 2)) // LDRSH R12, [R2], #2
	// Keep R2 inside [0x02014000 .. 0x020140FE]
	rom.emit32(armDPImm(CondAL, 0xE, 0, 2, 2, 12, 0x01)) // BIC R2, R2, #0x100

	// Load 2 words from [R0], #4 via LDR + conditional execution + SMLAL + barrel shifter RRX
	rom.emit32(armLDRImm(CondAL, 1, 0, 0, 1, 0, 0, 14, 4)) // LDR R14, [R0], #4
	// Barrel-shift R14 with S-bit: MOVS R14, R14, ASR #3 (sets C_out!)
	rom.emit32(armDPReg(CondAL, 0xD, 1, 0, 14, 3, ShiftASR, 14))
	// ADCS R6, R6, R14, RRX (uses carry-out from ASR #3 into RRX!)
	rom.emit32(armDPReg(CondAL, 0x5, 1, 6, 6, 0, ShiftROR, 14))
	// Conditional branchless abs on R14: CMP R14, #0; RSBMI R14, R14, #0
	rom.emit32(armDPImm(CondAL, 0xA, 1, 14, 0, 0, 0))
	rom.emit32(armDPImm(CondMI, 0x3, 0, 14, 14, 0, 0))
	// SMLAL R4, R5, R14, R12 (64-bit signed multiply-accumulate into R5:R4!)
	rom.emit32(armMulLong(CondAL, 1, 1, 0, 5, 4, 12, 14))
	// Register-controlled barrel shift: EORS R6, R6, R4, ROR R7
	rom.emit32(armDPRegShift(CondAL, 0x1, 1, 6, 6, 7, ShiftROR, 4))
	// Store R6 to [R1], #4
	rom.emit32(armLDRImm(CondAL, 0, 0, 0, 1, 0, 1, 6, 4))

	// Load 2nd word, mix with SWP atomic swap against [R1, #-4]
	rom.emit32(armLDRImm(CondAL, 1, 0, 0, 1, 0, 0, 14, 4))
	rom.emit32(armDPReg(CondAL, 0x4, 1, 14, 14, 5, ShiftLSR, 5))
	rom.emit32(armDPImm(CondAL, 0x2, 0, 1, 1, 0, 4)) // R1 -= 4
	rom.emit32(armSWP(CondAL, 0, 1, 12, 14))         // SWP R12, R14, [R1]
	rom.emit32(armDPImm(CondAL, 0x4, 0, 1, 1, 0, 4)) // R1 += 4
	rom.emit32(armDPReg(CondAL, 0x1, 0, 6, 6, 11, ShiftROR, 12))
	rom.emit32(armLDRImm(CondAL, 0, 0, 0, 1, 0, 1, 6, 4))

	// Load 3rd & 4th words (consuming 4 words per inner iter)
	rom.emit32(armLDRImm(CondAL, 1, 0, 0, 1, 0, 0, 14, 4))
	rom.emit32(armDPReg(CondAL, 0x4, 0, 4, 4, 2, ShiftLSL, 14))
	rom.emit32(armLDRImm(CondAL, 0, 0, 0, 1, 0, 1, 4, 4))
	rom.emit32(armLDRImm(CondAL, 1, 0, 0, 1, 0, 0, 14, 4))
	rom.emit32(armDPReg(CondAL, 0x1, 0, 5, 5, 9, ShiftROR, 14))
	rom.emit32(armLDRImm(CondAL, 0, 0, 0, 1, 0, 1, 5, 4))

	// Decrement inner loop counter R3
	rom.emit32(armDPImm(CondAL, 0x2, 1, 3, 3, 0, 1))
	rom.emit32(armBranch(CondNE, false, romBase+rom.pos, innerLoopPC))

	// Invoke SWI #1 once per outer round (switches SYS -> SVC -> SYS!)
	rom.emit32(armDPReg(CondAL, 0xD, 0, 0, 0, 0, 0, 4)) // R0 = R4
	rom.emit32(armDPReg(CondAL, 0xD, 0, 0, 1, 0, 0, 5)) // R1 = R5
	rom.emit32(armSWI(CondAL, 1))
	rom.emit32(armDPReg(CondAL, 0x1, 0, 4, 4, 0, 0, 0)) // R4 ^= R0 (from SWI!)
	rom.emit32(armDPReg(CondAL, 0x1, 0, 5, 5, 0, 0, 1)) // R5 ^= R1 (from SWI!)

	// Trigger GBA DMA bulk copy from EWRAM[0x20000] -> EWRAM[0x10000] (1024 words = 4096 bytes)
	// so next round feeds back the transformed DSP buffer!
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 12, 4, 0x04)) // 0x04000000
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 0, 4, 0x02))
	rom.emit32(armDPImm(CondAL, 0xC, 0, 0, 0, 8, 0x02))  // SAD = 0x02020000
	rom.emit32(armLDRImm(CondAL, 0, 0, 1, 1, 0, 12, 0, 0xB0))
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 0, 4, 0x02))
	rom.emit32(armDPImm(CondAL, 0xC, 0, 0, 0, 8, 0x01))  // DAD = 0x02010000
	rom.emit32(armLDRImm(CondAL, 0, 0, 1, 1, 0, 12, 0, 0xB4))
	// DMACNT = 0x84000400 (enable | 32-bit | 1024 words)
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 0, 4, 0x84))  // 0x84000000
	rom.emit32(armDPImm(CondAL, 0xC, 0, 0, 0, 11, 0x01)) // 0x01 ROR 22 = 0x400 -> wait: 1 ROR 22 = 1<<10 = 0x400!
	rom.emit32(armLDRImm(CondAL, 0, 0, 1, 1, 0, 12, 0, 0xB8))

	// Outer loop R7--
	rom.emit32(armDPImm(CondAL, 0x2, 1, 7, 7, 0, 1))
	rom.emit32(armBranch(CondNE, false, romBase+rom.pos, outerLoopPC))

	// Save Stage A summary {R4, R5, R6} into IWRAM[0x03000100] via STMIA
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 0, 4, 0x03))
	rom.emit32(armDPImm(CondAL, 0xC, 0, 0, 0, 12, 0x01)) // 0x03000100
	rom.emit32(armLDM(CondAL, 0, 0, 1, 0, 1, 0, (1<<4)|(1<<5)|(1<<6)))

	// ---- Stage B: ARM -> Thumb Interworking via BX! ----
	// Call Thumb decompression + mixing routine at ROM offset 0x0400 (address 0x08000401 with Thumb bit 0 set!)
	// Pass R0 = 0x02000000 (compressed stream), R1 = 0x02028000 (decompressed output), R2 = 12 (iterations)
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 0, 4, 0x02)) // R0 = 0x02000000
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 1, 4, 0x02))
	rom.emit32(armDPImm(CondAL, 0xC, 0, 1, 1, 8, 0x02))  // 0x02020000
	rom.emit32(armDPImm(CondAL, 0xC, 0, 1, 1, 10, 0x08)) // 0x02028000 (0x08 ROR 20 = 0x8000)
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 2, 0, 12))    // R2 = 12 passes of Thumb decompression+mix

	// Set LR = return address right after BX (ARM mode, bit 0 == 0!)
	// Current instruction + 4*4 = return point
	retFromThumbAddr := romBase + rom.pos + 16
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 14, 4, 0x08))                           // R14 = 0x08000000
	rom.emit32(armDPImm(CondAL, 0xC, 0, 14, 14, 0, retFromThumbAddr&0xFF))         // |= low 8 bits
	rom.emit32(armDPImm(CondAL, 0xC, 0, 14, 14, 12, (retFromThumbAddr>>8)&0xFF))   // |= mid 8 bits
	// R3 = 0x08000401 (Thumb target)
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 3, 4, 0x08))  // 0x08000000
	// Wait: we emitted 3 instructions for R14, plus 3 for R3 + 1 for BX = 7 instructions = 28 bytes!
	// Let's rewind and compute retFromThumbAddr cleanly with exact offset!
	rom.pos -= 16
	retFromThumbAddr = romBase + rom.pos + 24 // 6 instructions: 3 for R14, 2 for R3, 1 for BX
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 14, 4, 0x08))
	rom.emit32(armDPImm(CondAL, 0xC, 0, 14, 14, 0, retFromThumbAddr&0xFF))
	rom.emit32(armDPImm(CondAL, 0xC, 0, 14, 14, 12, (retFromThumbAddr>>8)&0xFF))
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 3, 4, 0x08))  // 0x08000000
	rom.emit32(armDPImm(CondAL, 0xC, 0, 3, 3, 12, 0x04)) // |= 0x00000400
	// Wait: need bit 0 set on R3! Add #1 via ADD R3, R3, #1 -> 7 instructions total = 28 bytes.
	rom.pos -= 20
	retFromThumbAddr = romBase + rom.pos + 28
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 14, 4, 0x08))
	rom.emit32(armDPImm(CondAL, 0xC, 0, 14, 14, 0, retFromThumbAddr&0xFF))
	rom.emit32(armDPImm(CondAL, 0xC, 0, 14, 14, 12, (retFromThumbAddr>>8)&0xFF))
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 3, 4, 0x08))  // 0x08000000
	rom.emit32(armDPImm(CondAL, 0xC, 0, 3, 3, 12, 0x04)) // 0x08000400
	rom.emit32(armDPImm(CondAL, 0x4, 0, 3, 3, 0, 1))     // 0x08000401 (Thumb bit = 1!)
	rom.emit32(armBX(CondAL, 3))                         // BX R3 -> enters Thumb mode!

	// ---- Returned from Thumb @ retFromThumbAddr (ARM mode) ----
	// Store Thumb return checksum R0 and byte count R1 into IWRAM[0x03000110..0x03000114],
	// plus verify USR/SYS banked R8..R11 canary values into IWRAM[0x03000120..0x0300012C]!
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 2, 4, 0x03))
	rom.emit32(armDPImm(CondAL, 0xC, 0, 2, 2, 12, 0x01)) // 0x03000100
	rom.emit32(armLDRImm(CondAL, 0, 0, 1, 1, 0, 2, 0, 0x10))
	rom.emit32(armLDRImm(CondAL, 0, 0, 1, 1, 0, 2, 1, 0x14))
	// Save R8..R11 via STMIA at 0x03000120
	rom.emit32(armDPImm(CondAL, 0x4, 0, 2, 2, 0, 0x20))
	rom.emit32(armLDM(CondAL, 0, 0, 1, 0, 1, 2, (1<<8)|(1<<9)|(1<<10)|(1<<11)))

	// Read CPSR via MRS into R0 and store at IWRAM[0x03000130]
	rom.emit32(armMRS(CondAL, 0, 0))
	rom.emit32(armLDRImm(CondAL, 0, 0, 1, 1, 0, 2, 0, 0))

	// Write 1 to RegHALT (0x04000300) to signal clean benchmark completion!
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 12, 4, 0x04))
	rom.emit32(armDPImm(CondAL, 0xC, 0, 12, 12, 12, 0x03)) // 0x04000300
	rom.emit32(armDPImm(CondAL, 0xD, 0, 0, 0, 0, 1))
	rom.emit32(armLDRHImm(CondAL, 0, 1, 1, 1, 0, 12, 0, 0))
	// Infinite safety spin in case halt checked next step
	rom.emit32(armBranch(CondAL, false, romBase+rom.pos, romBase+rom.pos))

	// -------------------------------------------------------------------------
	// 4. Thumb-16 Decompression & Stream Hash Kernel @ 0x08000400
	//    Input:  R0 = src stream (0x02000000), R1 = dst (0x02028000), R2 = passes
	//    Output: R0 = rolling 32-bit digest, R1 = total bytes decompressed
	//    Uses Thumb PUSH/POP, ALU (EOR/ADD/MUL/ROR/LSL), LDRB/STRB, SWI, B<cond>, BX LR!
	// -------------------------------------------------------------------------
	rom.pos = 0x0400
	// PUSH {R4-R7, LR}
	rom.emit16(thmPush(1, (1<<4)|(1<<5)|(1<<6)|(1<<7)))
	// Save original src/dst pointers on stack via PUSH {R0, R1}
	rom.emit16(thmPush(0, (1<<0)|(1<<1)))
	// R6 = rolling digest (init 0x81), R7 = total bytes written (0)
	rom.emit16(thmImm8(0, 6, 0x81)) // MOV R6, #0x81
	rom.emit16(thmImm8(0, 7, 0x00)) // MOV R7, #0

	thmPassLoop := romBase + rom.pos
	// Reload R0 = [SP, #0], R1 = [SP, #4] (Format 11 SP-relative loads!)
	rom.emit16(0x9800) // LDR R0, [SP, #0]
	rom.emit16(0x9901) // LDR R1, [SP, #4]

	thmTokenLoop := romBase + rom.pos
	// R3 = *R0++ (LDRB R3, [R0, #0]; ADD R0, #1)
	rom.emit16(thmLDRImm(1, 1, 0, 0, 3))
	rom.emit16(thmImm8(2, 0, 1))
	// Check sentinel 0xFF: CMP R3, #0xFF; BEQ thmPassDone (patched below)
	rom.emit16(thmImm8(1, 3, 0xFF))
	patchPassDone := rom.pos
	rom.emit16(0) // placeholder BEQ thmPassDone

	// Test bit 7 (RLE vs literal): LSR R4, R3, #7; CMP R4, #0; BNE thmRLE
	rom.emit16(thmShiftImm(1, 7, 3, 4)) // LSR R4, R3, #7
	rom.emit16(thmImm8(1, 4, 0))
	patchRLE := rom.pos
	rom.emit16(0) // placeholder BNE thmRLE

	// -- Literal run: count = R3 + 1 --
	rom.emit16(thmAddSub(1, 0, 1, 3, 3)) // ADD R3, R3, #1
	thmLitLoop := romBase + rom.pos
	rom.emit16(thmLDRImm(1, 1, 0, 0, 4))  // LDRB R4, [R0, #0]
	rom.emit16(thmImm8(2, 0, 1))          // ADD R0, #1
	rom.emit16(thmLDRImm(1, 0, 0, 1, 4))  // STRB R4, [R1, #0]
	rom.emit16(thmImm8(2, 1, 1))          // ADD R1, #1
	rom.emit16(thmImm8(2, 7, 1))          // ADD R7, #1
	// Mix byte into R6: EOR R6, R4; MOV R5, #167; MUL R6, R5; ROR R6, R5
	rom.emit16(thmALU(0x1, 4, 6))         // EOR R6, R4
	rom.emit16(thmImm8(0, 5, 167))        // MOV R5, #167
	rom.emit16(thmALU(0xD, 5, 6))         // MUL R6, R5
	rom.emit16(thmImm8(0, 5, 5))          // MOV R5, #5
	rom.emit16(thmALU(0x7, 5, 6))         // ROR R6, R5
	rom.emit16(thmAddSub(1, 1, 1, 3, 3))  // SUB R3, R3, #1
	rom.emit16(thmBCond(uint16(CondNE), romBase+rom.pos, thmLitLoop))
	rom.emit16(thmB(romBase+rom.pos, thmTokenLoop))

	// -- RLE run: count = (R3 & 0x7F) + 3, value = *R0++ --
	thmRLEPC := romBase + rom.pos
	// Patch BNE thmRLE
	binary.LittleEndian.PutUint16(rom.buf[patchRLE:], thmBCond(uint16(CondNE), romBase+patchRLE, thmRLEPC))
	rom.emit16(thmImm8(3, 3, 0x80))       // SUB R3, #0x80
	rom.emit16(thmAddSub(1, 0, 3, 3, 3))  // ADD R3, R3, #3
	rom.emit16(thmLDRImm(1, 1, 0, 0, 4))  // LDRB R4, [R0, #0]
	rom.emit16(thmImm8(2, 0, 1))          // ADD R0, #1
	thmRLELoop := romBase + rom.pos
	rom.emit16(thmLDRImm(1, 0, 0, 1, 4))  // STRB R4, [R1, #0]
	rom.emit16(thmImm8(2, 1, 1))          // ADD R1, #1
	rom.emit16(thmImm8(2, 7, 1))          // ADD R7, #1
	rom.emit16(thmALU(0x1, 4, 6))         // EOR R6, R4
	rom.emit16(thmShiftImm(0, 1, 6, 5))   // LSL R5, R6, #1
	rom.emit16(thmAddSub(0, 0, 5, 6, 6))  // ADD R6, R6, R5
	rom.emit16(thmAddSub(1, 1, 1, 3, 3))  // SUB R3, R3, #1
	rom.emit16(thmBCond(uint16(CondNE), romBase+rom.pos, thmRLELoop))
	rom.emit16(thmB(romBase+rom.pos, thmTokenLoop))

	// -- Pass done: call Thumb SWI #2 to mix R6 with SVC handler, decrement R2 --
	thmPassDonePC := romBase + rom.pos
	binary.LittleEndian.PutUint16(rom.buf[patchPassDone:], thmBCond(uint16(CondEQ), romBase+patchPassDone, thmPassDonePC))
	rom.emit16(thmAddSub(1, 0, 0, 6, 0)) // MOV R0, R6
	rom.emit16(thmAddSub(1, 0, 0, 7, 1)) // MOV R1, R7
	rom.emit16(thmSWI(2))                // Thumb SWI -> ARM SVC -> returns to Thumb!
	rom.emit16(thmALU(0x1, 0, 6))        // EOR R6, R0
	rom.emit16(thmAddSub(1, 1, 1, 2, 2)) // SUB R2, R2, #1
	rom.emit16(thmBCond(uint16(CondNE), romBase+rom.pos, thmPassLoop))

	// Epilogue: discard saved {R0, R1} (ADD SP, #8), move results to R0/R1, POP {R4-R7}, POP {R3} (saved LR), BX R3!
	rom.emit16(0xB002)                    // ADD SP, #8
	rom.emit16(thmAddSub(1, 0, 0, 6, 0))  // R0 = R6 (digest)
	rom.emit16(thmAddSub(1, 0, 0, 7, 1))  // R1 = R7 (byte count)
	rom.emit16(thmPop(0, (1<<4)|(1<<5)|(1<<6)|(1<<7)))
	rom.emit16(thmPop(0, 1<<3))           // POP {R3} (original ARM LR with bit 0 = 0)
	rom.emit16(thmBX(3))                  // BX R3 -> switches Thumb back to ARM!

	// Reset PC to ROM entry and fill 3-stage pipeline now that ROM & BIOS are populated
	cpu.R[15] = 0x08000000
	cpu.FlushPipeline()
}
