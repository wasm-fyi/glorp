module addr6809;
import cpu6809;

fn ushort get_idx_reg(Cpu6809* cpu, int sel) @inline {
	switch (sel & 3) {
		case 0: return cpu.x;
		case 1: return cpu.y;
		case 2: return cpu.u;
		default: return cpu.s;
	}
}

fn void set_idx_reg(Cpu6809* cpu, int sel, ushort v) @inline {
	switch (sel & 3) {
		case 0: cpu.x = v;
		case 1: cpu.y = v;
		case 2: cpu.u = v;
		default: cpu.s = v;
	}
}

fn ushort ea_direct(Cpu6809* cpu) @inline {
	ushort off = (ushort)cpu.fetch8();
	cpu.cycles += 1;
	return ((ushort)cpu.dp << 8) | off;
}

fn ushort ea_extended(Cpu6809* cpu) @inline {
	cpu.cycles += 1;
	return cpu.fetch16();
}

fn ushort ea_indexed(Cpu6809* cpu) {
	char pb = cpu.fetch8();
	int reg_sel = (int)((pb >> 5) & 0x03);
	ushort r = get_idx_reg(cpu, reg_sel);

	// 5-bit constant offset (-16..+15)
	if ((pb & 0x80) == 0) {
		int off = (int)(pb & 0x1F);
		if (off & 0x10) off -= 32;
		cpu.cycles += 1;
		return (ushort)((int)r + off);
	}

	bool indirect = (pb & 0x10) != 0;
	int mode = (int)(pb & 0x0F);
	ushort ea = 0;

	switch (mode) {
		case 0x0: // ,R+
			ea = r;
			set_idx_reg(cpu, reg_sel, (ushort)(r + 1));
			cpu.cycles += 2;
		case 0x1: // ,R++
			ea = r;
			set_idx_reg(cpu, reg_sel, (ushort)(r + 2));
			cpu.cycles += 3;
		case 0x2: // ,-R
			r -= 1;
			set_idx_reg(cpu, reg_sel, r);
			ea = r;
			cpu.cycles += 2;
		case 0x3: // ,--R
			r -= 2;
			set_idx_reg(cpu, reg_sel, r);
			ea = r;
			cpu.cycles += 3;
		case 0x4: // ,R (zero offset)
			ea = r;
		case 0x5: // B,R (signed)
			int sb = (int)(ichar)cpu.b;
			ea = (ushort)((int)r + sb);
			cpu.cycles += 1;
		case 0x6: // A,R (signed)
			int sa = (int)(ichar)cpu.a;
			ea = (ushort)((int)r + sa);
			cpu.cycles += 1;
		case 0x8: // n8,R
			int n8 = (int)(ichar)cpu.fetch8();
			ea = (ushort)((int)r + n8);
			cpu.cycles += 1;
		case 0x9: // n16,R
			int n16 = (int)(short)cpu.fetch16();
			ea = (ushort)((int)r + n16);
			cpu.cycles += 4;
		case 0xB: // D,R
			int sd = (int)(short)cpu.d();
			ea = (ushort)((int)r + sd);
			cpu.cycles += 4;
		case 0xC: // n8,PCR
			int p8 = (int)(ichar)cpu.fetch8();
			ea = (ushort)((int)cpu.pc + p8);
			cpu.cycles += 1;
		case 0xD: // n16,PCR
			int p16 = (int)(short)cpu.fetch16();
			ea = (ushort)((int)cpu.pc + p16);
			cpu.cycles += 5;
		case 0xF: // [addr16] extended indirect
			ea = cpu.fetch16();
			cpu.cycles += 2;
		default:
			ea = r;
	}

	if (indirect) {
		ea = cpu.read16(ea);
		cpu.cycles += 3;
	}

	return ea;
}
