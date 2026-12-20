package main

// execARM decodes and executes a single 32-bit ARM instruction.
func (c *ARM7CPU) execARM(insn uint32) {
	cond := insn >> 28
	if !c.CheckCond(cond) {
		c.R[15] += 4
		c.Cycles += 1
		return
	}

	// Branch and Exchange (BX Rm): xxxx 0001 0010 1111 1111 1111 0001 Rm
	if (insn & 0x0FFFFFF0) == 0x012FFF10 {
		rm := insn & 0xF
		target := c.R[rm]
		if (target & 1) != 0 {
			c.CPSR |= FlagT
			c.R[15] = target &^ 1
		} else {
			c.CPSR &^= FlagT
			c.R[15] = target &^ 3
		}
		c.FlushPipeline()
		c.Cycles += 3
		return
	}

	opTop := (insn >> 25) & 7
	switch opTop {
	case 0:
		// Check Multiply, Long Multiply, Swap, Halfword/Signed transfer, PSR, DataProc(reg)
		if (insn & 0x0FC000F0) == 0x00000090 {
			c.execARMMul(insn)
			return
		}
		if (insn & 0x0F8000F0) == 0x00800090 {
			c.execARMMulLong(insn)
			return
		}
		if (insn & 0x0FB00FF0) == 0x01000090 {
			c.execARMSwap(insn)
			return
		}
		if (insn&0x00000090) == 0x00000090 && ((insn>>5)&3) != 0 {
			c.execARMHalfword(insn)
			return
		}
		if (insn & 0x0FBF0FFF) == 0x010F0000 {
			c.execARMMRS(insn)
			return
		}
		if (insn & 0x0FB0FFF0) == 0x0120F000 {
			c.execARMMSRReg(insn)
			return
		}
		c.execARMDataProc(insn)
		return

	case 1:
		// MSR immediate or Data Processing immediate
		if (insn & 0x0FB0F000) == 0x0320F000 {
			c.execARMMSRImm(insn)
			return
		}
		c.execARMDataProc(insn)
		return

	case 2, 3:
		// Single Data Transfer (LDR/STR/LDRB/STRB)
		if opTop == 3 && (insn&0x10) != 0 {
			// Undefined instruction exception
			c.EnterException(ModeUND, VecUND, c.R[15]-4, false)
			c.Cycles += 3
			return
		}
		c.execARMSingleTransfer(insn)
		return

	case 4:
		// Block Data Transfer (LDM/STM)
		c.execARMBlockTransfer(insn)
		return

	case 5:
		// Branch / Branch with Link (B / BL)
		if (insn & (1 << 24)) != 0 {
			c.R[14] = c.R[15] - 4
		}
		off := int32(insn<<8) >> 6 // sign-extend 24-bit signed offset and shift << 2
		c.R[15] = uint32(int32(c.R[15]) + off)
		c.FlushPipeline()
		c.Cycles += 3
		return

	case 7:
		// Software Interrupt (SWI)
		if (insn & 0x0F000000) == 0x0F000000 {
			c.SWICount++
			c.EnterException(ModeSVC, VecSWI, c.R[15]-4, false)
			c.Cycles += 3
			return
		}
	}

	c.R[15] += 4
	c.Cycles += 1
}

