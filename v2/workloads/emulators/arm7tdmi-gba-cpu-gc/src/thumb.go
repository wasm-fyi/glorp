package main

// execThumb decodes and executes a single 16-bit Thumb instruction (all 19 ARM7TDMI Thumb formats).
func (c *ARM7CPU) execThumb(insn uint16) {
	top3 := insn >> 13
	switch top3 {
	case 0:
		// Format 1 (Move shifted register) & Format 2 (Add/Subtract)
		op := (insn >> 11) & 3
		rd := uint32(insn & 7)
		rs := uint32((insn >> 3) & 7)
		if op == 3 {
			// Format 2: ADD/SUB Rd, Rs, Rn/imm3
			isImm := (insn & (1 << 10)) != 0
			isSub := (insn & (1 << 9)) != 0
			rnImm := uint32((insn >> 6) & 7)
			var op2 uint32
			if isImm {
				op2 = rnImm
			} else {
				op2 = c.R[rnImm]
			}
			if isSub {
				c.R[rd] = c.aluSub(c.R[rs], op2, true)
			} else {
				c.R[rd] = c.aluAdd(c.R[rs], op2, true)
			}
		} else {
			// Format 1: LSL/LSR/ASR Rd, Rs, #imm5
			imm := uint32((insn >> 6) & 0x1F)
			res, cout := barrelShiftImm(c.R[rs], uint32(op), imm, (c.CPSR&FlagC) != 0)
			c.R[rd] = res
			c.SetNZ(res)
			c.SetC(cout)
		}
		c.R[15] += 2
		c.Cycles += 1
		return

	case 1:
		// Format 3: MOV/CMP/ADD/SUB Rd, #imm8
		op := (insn >> 11) & 3
		rd := uint32((insn >> 8) & 7)
		imm := uint32(insn & 0xFF)
		switch op {
		case 0: // MOV
			c.R[rd] = imm
			c.SetNZ(imm)
		case 1: // CMP
			c.aluSub(c.R[rd], imm, true)
		case 2: // ADD
			c.R[rd] = c.aluAdd(c.R[rd], imm, true)
		case 3: // SUB
			c.R[rd] = c.aluSub(c.R[rd], imm, true)
		}
		c.R[15] += 2
		c.Cycles += 1
		return

	case 2:
		if (insn & 0xFC00) == 0x4000 {
			c.execThumbALU(insn)
			return
		}
		if (insn & 0xFC00) == 0x4400 {
			c.execThumbHiRegBX(insn)
			return
		}
		if (insn & 0xF800) == 0x4800 {
			// Format 6: PC-relative load LDR Rd, [PC, #imm8*4]
			rd := uint32((insn >> 8) & 7)
			imm := uint32(insn&0xFF) << 2
			addr := (c.R[15] &^ 3) + imm
			c.R[rd] = c.Bus.Read32(addr)
			c.R[15] += 2
			c.Cycles += 3
			return
		}
		// Format 7 & Format 8: Load/store register offset & sign-extended byte/halfword
		c.execThumbRegMem(insn)
		return

	case 3:
		// Format 9: Load/store with immediate offset (STR/LDR/STRB/LDRB)
		bFlag := (insn & (1 << 12)) != 0
		lFlag := (insn & (1 << 11)) != 0
		off := uint32((insn >> 6) & 0x1F)
		rb := uint32((insn >> 3) & 7)
		rd := uint32(insn & 7)
		if !bFlag {
			off <<= 2
		}
		addr := c.R[rb] + off
		if lFlag {
			if bFlag {
				c.R[rd] = uint32(c.Bus.Read8(addr))
			} else {
				c.R[rd] = c.Bus.Read32Rotated(addr)
			}
			c.Cycles += 3
		} else {
			if bFlag {
				c.Bus.Write8(addr, byte(c.R[rd]))
			} else {
				c.Bus.Write32(addr, c.R[rd])
			}
			c.Cycles += 2
		}
		c.R[15] += 2
		return

	case 4:
		if (insn & 0xF000) == 0x8000 {
			// Format 10: Load/store halfword (STRH/LDRH)
			lFlag := (insn & (1 << 11)) != 0
			off := uint32((insn>>6)&0x1F) << 1
			rb := uint32((insn >> 3) & 7)
			rd := uint32(insn & 7)
			addr := c.R[rb] + off
			if lFlag {
				c.R[rd] = c.Bus.Read16Rotated(addr)
				c.Cycles += 3
			} else {
				c.Bus.Write16(addr, uint16(c.R[rd]))
				c.Cycles += 2
			}
		} else {
			// Format 11: SP-relative load/store
			lFlag := (insn & (1 << 11)) != 0
			rd := uint32((insn >> 8) & 7)
			off := uint32(insn&0xFF) << 2
			addr := c.R[13] + off
			if lFlag {
				c.R[rd] = c.Bus.Read32Rotated(addr)
				c.Cycles += 3
			} else {
				c.Bus.Write32(addr, c.R[rd])
				c.Cycles += 2
			}
		}
		c.R[15] += 2
		return

	case 5:
		if (insn & 0xF000) == 0xA000 {
			// Format 12: Load address ADD Rd, PC/SP, #imm8*4
			useSP := (insn & (1 << 11)) != 0
			rd := uint32((insn >> 8) & 7)
			off := uint32(insn&0xFF) << 2
			if useSP {
				c.R[rd] = c.R[13] + off
			} else {
				c.R[rd] = (c.R[15] &^ 3) + off
			}
			c.R[15] += 2
			c.Cycles += 1
			return
		}
		if (insn & 0xFF00) == 0xB000 {
			// Format 13: Add offset to SP
			neg := (insn & (1 << 7)) != 0
			off := uint32(insn&0x7F) << 2
			if neg {
				c.R[13] -= off
			} else {
				c.R[13] += off
			}
			c.R[15] += 2
			c.Cycles += 1
			return
		}
		// Format 14: PUSH / POP
		c.execThumbPushPop(insn)
		return

	case 6:
		if (insn & 0xF000) == 0xC000 {
			// Format 15: Multiple load/store (STMIA / LDMIA)
			lFlag := (insn & (1 << 11)) != 0
			rb := uint32((insn >> 8) & 7)
			rlist := insn & 0xFF
			addr := c.R[rb]
			cnt := uint64(0)
			if lFlag {
				for i := uint32(0); i < 8; i++ {
					if (rlist & (1 << i)) != 0 {
						c.R[i] = c.Bus.Read32(addr)
						addr += 4
						cnt++
					}
				}
				if (rlist & (1 << rb)) == 0 {
					c.R[rb] = addr
				}
				c.Cycles += cnt + 2
			} else {
				for i := uint32(0); i < 8; i++ {
					if (rlist & (1 << i)) != 0 {
						c.Bus.Write32(addr, c.R[i])
						addr += 4
						cnt++
					}
				}
				c.R[rb] = addr
				c.Cycles += cnt + 1
			}
			c.R[15] += 2
			return
		}
		// Format 17: SWI (0xDFxx)
		if (insn & 0xFF00) == 0xDF00 {
			c.SWICount++
			c.EnterException(ModeSVC, VecSWI, c.R[15]-2, false)
			c.Cycles += 3
			return
		}
		// Format 16: Conditional branch B<cond>
		cond := uint32((insn >> 8) & 0xF)
		if c.CheckCond(cond) {
			off := int32(int8(insn&0xFF)) << 1
			c.R[15] = uint32(int32(c.R[15]) + off)
			c.FlushPipeline()
			c.Cycles += 3
			return
		}
		c.R[15] += 2
		c.Cycles += 1
		return

	case 7:
		if (insn & 0xF800) == 0xE000 {
			// Format 18: Unconditional branch B
			off := (int32(insn&0x7FF) << 21) >> 20
			c.R[15] = uint32(int32(c.R[15]) + off)
			c.FlushPipeline()
			c.Cycles += 3
			return
		}
		// Format 19: Long branch with link (BL prefix 0xF000 / suffix 0xF800)
		if (insn & 0xF800) == 0xF000 {
			hi := (int32(insn&0x7FF) << 21) >> 9
			c.R[14] = uint32(int32(c.R[15]) + hi)
			c.R[15] += 2
			c.Cycles += 1
			return
		}
		if (insn & 0xF800) == 0xF800 {
			lo := uint32(insn&0x7FF) << 1
			nextAddr := (c.R[15] - 2) | 1
			c.R[15] = (c.R[14] + lo) &^ 1
			c.R[14] = nextAddr
			c.FlushPipeline()
			c.Cycles += 3
			return
		}
	}

	c.R[15] += 2
	c.Cycles += 1
}

