module exec6809;
import cpu6809;
import addr6809;

fn char nz8(Cpu6809* cpu, char v) @inline {
	cpu.set_flag(cpu6809::CC_Z, v == 0);
	cpu.set_flag(cpu6809::CC_N, (v & 0x80) != 0);
	return v;
}

fn char nzv0_8(Cpu6809* cpu, char v) @inline {
	cpu.set_flag(cpu6809::CC_V, false);
	return nz8(cpu, v);
}

fn ushort nzv0_16(Cpu6809* cpu, ushort v) @inline {
	cpu.set_flag(cpu6809::CC_Z, v == 0);
	cpu.set_flag(cpu6809::CC_N, (v & 0x8000) != 0);
	cpu.set_flag(cpu6809::CC_V, false);
	return v;
}

fn char alu_add8(Cpu6809* cpu, char a, char b, bool with_carry) {
	uint c = (with_carry && (cpu.cc & cpu6809::CC_C) != 0) ? 1 : 0;
	uint sum = (uint)a + (uint)b + c;
	char res = (char)(sum & 0xFF);
	uint half = (uint)(a & 0x0F) + (uint)(b & 0x0F) + c;
	cpu.set_flag(cpu6809::CC_H, half > 0x0F);
	cpu.set_flag(cpu6809::CC_C, sum > 0xFF);
	cpu.set_flag(cpu6809::CC_V, (((a ^ res) & (b ^ res)) & 0x80) != 0);
	return nz8(cpu, res);
}

fn char alu_sub8(Cpu6809* cpu, char a, char b, bool with_borrow) {
	uint c = (with_borrow && (cpu.cc & cpu6809::CC_C) != 0) ? 1 : 0;
	int diff = (int)a - (int)b - (int)c;
	char res = (char)(diff & 0xFF);
	cpu.set_flag(cpu6809::CC_C, diff < 0);
	cpu.set_flag(cpu6809::CC_V, (((a ^ b) & (a ^ res)) & 0x80) != 0);
	return nz8(cpu, res);
}

fn ushort alu_add16(Cpu6809* cpu, ushort a, ushort b) {
	uint sum = (uint)a + (uint)b;
	ushort res = (ushort)(sum & 0xFFFF);
	cpu.set_flag(cpu6809::CC_C, sum > 0xFFFF);
	cpu.set_flag(cpu6809::CC_V, (((a ^ res) & (b ^ res)) & 0x8000) != 0);
	cpu.set_flag(cpu6809::CC_Z, res == 0);
	cpu.set_flag(cpu6809::CC_N, (res & 0x8000) != 0);
	return res;
}

fn ushort alu_sub16(Cpu6809* cpu, ushort a, ushort b) {
	int diff = (int)a - (int)b;
	ushort res = (ushort)(diff & 0xFFFF);
	cpu.set_flag(cpu6809::CC_C, diff < 0);
	cpu.set_flag(cpu6809::CC_V, (((a ^ b) & (a ^ res)) & 0x8000) != 0);
	cpu.set_flag(cpu6809::CC_Z, res == 0);
	cpu.set_flag(cpu6809::CC_N, (res & 0x8000) != 0);
	return res;
}

