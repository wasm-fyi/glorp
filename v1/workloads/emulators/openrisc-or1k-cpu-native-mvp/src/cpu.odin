package main

Or1kCpu :: struct {
	gpr:            [32]u32,
	pc:             u32,
	next_pc:        u32,
	branch_pending: bool,
	spr:            SprFile,
	mem:            MemBus,
	halted:         bool,

	cycles:         u64,
	instructions:   u64,
	mac_ops:        u64,
	delay_slots:    u64,
	exceptions:     u64,
	timer_irqs:     u64,
}

cpu_reset :: proc "contextless" (c: ^Or1kCpu, entry_pc: u32) {
	for i := 0; i < 32; i += 1 {
		c.gpr[i] = 0
	}
	c.pc = entry_pc
	c.next_pc = entry_pc + 4
	c.branch_pending = false
	c.halted = false
	c.cycles = 0
	c.instructions = 0
	c.mac_ops = 0
	c.delay_slots = 0
	c.exceptions = 0
	c.timer_irqs = 0
	spr_reset(&c.spr)
	mem_reset(&c.mem)
}

sext16 :: proc "contextless" (v: u32) -> u32 {
	return u32(i32(i16(u16(v & 0xFFFF))))
}

sext8 :: proc "contextless" (v: u32) -> u32 {
	return u32(i32(i8(u8(v & 0xFF))))
}

sext26 :: proc "contextless" (v: u32) -> u32 {
	x := v & 0x03FFFFFF
	if (x & 0x02000000) != 0 {
		x |= 0xFC000000
	}
	return x
}

set_flag :: proc "contextless" (c: ^Or1kCpu, cond: bool) {
	if cond {
		c.spr.sr |= SR_F
	} else {
		c.spr.sr &= ~SR_F
	}
}

raise_exception :: proc "contextless" (c: ^Or1kCpu, vec: u32, epcr: u32, eear: u32) {
	c.exceptions += 1
	c.spr.esr0 = c.spr.sr
	c.spr.epcr0 = epcr
	c.spr.eear0 = eear
	c.spr.sr = (c.spr.sr & ~(SR_TEE | SR_IEE)) | SR_SM | SR_FO
	c.pc = vec
	c.next_pc = vec + 4
	c.branch_pending = false
}

mac_acc :: proc "contextless" (c: ^Or1kCpu, delta: i64) {
	c.mac_ops += 1
	cur := i64((u64(c.spr.machi) << 32) | u64(c.spr.maclo))
	sum := u64(cur + delta)
	c.spr.maclo = u32(sum & 0xFFFFFFFF)
	c.spr.machi = u32(sum >> 32)
}

mac_acc_u :: proc "contextless" (c: ^Or1kCpu, delta: u64) {
	c.mac_ops += 1
	cur := (u64(c.spr.machi) << 32) | u64(c.spr.maclo)
	sum := cur + delta
	c.spr.maclo = u32(sum & 0xFFFFFFFF)
	c.spr.machi = u32(sum >> 32)
}

eval_sf :: proc "contextless" (op5: u32, a: u32, b: u32) -> bool {
	switch op5 {
	case 0x0: return a == b
	case 0x1: return a != b
	case 0x2: return a > b
	case 0x3: return a >= b
	case 0x4: return a < b
	case 0x5: return a <= b
	case 0xA: return i32(a) > i32(b)
	case 0xB: return i32(a) >= i32(b)
	case 0xC: return i32(a) < i32(b)
	case 0xD: return i32(a) <= i32(b)
	}
	return false
}

ff1_u32 :: proc "contextless" (x: u32) -> u32 {
	if x == 0 { return 0 }
	for i: u32 = 0; i < 32; i += 1 {
		if ((x >> i) & 1) != 0 {
			return i + 1
		}
	}
	return 0
}