func (c *ARM7CPU) execARMDataProc(insn uint32) {
	isImm := (insn & (1 << 25)) != 0
	opcode := (insn >> 21) & 0xF
	sBit := (insn & (1 << 20)) != 0
	rn := (insn >> 16) & 0xF
	rd := (insn >> 12) & 0xF

	carryIn := (c.CPSR & FlagC) != 0
	var op2 uint32
	var shiftCarry bool
	extraPC := uint32(0)

	if isImm {
		imm := insn & 0xFF
		rot := ((insn >> 8) & 0xF) * 2
		if rot == 0 {
			op2 = imm
			shiftCarry = carryIn
		} else {
			op2 = (imm >> rot) | (imm << (32 - rot))
			shiftCarry = (op2 & 0x80000000) != 0
		}
	} else {
		rm := insn & 0xF
		shiftType := (insn >> 5) & 3
		regShift := (insn & (1 << 4)) != 0
		if regShift {
			extraPC = 4
			rs := (insn >> 8) & 0xF
			rmVal := c.R[rm]
			if rm == 15 {
				rmVal += 4
			}
			op2, shiftCarry = barrelShiftReg(rmVal, shiftType, c.R[rs], carryIn)
			c.Cycles += 1
		} else {
			amount := (insn >> 7) & 0x1F
			op2, shiftCarry = barrelShiftImm(c.R[rm], shiftType, amount, carryIn)
		}
	}

	op1 := c.R[rn]
	if rn == 15 {
		op1 += extraPC
	}

	updateFlags := sBit && rd != 15
	var res uint32
	writeRd := true

	switch opcode {
	case 0x0: // AND
		res = op1 & op2
		if updateFlags {
			c.SetNZ(res)
			c.SetC(shiftCarry)
		}
	case 0x1: // EOR
		res = op1 ^ op2
		if updateFlags {
			c.SetNZ(res)
			c.SetC(shiftCarry)
		}
	case 0x2: // SUB
		res = c.aluSub(op1, op2, updateFlags)
	case 0x3: // RSB
		res = c.aluSub(op2, op1, updateFlags)
	case 0x4: // ADD
		res = c.aluAdd(op1, op2, updateFlags)
	case 0x5: // ADC
		res = c.aluAdc(op1, op2, updateFlags)
	case 0x6: // SBC
		res = c.aluSbc(op1, op2, updateFlags)
	case 0x7: // RSC
		res = c.aluSbc(op2, op1, updateFlags)
	case 0x8: // TST
		res = op1 & op2
		writeRd = false
		if sBit {
			c.SetNZ(res)
			c.SetC(shiftCarry)
		}
	case 0x9: // TEQ
		res = op1 ^ op2
		writeRd = false
		if sBit {
			c.SetNZ(res)
			c.SetC(shiftCarry)
		}
	case 0xA: // CMP
		c.aluSub(op1, op2, sBit)
		writeRd = false
	case 0xB: // CMN
		c.aluAdd(op1, op2, sBit)
		writeRd = false
	case 0xC: // ORR
		res = op1 | op2
		if updateFlags {
			c.SetNZ(res)
			c.SetC(shiftCarry)
		}
	case 0xD: // MOV
		res = op2
		if updateFlags {
			c.SetNZ(res)
			c.SetC(shiftCarry)
		}
	case 0xE: // BIC
		res = op1 &^ op2
		if updateFlags {
			c.SetNZ(res)
			c.SetC(shiftCarry)
		}
	case 0xF: // MVN
		res = ^op2
		if updateFlags {
			c.SetNZ(res)
			c.SetC(shiftCarry)
		}
	}

	if writeRd {
		if rd == 15 {
			if sBit {
				// Exception return: restore CPSR from SPSR (switches register bank!)
				spsr := c.GetSPSR()
				c.SwitchMode(spsr & ModeMask)
				c.CPSR = spsr
			}
			c.R[15] = res
			c.FlushPipeline()
			c.Cycles += 3
			return
		}
		c.R[rd] = res
	}

	c.R[15] += 4
	c.Cycles += 1
}

func (c *ARM7CPU) execARMMul(insn uint32) {
	accumulate := (insn & (1 << 21)) != 0
	sBit := (insn & (1 << 20)) != 0
	rd := (insn >> 16) & 0xF
	rn := (insn >> 12) & 0xF
	rs := (insn >> 8) & 0xF
	rm := insn & 0xF

	res := c.R[rm] * c.R[rs]
	if accumulate {
		res += c.R[rn]
		c.Cycles += 1
	}
	c.R[rd] = res
	if sBit {
		c.SetNZ(res)
	}
	c.R[15] += 4
	c.Cycles += 2
}

func (c *ARM7CPU) execARMMulLong(insn uint32) {
	signed := (insn & (1 << 22)) != 0
	accumulate := (insn & (1 << 21)) != 0
	sBit := (insn & (1 << 20)) != 0
	rdHi := (insn >> 16) & 0xF
	rdLo := (insn >> 12) & 0xF
	rs := (insn >> 8) & 0xF
	rm := insn & 0xF

	var res uint64
	if signed {
		res = uint64(int64(int32(c.R[rm])) * int64(int32(c.R[rs])))
	} else {
		res = uint64(c.R[rm]) * uint64(c.R[rs])
	}
	if accumulate {
		acc := (uint64(c.R[rdHi]) << 32) | uint64(c.R[rdLo])
		res += acc
		c.Cycles += 1
	}
	c.R[rdLo] = uint32(res)
	c.R[rdHi] = uint32(res >> 32)
	if sBit {
		c.CPSR &^= (FlagN | FlagZ)
		if (res & (1 << 63)) != 0 {
			c.CPSR |= FlagN
		}
		if res == 0 {
			c.CPSR |= FlagZ
		}
	}
	c.R[15] += 4
	c.Cycles += 3
}