fn char rmw_op(Cpu6809* cpu, int subop, char v) {
	switch (subop) {
		case 0x0: // NEG
			cpu.set_flag(cpu6809::CC_C, v != 0);
			cpu.set_flag(cpu6809::CC_V, v == 0x80);
			return nz8(cpu, (char)(-(int)v));
		case 0x3: // COM
			cpu.set_flag(cpu6809::CC_C, true);
			return nzv0_8(cpu, ~v);
		case 0x4: // LSR
			cpu.set_flag(cpu6809::CC_C, (v & 0x01) != 0);
			return nz8(cpu, v >> 1);
		case 0x6: // ROR
			char cin = ((cpu.cc & cpu6809::CC_C) != 0) ? 0x80 : 0;
			cpu.set_flag(cpu6809::CC_C, (v & 0x01) != 0);
			return nz8(cpu, (v >> 1) | cin);
		case 0x7: // ASR
			cpu.set_flag(cpu6809::CC_C, (v & 0x01) != 0);
			return nz8(cpu, (char)((ichar)v >> 1));
		case 0x8: // ASL/LSL
			cpu.set_flag(cpu6809::CC_C, (v & 0x80) != 0);
			cpu.set_flag(cpu6809::CC_V, (((v ^ (v << 1)) & 0x80) != 0));
			return nz8(cpu, v << 1);
		case 0x9: // ROL
			char cin_l = ((cpu.cc & cpu6809::CC_C) != 0) ? 1 : 0;
			char res = (v << 1) | cin_l;
			cpu.set_flag(cpu6809::CC_C, (v & 0x80) != 0);
			cpu.set_flag(cpu6809::CC_V, (((v ^ res) & 0x80) != 0));
			return nz8(cpu, res);
		case 0xA: // DEC
			cpu.set_flag(cpu6809::CC_V, v == 0x80);
			return nz8(cpu, (char)(v - 1));
		case 0xC: // INC
			cpu.set_flag(cpu6809::CC_V, v == 0x7F);
			return nz8(cpu, (char)(v + 1));
		case 0xD: // TST
			return nzv0_8(cpu, v);
		case 0xF: // CLR
			cpu.set_flag(cpu6809::CC_C, false);
			cpu.set_flag(cpu6809::CC_V, false);
			cpu.set_flag(cpu6809::CC_Z, true);
			cpu.set_flag(cpu6809::CC_N, false);
			return 0;
		default:
			return v;
	}
}

fn ushort read_tfr_reg(Cpu6809* cpu, int code) {
	switch (code & 0x0F) {
		case 0x0: return cpu.d();
		case 0x1: return cpu.x;
		case 0x2: return cpu.y;
		case 0x3: return cpu.u;
		case 0x4: return cpu.s;
		case 0x5: return cpu.pc;
		case 0x8: return 0xFF00 | (ushort)cpu.a;
		case 0x9: return 0xFF00 | (ushort)cpu.b;
		case 0xA: return 0xFF00 | (ushort)cpu.cc;
		case 0xB: return 0xFF00 | (ushort)cpu.dp;
		default: return 0xFFFF;
	}
}

fn void write_tfr_reg(Cpu6809* cpu, int code, ushort v) {
	switch (code & 0x0F) {
		case 0x0: cpu.set_d(v);
		case 0x1: cpu.x = v;
		case 0x2: cpu.y = v;
		case 0x3: cpu.u = v;
		case 0x4: cpu.s = v;
		case 0x5: cpu.pc = v;
		case 0x8: cpu.a = (char)(v & 0xFF);
		case 0x9: cpu.b = (char)(v & 0xFF);
		case 0xA: cpu.cc = (char)(v & 0xFF);
		case 0xB: cpu.dp = (char)(v & 0xFF);
		default: break;
	}
}

fn void do_psh(Cpu6809* cpu, char mask, bool use_s) {
	if (use_s) {
		if (mask & 0x80) cpu.push_s16(cpu.pc);
		if (mask & 0x40) cpu.push_s16(cpu.u);
		if (mask & 0x20) cpu.push_s16(cpu.y);
		if (mask & 0x10) cpu.push_s16(cpu.x);
		if (mask & 0x08) cpu.push_s8(cpu.dp);
		if (mask & 0x04) cpu.push_s8(cpu.b);
		if (mask & 0x02) cpu.push_s8(cpu.a);
		if (mask & 0x01) cpu.push_s8(cpu.cc);
	} else {
		if (mask & 0x80) cpu.push_u16(cpu.pc);
		if (mask & 0x40) cpu.push_u16(cpu.s);
		if (mask & 0x20) cpu.push_u16(cpu.y);
		if (mask & 0x10) cpu.push_u16(cpu.x);
		if (mask & 0x08) cpu.push_u8(cpu.dp);
		if (mask & 0x04) cpu.push_u8(cpu.b);
		if (mask & 0x02) cpu.push_u8(cpu.a);
		if (mask & 0x01) cpu.push_u8(cpu.cc);
	}
}