fl1_u32 :: proc "contextless" (x: u32) -> u32 {
	if x == 0 { return 0 }
	for i: i32 = 31; i >= 0; i -= 1 {
		if ((x >> u32(i)) & 1) != 0 {
			return u32(i) + 1
		}
	}
	return 0
}

cpu_step :: proc "contextless" (c: ^Or1kCpu) {
	if c.halted {
		return
	}

	cur_pc := c.pc
	in_delay := c.branch_pending
	c.branch_pending = false

	// Check pending Tick Timer & PIC interrupts (disabled while in branch delay slot)
	if !in_delay {
		if (c.spr.sr & SR_TEE) != 0 && (c.spr.ttmr & TTMR_IP) != 0 {
			c.timer_irqs += 1
			raise_exception(c, VEC_TICK_TIMER, cur_pc, 0)
			return
		}
		if (c.spr.sr & SR_IEE) != 0 && (c.spr.picsr & c.spr.picmr) != 0 {
			raise_exception(c, VEC_EXT_INT, cur_pc, 0)
			return
		}
	}

	instr, ok_fetch := mem_r32(&c.mem, cur_pc)
	if !ok_fetch {
		raise_exception(c, VEC_ALIGNMENT, cur_pc, cur_pc)
		return
	}

	c.cycles += 1
	c.instructions += 1
	tick_timer_step(&c.spr)

	next_pc_after := c.next_pc + 4
	c.pc = c.next_pc

	opc := instr >> 26
	rd := (instr >> 21) & 0x1F
	ra := (instr >> 16) & 0x1F
	rb := (instr >> 11) & 0x1F
	imm16 := instr & 0xFFFF
	simm := sext16(imm16)

	rav := c.gpr[ra]
	rbv := c.gpr[rb]
	rdv := c.gpr[rd]

	is_branch := false
	branch_target: u32 = 0

	switch opc {
	case 0x00: // l.j
		is_branch = true
		branch_target = cur_pc + (sext26(instr) << 2)
	case 0x01: // l.jal
		c.gpr[9] = cur_pc + 8
		is_branch = true
		branch_target = cur_pc + (sext26(instr) << 2)
	case 0x03: // l.bnf
		is_branch = true
		if (c.spr.sr & SR_F) == 0 {
			branch_target = cur_pc + (sext26(instr) << 2)
		} else {
			branch_target = next_pc_after
		}
	case 0x04: // l.bf
		is_branch = true
		if (c.spr.sr & SR_F) != 0 {
			branch_target = cur_pc + (sext26(instr) << 2)
		} else {
			branch_target = next_pc_after
		}
	case 0x05: // l.nop
		if imm16 == 1 {
			c.halted = true
		}
	case 0x06: // l.movhi / l.macrc
		if (instr & (1 << 16)) != 0 {
			// l.macrc
			c.gpr[rd] = c.spr.maclo
			c.spr.maclo = 0
			c.spr.machi = 0
		} else {
			c.gpr[rd] = imm16 << 16
		}
	case 0x08: // l.sys / l.trap
		sub := (instr >> 16) & 0x3FF
		if sub == 0 {
			raise_exception(c, VEC_SYSCALL, cur_pc + 4, 0)
			return
		} else {
			raise_exception(c, VEC_TRAP, cur_pc, 0)
			return
		}
	case 0x09: // l.rfe
		c.spr.sr = (c.spr.esr0 & ~u32(SR_FO)) | SR_FO
		c.pc = c.spr.epcr0
		c.next_pc = c.spr.epcr0 + 4
		c.branch_pending = false
		return
	case 0x11: // l.jr
		is_branch = true
		branch_target = rbv
	case 0x12: // l.jalr
		c.gpr[9] = cur_pc + 8
		is_branch = true
		branch_target = rbv
	case 0x13: // l.maci
		prod := i64(i32(rav)) * i64(i32(simm))
		mac_acc(c, prod)
	case 0x21: // l.lwz
		addr := rav + simm
		w, ok := mem_r32(&c.mem, addr)
		if !ok {
			raise_exception(c, VEC_ALIGNMENT, cur_pc, addr)
			return
		}
		c.gpr[rd] = w
	case 0x22: // l.lws
		addr := rav + simm
		w, ok := mem_r32(&c.mem, addr)
		if !ok {
			raise_exception(c, VEC_ALIGNMENT, cur_pc, addr)
			return
		}
		c.gpr[rd] = w
	case 0x23: // l.lbz
		addr := rav + simm
		b, ok := mem_r8(&c.mem, addr)
		if !ok {
			raise_exception(c, VEC_ALIGNMENT, cur_pc, addr)
			return
		}
		c.gpr[rd] = u32(b)
	case 0x24: // l.lbs
		addr := rav + simm
		b, ok := mem_r8(&c.mem, addr)
		if !ok {
			raise_exception(c, VEC_ALIGNMENT, cur_pc, addr)
			return
		}
		c.gpr[rd] = sext8(u32(b))
	case 0x25: // l.lhz
		addr := rav + simm
		h, ok := mem_r16(&c.mem, addr)
		if !ok {
			raise_exception(c, VEC_ALIGNMENT, cur_pc, addr)
			return
		}
		c.gpr[rd] = u32(h)
	case 0x26: // l.lhs
		addr := rav + simm
		h, ok := mem_r16(&c.mem, addr)
		if !ok {
			raise_exception(c, VEC_ALIGNMENT, cur_pc, addr)
			return
		}
		c.gpr[rd] = sext16(u32(h))
	case 0x27: // l.addi
		res := rav + simm
		c.gpr[rd] = res
	case 0x28: // l.addic
		cy: u32 = 1 if (c.spr.sr & SR_CY) != 0 else 0
		sum := u64(rav) + u64(simm) + u64(cy)
		c.gpr[rd] = u32(sum)
		if (sum >> 32) != 0 { c.spr.sr |= SR_CY } else { c.spr.sr &= ~SR_CY }
	case 0x29: // l.andi
		c.gpr[rd] = rav & imm16
	case 0x2A: // l.ori
		c.gpr[rd] = rav | imm16
	case 0x2B: // l.xori
		c.gpr[rd] = rav ~ simm
	case 0x2C: // l.muli
		c.gpr[rd] = u32(i32(rav) * i32(simm))
	case 0x2D: // l.mfspr
		spr_idx := rav | imm16
		c.gpr[rd] = spr_read(&c.spr, spr_idx)
	case 0x2E: // shift immediate
		sh := instr & 0x1F
		s_op := (instr >> 6) & 0x3
		switch s_op {
		case 0: c.gpr[rd] = rav << sh
		case 1: c.gpr[rd] = rav >> sh
		case 2: c.gpr[rd] = u32(i32(rav) >> sh)
		case 3: c.gpr[rd] = (rav >> sh) | (rav << ((32 - sh) & 31))
		}
	case 0x2F: // l.sf*i
		sf_op := (instr >> 21) & 0x1F
		set_flag(c, eval_sf(sf_op, rav, simm))
	case 0x30: // l.mtspr
		split_imm := ((instr >> 10) & 0xF800) | (instr & 0x07FF)
		spr_idx := rav | split_imm
		spr_write(&c.spr, spr_idx, rbv)
	case 0x31: // l.mac / l.msb / l.macu
		m_op := instr & 0xF
		if m_op == 1 {
			mac_acc(c, i64(i32(rav)) * i64(i32(rbv)))
		} else if m_op == 2 {
			mac_acc(c, -(i64(i32(rav)) * i64(i32(rbv))))
		} else if m_op == 3 {
			mac_acc_u(c, u64(rav) * u64(rbv))
		}
	case 0x35: // l.sw
		split_imm := ((instr >> 10) & 0xF800) | (instr & 0x07FF)
		addr := rav + sext16(split_imm)
		if !mem_w32(&c.mem, addr, rbv) {
			raise_exception(c, VEC_ALIGNMENT, cur_pc, addr)
			return
		}
	case 0x36: // l.sb
		split_imm := ((instr >> 10) & 0xF800) | (instr & 0x07FF)
		addr := rav + sext16(split_imm)
		if !mem_w8(&c.mem, addr, u8(rbv & 0xFF)) {
			raise_exception(c, VEC_ALIGNMENT, cur_pc, addr)
			return
		}
	case 0x37: // l.sh
		split_imm := ((instr >> 10) & 0xF800) | (instr & 0x07FF)
		addr := rav + sext16(split_imm)
		if !mem_w16(&c.mem, addr, u16(rbv & 0xFFFF)) {
			raise_exception(c, VEC_ALIGNMENT, cur_pc, addr)
			return
		}
	case 0x38: // ALU register-register
		alu_op := ((instr >> 4) & 0x30) | (instr & 0x0F)
		switch alu_op {
		case 0x00: c.gpr[rd] = rav + rbv
		case 0x01:
			cy: u32 = 1 if (c.spr.sr & SR_CY) != 0 else 0
			sum := u64(rav) + u64(rbv) + u64(cy)
			c.gpr[rd] = u32(sum)
			if (sum >> 32) != 0 { c.spr.sr |= SR_CY } else { c.spr.sr &= ~SR_CY }
		case 0x02: c.gpr[rd] = rav - rbv
		case 0x03: c.gpr[rd] = rav & rbv
		case 0x04: c.gpr[rd] = rav | rbv
		case 0x05: c.gpr[rd] = rav ~ rbv
		case 0x08: // l.sll / l.srl / l.sra / l.ror
			sub := (instr >> 6) & 3
			sh := rbv & 31
			switch sub {
			case 0: c.gpr[rd] = rav << sh
			case 1: c.gpr[rd] = rav >> sh
			case 2: c.gpr[rd] = u32(i32(rav) >> sh)
			case 3: c.gpr[rd] = (rav >> sh) | (rav << ((32 - sh) & 31))
			}
		case 0x0C: // l.exths / l.extbs / l.exthz / l.extbz
			sub := (instr >> 6) & 3
			switch sub {
			case 0: c.gpr[rd] = sext16(rav)
			case 1: c.gpr[rd] = sext8(rav)
			case 2: c.gpr[rd] = rav & 0xFFFF
			case 3: c.gpr[rd] = rav & 0xFF
			}
		case 0x0E: // l.cmov
			c.gpr[rd] = rav if (c.spr.sr & SR_F) != 0 else rbv
		case 0x0F: // l.ff1 / l.fl1
			if (instr & (1 << 8)) != 0 {
				c.gpr[rd] = fl1_u32(rav)
			} else {
				c.gpr[rd] = ff1_u32(rav)
			}
		case 0x36: c.gpr[rd] = u32(i32(rav) * i32(rbv)) // l.mul
		case 0x39: // l.div
			if i32(rbv) != 0 {
				c.gpr[rd] = u32(i32(rav) / i32(rbv))
			}
		case 0x3A: // l.divu
			if rbv != 0 {
				c.gpr[rd] = rav / rbv
			}
		case 0x3B: c.gpr[rd] = u32(u64(rav) * u64(rbv)) // l.mulu
		}
	case 0x39: // l.sf* register
		sf_op := (instr >> 21) & 0x1F
		set_flag(c, eval_sf(sf_op, rav, rbv))
	}

	c.gpr[0] = 0
	if is_branch {
		c.branch_pending = true
		c.delay_slots += 1
		c.next_pc = branch_target
	} else {
		c.next_pc = next_pc_after
	}
	_ = rdv
}

cpu_run :: proc "contextless" (c: ^Or1kCpu, max_steps: u64) -> bool {
	for step: u64 = 0; step < max_steps; step += 1 {
		if c.halted {
			return true
		}
		cpu_step(c)
	}
	return c.halted
}