func (c *ARM7CPU) execARMSwap(insn uint32) {
	isByte := (insn & (1 << 22)) != 0
	rn := (insn >> 16) & 0xF
	rd := (insn >> 12) & 0xF
	rm := insn & 0xF
	addr := c.R[rn]
	if isByte {
		old := uint32(c.Bus.Read8(addr))
		c.Bus.Write8(addr, byte(c.R[rm]))
		c.R[rd] = old
	} else {
		old := c.Bus.Read32Rotated(addr)
		c.Bus.Write32(addr, c.R[rm])
		c.R[rd] = old
	}
	c.R[15] += 4
	c.Cycles += 4
}

func (c *ARM7CPU) execARMMRS(insn uint32) {
	useSPSR := (insn & (1 << 22)) != 0
	rd := (insn >> 12) & 0xF
	if useSPSR {
		c.R[rd] = c.GetSPSR()
	} else {
		c.R[rd] = c.CPSR
	}
	c.R[15] += 4
	c.Cycles += 1
}

func (c *ARM7CPU) writePSR(useSPSR bool, maskBits uint32, val uint32) {
	var mask uint32
	if (maskBits & 1) != 0 {
		mask |= 0x000000FF
	}
	if (maskBits & 2) != 0 {
		mask |= 0x0000FF00
	}
	if (maskBits & 4) != 0 {
		mask |= 0x00FF0000
	}
	if (maskBits & 8) != 0 {
		mask |= 0xFF000000
	}
	if (c.CPSR & ModeMask) == ModeUSR {
		mask &= 0xFF000000 // User mode may only modify flags
	}
	if useSPSR {
		cur := c.GetSPSR()
		c.SetSPSR((cur &^ mask) | (val & mask))
	} else {
		newVal := (c.CPSR &^ mask) | (val & mask)
		if (mask & 0xFF) != 0 {
			c.SwitchMode(newVal & ModeMask)
		}
		c.CPSR = newVal
	}
}

func (c *ARM7CPU) execARMMSRReg(insn uint32) {
	useSPSR := (insn & (1 << 22)) != 0
	fields := (insn >> 16) & 0xF
	rm := insn & 0xF
	c.writePSR(useSPSR, fields, c.R[rm])
	c.R[15] += 4
	c.Cycles += 1
}

func (c *ARM7CPU) execARMMSRImm(insn uint32) {
	useSPSR := (insn & (1 << 22)) != 0
	fields := (insn >> 16) & 0xF
	imm := insn & 0xFF
	rot := ((insn >> 8) & 0xF) * 2
	val := (imm >> rot) | (imm << (32 - rot))
	c.writePSR(useSPSR, fields, val)
	c.R[15] += 4
	c.Cycles += 1
}

func (c *ARM7CPU) execARMSingleTransfer(insn uint32) {
	isRegOff := (insn & (1 << 25)) != 0
	preIdx := (insn & (1 << 24)) != 0
	addUp := (insn & (1 << 23)) != 0
	isByte := (insn & (1 << 22)) != 0
	writeBack := (insn & (1 << 21)) != 0
	isLoad := (insn & (1 << 20)) != 0
	rn := (insn >> 16) & 0xF
	rd := (insn >> 12) & 0xF

	var off uint32
	if !isRegOff {
		off = insn & 0xFFF
	} else {
		rm := insn & 0xF
		shiftType := (insn >> 5) & 3
		amount := (insn >> 7) & 0x1F
		off, _ = barrelShiftImm(c.R[rm], shiftType, amount, (c.CPSR&FlagC) != 0)
	}

	base := c.R[rn]
	var effAddr uint32
	if addUp {
		effAddr = base + off
	} else {
		effAddr = base - off
	}

	addr := base
	if preIdx {
		addr = effAddr
	}

	if isLoad {
		var val uint32
		if isByte {
			val = uint32(c.Bus.Read8(addr))
		} else {
			val = c.Bus.Read32Rotated(addr)
		}
		if (!preIdx || writeBack) && rn != rd {
			c.R[rn] = effAddr
		}
		if rd == 15 {
			c.R[15] = val &^ 3
			c.FlushPipeline()
			c.Cycles += 5
			return
		}
		c.R[rd] = val
		c.Cycles += 3
	} else {
		val := c.R[rd]
		if rd == 15 {
			val += 4 // ARM7TDMI STR PC stores PC+12
		}
		if isByte {
			c.Bus.Write8(addr, byte(val))
		} else {
			c.Bus.Write32(addr, val)
		}
		if !preIdx || writeBack {
			c.R[rn] = effAddr
		}
		c.Cycles += 2
	}
	c.R[15] += 4
}