fn void do_pul(Cpu6809* cpu, char mask, bool use_s) {
	if (use_s) {
		if (mask & 0x01) cpu.cc = cpu.pull_s8();
		if (mask & 0x02) cpu.a = cpu.pull_s8();
		if (mask & 0x04) cpu.b = cpu.pull_s8();
		if (mask & 0x08) cpu.dp = cpu.pull_s8();
		if (mask & 0x10) cpu.x = cpu.pull_s16();
		if (mask & 0x20) cpu.y = cpu.pull_s16();
		if (mask & 0x40) cpu.u = cpu.pull_s16();
		if (mask & 0x80) cpu.pc = cpu.pull_s16();
	} else {
		if (mask & 0x01) cpu.cc = cpu.pull_u8();
		if (mask & 0x02) cpu.a = cpu.pull_u8();
		if (mask & 0x04) cpu.b = cpu.pull_u8();
		if (mask & 0x08) cpu.dp = cpu.pull_u8();
		if (mask & 0x10) cpu.x = cpu.pull_u16();
		if (mask & 0x20) cpu.y = cpu.pull_u16();
		if (mask & 0x40) cpu.s = cpu.pull_u16();
		if (mask & 0x80) cpu.pc = cpu.pull_u16();
	}
}

fn bool eval_branch_cond(Cpu6809* cpu, int cond) {
	bool c = (cpu.cc & cpu6809::CC_C) != 0;
	bool v = (cpu.cc & cpu6809::CC_V) != 0;
	bool z = (cpu.cc & cpu6809::CC_Z) != 0;
	bool n = (cpu.cc & cpu6809::CC_N) != 0;
	switch (cond & 0x0F) {
		case 0x0: return true;                  // BRA
		case 0x1: return false;                 // BRN
		case 0x2: return !c && !z;              // BHI
		case 0x3: return c || z;                // BLS
		case 0x4: return !c;                    // BCC / BHS
		case 0x5: return c;                     // BCS / BLO
		case 0x6: return !z;                    // BNE
		case 0x7: return z;                     // BEQ
		case 0x8: return !v;                    // BVC
		case 0x9: return v;                     // BVS
		case 0xA: return !n;                    // BPL
		case 0xB: return n;                     // BMI
		case 0xC: return n == v;                // BGE
		case 0xD: return n != v;                // BLT
		case 0xE: return !z && (n == v);        // BGT
		case 0xF: return z || (n != v);         // BLE
		default: return false;
	}
}

fn void do_swi(Cpu6809* cpu, ushort vec, bool mask_fi) {
	cpu.cc |= cpu6809::CC_E;
	do_psh(cpu, 0xFF, true);
	if (mask_fi) {
		cpu.cc |= (cpu6809::CC_I | cpu6809::CC_F);
	}
	cpu.pc = cpu.read16(vec);
	cpu.cycles += 8;
}

fn void do_daa(Cpu6809* cpu) {
	uint cf = (cpu.cc & cpu6809::CC_C) ? 1 : 0;
	uint hf = (cpu.cc & cpu6809::CC_H) ? 1 : 0;
	uint msn = (uint)(cpu.a >> 4);
	uint lsn = (uint)(cpu.a & 0x0F);
	uint corr = 0;
	if (hf || lsn > 9) corr |= 0x06;
	if (cf || msn > 9 || (msn > 8 && lsn > 9)) corr |= 0x60;
	uint sum = (uint)cpu.a + corr;
	if (sum > 0xFF) cpu.set_flag(cpu6809::CC_C, true);
	cpu.a = nz8(cpu, (char)(sum & 0xFF));
}