func (c *ARM7CPU) execThumbALU(insn uint16) {
	op := (insn >> 6) & 0xF
	rs := uint32((insn >> 3) & 7)
	rd := uint32(insn & 7)
	a := c.R[rd]
	b := c.R[rs]
	carryIn := (c.CPSR & FlagC) != 0

	switch op {
	case 0x0: // AND
		res := a & b
		c.R[rd] = res
		c.SetNZ(res)
	case 0x1: // EOR
		res := a ^ b
		c.R[rd] = res
		c.SetNZ(res)
	case 0x2: // LSL
		res, cout := barrelShiftReg(a, ShiftLSL, b, carryIn)
		c.R[rd] = res
		c.SetNZ(res)
		c.SetC(cout)
		c.Cycles += 1
	case 0x3: // LSR
		res, cout := barrelShiftReg(a, ShiftLSR, b, carryIn)
		c.R[rd] = res
		c.SetNZ(res)
		c.SetC(cout)
		c.Cycles += 1
	case 0x4: // ASR
		res, cout := barrelShiftReg(a, ShiftASR, b, carryIn)
		c.R[rd] = res
		c.SetNZ(res)
		c.SetC(cout)
		c.Cycles += 1
	case 0x5: // ADC
		c.R[rd] = c.aluAdc(a, b, true)
	case 0x6: // SBC
		c.R[rd] = c.aluSbc(a, b, true)
	case 0x7: // ROR
		res, cout := barrelShiftReg(a, ShiftROR, b, carryIn)
		c.R[rd] = res
		c.SetNZ(res)
		c.SetC(cout)
		c.Cycles += 1
	case 0x8: // TST
		c.SetNZ(a & b)
	case 0x9: // NEG
		c.R[rd] = c.aluSub(0, b, true)
	case 0xA: // CMP
		c.aluSub(a, b, true)
	case 0xB: // CMN
		c.aluAdd(a, b, true)
	case 0xC: // ORR
		res := a | b
		c.R[rd] = res
		c.SetNZ(res)
	case 0xD: // MUL
		res := a * b
		c.R[rd] = res
		c.SetNZ(res)
		c.Cycles += 2
	case 0xE: // BIC
		res := a &^ b
		c.R[rd] = res
		c.SetNZ(res)
	case 0xF: // MVN
		res := ^b
		c.R[rd] = res
		c.SetNZ(res)
	}
	c.R[15] += 2
	c.Cycles += 1
}