func (c *ARM7CPU) execARMHalfword(insn uint32) {
	preIdx := (insn & (1 << 24)) != 0
	addUp := (insn & (1 << 23)) != 0
	isImm := (insn & (1 << 22)) != 0
	writeBack := (insn & (1 << 21)) != 0
	isLoad := (insn & (1 << 20)) != 0
	rn := (insn >> 16) & 0xF
	rd := (insn >> 12) & 0xF
	sh := (insn >> 5) & 3

	var off uint32
	if isImm {
		off = ((insn >> 4) & 0xF0) | (insn & 0xF)
	} else {
		off = c.R[insn&0xF]
	}

	base := c.R[rn]
	var effAddr uint32
	if addUp {
		effAddr = base + off
	} else {
		effAddr = base - off
	}

	addr := base
	if preIdx {
		addr = effAddr
	}

	if isLoad {
		var val uint32
		switch sh {
		case 1: // LDRH
			val = c.Bus.Read16Rotated(addr)
		case 2: // LDRSB (sign-extended 8-bit)
			val = uint32(int32(int8(c.Bus.Read8(addr))))
		case 3: // LDRSH (sign-extended 16-bit, or byte if unaligned)
			if (addr & 1) != 0 {
				val = uint32(int32(int8(c.Bus.Read8(addr))))
			} else {
				val = uint32(int32(int16(c.Bus.Read16(addr))))
			}
		}
		if (!preIdx || writeBack) && rn != rd {
			c.R[rn] = effAddr
		}
		if rd == 15 {
			c.R[15] = val &^ 3
			c.FlushPipeline()
			c.Cycles += 5
			return
		}
		c.R[rd] = val
		c.Cycles += 3
	} else {
		// STRH (sh == 1)
		val := uint16(c.R[rd])
		c.Bus.Write16(addr, val)
		if !preIdx || writeBack {
			c.R[rn] = effAddr
		}
		c.Cycles += 2
	}
	c.R[15] += 4
}

func (c *ARM7CPU) execARMBlockTransfer(insn uint32) {
	preIdx := (insn & (1 << 24)) != 0
	addUp := (insn & (1 << 23)) != 0
	sBit := (insn & (1 << 22)) != 0
	writeBack := (insn & (1 << 21)) != 0
	isLoad := (insn & (1 << 20)) != 0
	rn := (insn >> 16) & 0xF
	rlist := insn & 0xFFFF

	count := uint32(0)
	for i := uint32(0); i < 16; i++ {
		if (rlist & (1 << i)) != 0 {
			count++
		}
	}

	base := c.R[rn]
	var addr uint32
	var newBase uint32
	if addUp {
		newBase = base + count*4
		if preIdx {
			addr = base + 4
		} else {
			addr = base
		}
	} else {
		newBase = base - count*4
		if preIdx {
			addr = newBase
		} else {
			addr = newBase + 4
		}
	}

	loadPC := isLoad && (rlist&(1<<15)) != 0
	userBankTransfer := sBit && !loadPC
	savedMode := c.CPSR & ModeMask
	if userBankTransfer {
		c.SwitchMode(ModeUSR)
	}

	if isLoad {
		for i := uint32(0); i < 16; i++ {
			if (rlist & (1 << i)) != 0 {
				val := c.Bus.Read32(addr)
				c.R[i] = val
				addr += 4
			}
		}
		if userBankTransfer {
			c.SwitchMode(savedMode)
		}
		if writeBack && (rlist&(1<<rn)) == 0 {
			c.R[rn] = newBase
		}
		if loadPC {
			if sBit {
				spsr := c.GetSPSR()
				c.SwitchMode(spsr & ModeMask)
				c.CPSR = spsr
			}
			c.FlushPipeline()
			c.Cycles += uint64(count) + 4
			return
		}
		c.Cycles += uint64(count) + 2
	} else {
		for i := uint32(0); i < 16; i++ {
			if (rlist & (1 << i)) != 0 {
				val := c.R[i]
				if i == 15 {
					val += 4
				}
				c.Bus.Write32(addr, val)
				addr += 4
			}
		}
		if userBankTransfer {
			c.SwitchMode(savedMode)
		}
		if writeBack {
			c.R[rn] = newBase
		}
		c.Cycles += uint64(count) + 1
	}
	c.R[15] += 4
}