fn void exec_page2(Cpu6809* cpu, char op2) {
	// Long branches 0x10 0x20..0x2F
	if (op2 >= 0x21 && op2 <= 0x2F) {
		short off = (short)cpu.fetch16();
		if (eval_branch_cond(cpu, (int)(op2 & 0x0F))) {
			cpu.pc = (ushort)((int)cpu.pc + (int)off);
			cpu.cycles += 1;
		}
		cpu.cycles += 5;
		return;
	}
	switch (op2) {
		case 0x3F: // SWI2
			do_swi(cpu, 0xFFF4, false);
		case 0x83: // CMPD imm
			alu_sub16(cpu, cpu.d(), cpu.fetch16());
		case 0x93: // CMPD dir
			alu_sub16(cpu, cpu.d(), cpu.read16(addr6809::ea_direct(cpu)));
		case 0xA3: // CMPD idx
			alu_sub16(cpu, cpu.d(), cpu.read16(addr6809::ea_indexed(cpu)));
		case 0xB3: // CMPD ext
			alu_sub16(cpu, cpu.d(), cpu.read16(addr6809::ea_extended(cpu)));

		case 0x8C: // CMPY imm
			alu_sub16(cpu, cpu.y, cpu.fetch16());
		case 0x9C: // CMPY dir
			alu_sub16(cpu, cpu.y, cpu.read16(addr6809::ea_direct(cpu)));
		case 0xAC: // CMPY idx
			alu_sub16(cpu, cpu.y, cpu.read16(addr6809::ea_indexed(cpu)));
		case 0xBC: // CMPY ext
			alu_sub16(cpu, cpu.y, cpu.read16(addr6809::ea_extended(cpu)));

		case 0x8E: // LDY imm
			cpu.y = nzv0_16(cpu, cpu.fetch16());
		case 0x9E: // LDY dir
			cpu.y = nzv0_16(cpu, cpu.read16(addr6809::ea_direct(cpu)));
		case 0xAE: // LDY idx
			cpu.y = nzv0_16(cpu, cpu.read16(addr6809::ea_indexed(cpu)));
		case 0xBE: // LDY ext
			cpu.y = nzv0_16(cpu, cpu.read16(addr6809::ea_extended(cpu)));

		case 0x9F: // STY dir
			cpu.write16(addr6809::ea_direct(cpu), nzv0_16(cpu, cpu.y));
		case 0xAF: // STY idx
			cpu.write16(addr6809::ea_indexed(cpu), nzv0_16(cpu, cpu.y));
		case 0xBF: // STY ext
			cpu.write16(addr6809::ea_extended(cpu), nzv0_16(cpu, cpu.y));

		case 0xCE: // LDS imm
			cpu.s = nzv0_16(cpu, cpu.fetch16());
		case 0xDE: // LDS dir
			cpu.s = nzv0_16(cpu, cpu.read16(addr6809::ea_direct(cpu)));
		case 0xEE: // LDS idx
			cpu.s = nzv0_16(cpu, cpu.read16(addr6809::ea_indexed(cpu)));
		case 0xFE: // LDS ext
			cpu.s = nzv0_16(cpu, cpu.read16(addr6809::ea_extended(cpu)));

		case 0xDF: // STS dir
			cpu.write16(addr6809::ea_direct(cpu), nzv0_16(cpu, cpu.s));
		case 0xEF: // STS idx
			cpu.write16(addr6809::ea_indexed(cpu), nzv0_16(cpu, cpu.s));
		case 0xFF: // STS ext
			cpu.write16(addr6809::ea_extended(cpu), nzv0_16(cpu, cpu.s));
		default:
			cpu.halted = true;
	}
}

fn void exec_page3(Cpu6809* cpu, char op3) {
	switch (op3) {
		case 0x3F: // SWI3
			do_swi(cpu, 0xFFF2, false);
		case 0x83: // CMPU imm
			alu_sub16(cpu, cpu.u, cpu.fetch16());
		case 0x93: // CMPU dir
			alu_sub16(cpu, cpu.u, cpu.read16(addr6809::ea_direct(cpu)));
		case 0xA3: // CMPU idx
			alu_sub16(cpu, cpu.u, cpu.read16(addr6809::ea_indexed(cpu)));
		case 0xB3: // CMPU ext
			alu_sub16(cpu, cpu.u, cpu.read16(addr6809::ea_extended(cpu)));

		case 0x8C: // CMPS imm
			alu_sub16(cpu, cpu.s, cpu.fetch16());
		case 0x9C: // CMPS dir
			alu_sub16(cpu, cpu.s, cpu.read16(addr6809::ea_direct(cpu)));
		case 0xAC: // CMPS idx
			alu_sub16(cpu, cpu.s, cpu.read16(addr6809::ea_indexed(cpu)));
		case 0xBC: // CMPS ext
			alu_sub16(cpu, cpu.s, cpu.read16(addr6809::ea_extended(cpu)));
		default:
			cpu.halted = true;
	}
}