func (c *ARM7CPU) execThumbHiRegBX(insn uint16) {
	op := (insn >> 8) & 3
	h1 := (insn >> 7) & 1
	h2 := (insn >> 6) & 1
	rs := uint32(((insn >> 3) & 7) | (h2 << 3))
	rd := uint32((insn & 7) | (h1 << 3))

	switch op {
	case 0: // ADD
		res := c.R[rd] + c.R[rs]
		if rd == 15 {
			c.R[15] = res &^ 1
			c.FlushPipeline()
			c.Cycles += 3
			return
		}
		c.R[rd] = res
	case 1: // CMP
		c.aluSub(c.R[rd], c.R[rs], true)
	case 2: // MOV
		if rd == 15 {
			c.R[15] = c.R[rs] &^ 1
			c.FlushPipeline()
			c.Cycles += 3
			return
		}
		c.R[rd] = c.R[rs]
	case 3: // BX
		target := c.R[rs]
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
	c.R[15] += 2
	c.Cycles += 1
}

func (c *ARM7CPU) execThumbRegMem(insn uint16) {
	ro := uint32((insn >> 6) & 7)
	rb := uint32((insn >> 3) & 7)
	rd := uint32(insn & 7)
	addr := c.R[rb] + c.R[ro]

	if (insn & (1 << 9)) == 0 {
		// Format 7: STR/STRB/LDR/LDRB
		op := (insn >> 10) & 3
		switch op {
		case 0: // STR
			c.Bus.Write32(addr, c.R[rd])
			c.Cycles += 2
		case 1: // STRB
			c.Bus.Write8(addr, byte(c.R[rd]))
			c.Cycles += 2
		case 2: // LDR
			c.R[rd] = c.Bus.Read32Rotated(addr)
			c.Cycles += 3
		case 3: // LDRB
			c.R[rd] = uint32(c.Bus.Read8(addr))
			c.Cycles += 3
		}
	} else {
		// Format 8: STRH/LDSB/LDRH/LDSH
		op := (insn >> 10) & 3
		switch op {
		case 0: // STRH
			c.Bus.Write16(addr, uint16(c.R[rd]))
			c.Cycles += 2
		case 1: // LDSB (sign-extended byte)
			c.R[rd] = uint32(int32(int8(c.Bus.Read8(addr))))
			c.Cycles += 3
		case 2: // LDRH
			c.R[rd] = c.Bus.Read16Rotated(addr)
			c.Cycles += 3
		case 3: // LDSH (sign-extended halfword)
			if (addr & 1) != 0 {
				c.R[rd] = uint32(int32(int8(c.Bus.Read8(addr))))
			} else {
				c.R[rd] = uint32(int32(int16(c.Bus.Read16(addr))))
			}
			c.Cycles += 3
		}
	}
	c.R[15] += 2
}

func (c *ARM7CPU) execThumbPushPop(insn uint16) {
	isPop := (insn & (1 << 11)) != 0
	pclr := (insn & (1 << 8)) != 0
	rlist := insn & 0xFF
	cnt := uint64(0)

	if isPop {
		sp := c.R[13]
		for i := uint32(0); i < 8; i++ {
			if (rlist & (1 << i)) != 0 {
				c.R[i] = c.Bus.Read32(sp)
				sp += 4
				cnt++
			}
		}
		if pclr {
			pc := c.Bus.Read32(sp)
			sp += 4
			c.R[13] = sp
			c.R[15] = pc &^ 1
			c.FlushPipeline()
			c.Cycles += cnt + 5
			return
		}
		c.R[13] = sp
		c.Cycles += cnt + 2
	} else {
		sp := c.R[13]
		if pclr {
			sp -= 4
			c.Bus.Write32(sp, c.R[14])
			cnt++
		}
		for i := int(7); i >= 0; i-- {
			if (rlist & (1 << uint(i))) != 0 {
				sp -= 4
				c.Bus.Write32(sp, c.R[i])
				cnt++
			}
		}
		c.R[13] = sp
		c.Cycles += cnt + 1
	}
	c.R[15] += 2
}