fn char fetch_operand8(Cpu6809* cpu, int mode_grp) {
	switch (mode_grp) {
		case 0: return cpu.fetch8();
		case 1: return cpu.read8(addr6809::ea_direct(cpu));
		case 2: return cpu.read8(addr6809::ea_indexed(cpu));
		default: return cpu.read8(addr6809::ea_extended(cpu));
	}
}

fn ushort fetch_operand16(Cpu6809* cpu, int mode_grp) {
	switch (mode_grp) {
		case 0: return cpu.fetch16();
		case 1: return cpu.read16(addr6809::ea_direct(cpu));
		case 2: return cpu.read16(addr6809::ea_indexed(cpu));
		default: return cpu.read16(addr6809::ea_extended(cpu));
	}
}

fn ushort resolve_ea_123(Cpu6809* cpu, int mode_grp) {
	switch (mode_grp) {
		case 1: return addr6809::ea_direct(cpu);
		case 2: return addr6809::ea_indexed(cpu);
		default: return addr6809::ea_extended(cpu);
	}
}

fn bool step(Cpu6809* cpu) {
	if (cpu.halted) return false;
	char op = cpu.fetch8();
	cpu.instrs += 1;

	// Direct-page RMW 0x00..0x0F
	if (op <= 0x0F) {
		int sub = (int)(op & 0x0F);
		if (sub == 0x0E) { // JMP direct
			cpu.pc = addr6809::ea_direct(cpu);
			return true;
		}
		ushort ea = addr6809::ea_direct(cpu);
		char v = cpu.read8(ea);
		char r = rmw_op(cpu, sub, v);
		if (sub != 0x0D) cpu.write8(ea, r);
		return true;
	}

	// Page 2 / Page 3 / Inherent / Branches 0x10..0x3F
	if (op <= 0x3F) {
		if (op >= 0x20 && op <= 0x2F) {
			ichar off = (ichar)cpu.fetch8();
			if (eval_branch_cond(cpu, (int)(op & 0x0F))) {
				cpu.pc = (ushort)((int)cpu.pc + (int)off);
			}
			cpu.cycles += 2;
			return true;
		}
		switch (op) {
			case 0x10: exec_page2(cpu, cpu.fetch8());
			case 0x11: exec_page3(cpu, cpu.fetch8());
			case 0x12: cpu.cycles += 1; // NOP
			case 0x16: // LBRA
				short off = (short)cpu.fetch16();
				cpu.pc = (ushort)((int)cpu.pc + (int)off);
				cpu.cycles += 3;
			case 0x17: // LBSR
				short off = (short)cpu.fetch16();
				cpu.push_s16(cpu.pc);
				cpu.pc = (ushort)((int)cpu.pc + (int)off);
				cpu.cycles += 5;
			case 0x19: do_daa(cpu);
			case 0x1A: cpu.cc |= cpu.fetch8(); // ORCC
			case 0x1C: cpu.cc &= cpu.fetch8(); // ANDCC
			case 0x1D: // SEX
				cpu.a = (cpu.b & 0x80) ? 0xFF : 0x00;
				nz8(cpu, cpu.b);
				cpu.set_flag(cpu6809::CC_N, (cpu.b & 0x80) != 0);
			case 0x1E: // EXG
				char pb = cpu.fetch8();
				int r1 = (int)(pb >> 4);
				int r2 = (int)(pb & 0x0F);
				ushort v1 = read_tfr_reg(cpu, r1);
				ushort v2 = read_tfr_reg(cpu, r2);
				write_tfr_reg(cpu, r1, v2);
				write_tfr_reg(cpu, r2, v1);
				cpu.cycles += 6;
			case 0x1F: // TFR
				char pb = cpu.fetch8();
				int src = (int)(pb >> 4);
				int dst = (int)(pb & 0x0F);
				write_tfr_reg(cpu, dst, read_tfr_reg(cpu, src));
				cpu.cycles += 4;
			case 0x30: // LEAX
				cpu.x = addr6809::ea_indexed(cpu);
				cpu.set_flag(cpu6809::CC_Z, cpu.x == 0);
			case 0x31: // LEAY
				cpu.y = addr6809::ea_indexed(cpu);
				cpu.set_flag(cpu6809::CC_Z, cpu.y == 0);
			case 0x32: // LEAS
				cpu.s = addr6809::ea_indexed(cpu);
			case 0x33: // LEAU
				cpu.u = addr6809::ea_indexed(cpu);
			case 0x34: do_psh(cpu, cpu.fetch8(), true);
			case 0x35: do_pul(cpu, cpu.fetch8(), true);
			case 0x36: do_psh(cpu, cpu.fetch8(), false);
			case 0x37: do_pul(cpu, cpu.fetch8(), false);
			case 0x39: // RTS
				cpu.pc = cpu.pull_s16();
				cpu.cycles += 3;
			case 0x3A: // ABX
				cpu.x += (ushort)cpu.b;
				cpu.cycles += 1;
			case 0x3B: // RTI
				cpu.cc = cpu.pull_s8();
				if (cpu.cc & cpu6809::CC_E) {
					cpu.a = cpu.pull_s8();
					cpu.b = cpu.pull_s8();
					cpu.dp = cpu.pull_s8();
					cpu.x = cpu.pull_s16();
					cpu.y = cpu.pull_s16();
					cpu.u = cpu.pull_s16();
				}
				cpu.pc = cpu.pull_s16();
			case 0x3D: // MUL
				ushort prod = (ushort)cpu.a * (ushort)cpu.b;
				cpu.set_d(prod);
				cpu.set_flag(cpu6809::CC_Z, prod == 0);
				cpu.set_flag(cpu6809::CC_C, (cpu.b & 0x80) != 0);
				cpu.cycles += 9;
			case 0x3F: // SWI
				do_swi(cpu, 0xFFFA, true);
			default:
				cpu.halted = true;
		}
		return !cpu.halted;
	}

	// Accumulator A/B & Indexed/Extended RMW 0x40..0x7F
	if (op <= 0x7F) {
		int sub = (int)(op & 0x0F);
		if (op <= 0x4F) {
			cpu.a = rmw_op(cpu, sub, cpu.a);
			cpu.cycles += 1;
		} else if (op <= 0x5F) {
			cpu.b = rmw_op(cpu, sub, cpu.b);
			cpu.cycles += 1;
		} else {
			ushort ea = (op <= 0x6F) ? addr6809::ea_indexed(cpu) : addr6809::ea_extended(cpu);
			if (sub == 0x0E) { // JMP
				cpu.pc = ea;
			} else {
				char v = cpu.read8(ea);
				char r = rmw_op(cpu, sub, v);
				if (sub != 0x0D) cpu.write8(ea, r);
			}
		}
		return !cpu.halted;
	}

	// General 8-bit/16-bit ALU & Load/Store 0x80..0xFF
	int mode_grp = (int)((op >> 4) & 0x03); // 0=Imm, 1=Dir, 2=Idx, 3=Ext
	int low = (int)(op & 0x0F);
	bool is_b_or_uy = (op >= 0xC0);

	// Handle BSR separately (0x8D)
	if (op == 0x8D) {
		ichar off = (ichar)cpu.fetch8();
		cpu.push_s16(cpu.pc);
		cpu.pc = (ushort)((int)cpu.pc + (int)off);
		cpu.cycles += 4;
		return true;
	}

	switch (low) {
		case 0x0: // SUBA / SUBB
			char v = fetch_operand8(cpu, mode_grp);
			if (is_b_or_uy) { cpu.b = alu_sub8(cpu, cpu.b, v, false); }
			else { cpu.a = alu_sub8(cpu, cpu.a, v, false); }
		case 0x1: // CMPA / CMPB
			char v = fetch_operand8(cpu, mode_grp);
			if (is_b_or_uy) { alu_sub8(cpu, cpu.b, v, false); }
			else { alu_sub8(cpu, cpu.a, v, false); }
		case 0x2: // SBCA / SBCB
			char v = fetch_operand8(cpu, mode_grp);
			if (is_b_or_uy) { cpu.b = alu_sub8(cpu, cpu.b, v, true); }
			else { cpu.a = alu_sub8(cpu, cpu.a, v, true); }
		case 0x3: // SUBD / ADDD
			ushort v = fetch_operand16(cpu, mode_grp);
			if (is_b_or_uy) { cpu.set_d(alu_add16(cpu, cpu.d(), v)); }
			else { cpu.set_d(alu_sub16(cpu, cpu.d(), v)); }
		case 0x4: // ANDA / ANDB
			char v = fetch_operand8(cpu, mode_grp);
			if (is_b_or_uy) { cpu.b = nzv0_8(cpu, cpu.b & v); }
			else { cpu.a = nzv0_8(cpu, cpu.a & v); }
		case 0x5: // BITA / BITB
			char v = fetch_operand8(cpu, mode_grp);
			nzv0_8(cpu, (is_b_or_uy ? cpu.b : cpu.a) & v);
		case 0x6: // LDA / LDB
			char v = fetch_operand8(cpu, mode_grp);
			if (is_b_or_uy) { cpu.b = nzv0_8(cpu, v); }
			else { cpu.a = nzv0_8(cpu, v); }
		case 0x7: // STA / STB
			ushort ea = resolve_ea_123(cpu, mode_grp);
			cpu.write8(ea, nzv0_8(cpu, is_b_or_uy ? cpu.b : cpu.a));
		case 0x8: // EORA / EORB
			char v = fetch_operand8(cpu, mode_grp);
			if (is_b_or_uy) { cpu.b = nzv0_8(cpu, cpu.b ^ v); }
			else { cpu.a = nzv0_8(cpu, cpu.a ^ v); }
		case 0x9: // ADCA / ADCB
			char v = fetch_operand8(cpu, mode_grp);
			if (is_b_or_uy) { cpu.b = alu_add8(cpu, cpu.b, v, true); }
			else { cpu.a = alu_add8(cpu, cpu.a, v, true); }
		case 0xA: // ORA / ORB
			char v = fetch_operand8(cpu, mode_grp);
			if (is_b_or_uy) { cpu.b = nzv0_8(cpu, cpu.b | v); }
			else { cpu.a = nzv0_8(cpu, cpu.a | v); }
		case 0xB: // ADDA / ADDB
			char v = fetch_operand8(cpu, mode_grp);
			if (is_b_or_uy) { cpu.b = alu_add8(cpu, cpu.b, v, false); }
			else { cpu.a = alu_add8(cpu, cpu.a, v, false); }
		case 0xC: // CMPX / LDD
			ushort v = fetch_operand16(cpu, mode_grp);
			if (is_b_or_uy) { cpu.set_d(nzv0_16(cpu, v)); }
			else { alu_sub16(cpu, cpu.x, v); }
		case 0xD: // JSR / STD
			if (is_b_or_uy) {
				ushort ea = resolve_ea_123(cpu, mode_grp);
				cpu.write16(ea, nzv0_16(cpu, cpu.d()));
			} else {
				ushort ea = resolve_ea_123(cpu, mode_grp);
				cpu.push_s16(cpu.pc);
				cpu.pc = ea;
			}
		case 0xE: // LDX / LDU
			ushort v = fetch_operand16(cpu, mode_grp);
			if (is_b_or_uy) { cpu.u = nzv0_16(cpu, v); }
			else { cpu.x = nzv0_16(cpu, v); }
		case 0xF: // STX / STU
			ushort ea = resolve_ea_123(cpu, mode_grp);
			if (is_b_or_uy) { cpu.write16(ea, nzv0_16(cpu, cpu.u)); }
			else { cpu.write16(ea, nzv0_16(cpu, cpu.x)); }
		default:
			cpu.halted = true;
	}
	return !cpu.halted;
}

fn uint run(Cpu6809* cpu, uint max_instrs) {
	uint n = 0;
	while (n < max_instrs && step(cpu)) {
		n += 1;
	}
	return n;
}
