module pdp8;

struct Pdp8Cpu {
	ushort[4096] mem;
	ushort ac;
	ushort mq;
	ushort pc;
	ushort sr; // console switch register
	bool link;
	bool halted;
	bool ion;
	ulong cycles;
	uint instrs;
	char[128] tty_out;
	uint tty_len;
	char[64] tty_in;
	uint tty_in_pos;
	uint tty_in_len;
}

fn void Pdp8Cpu.init(&self) {
	for (int i = 0; i < 4096; i++) {
		self.mem[i] = 0;
	}
	self.ac = 0;
	self.mq = 0;
	self.pc = 0o0200;
	self.sr = 0;
	self.link = false;
	self.halted = false;
	self.ion = false;
	self.cycles = 0;
	self.instrs = 0;
	self.tty_len = 0;
	self.tty_in_pos = 0;
	self.tty_in_len = 0;
}

fn ushort resolve_ea(Pdp8Cpu* c, ushort instr, ushort instr_pc) {
	bool indirect = (instr & 0o0400) != 0;
	bool curr_page = (instr & 0o0200) != 0;
	ushort ea = (instr & 0o0177) | (curr_page ? (instr_pc & 0o7600) : 0);
	if (indirect) {
		c.cycles += 1;
		// Auto-index registers 0010..0017 (octal)
		if (ea >= 0o0010 && ea <= 0o0017) {
			c.mem[ea] = (c.mem[ea] + 1) & 0o7777;
			c.cycles += 1;
		}
		ea = c.mem[ea] & 0o7777;
	}
	return ea;
}

fn void exec_iot(Pdp8Cpu* c, ushort instr) {
	switch (instr) {
		case 0o6001: c.ion = true;
		case 0o6002: c.ion = false;
		case 0o6031: // KSF
			if (c.tty_in_pos < c.tty_in_len) {
				c.pc = (c.pc + 1) & 0o7777;
			}
		case 0o6032: // KCC
			c.ac = 0;
		case 0o6034: // KRS
			if (c.tty_in_pos < c.tty_in_len) {
				c.ac |= (ushort)c.tty_in[c.tty_in_pos];
			}
		case 0o6036: // KRB
			if (c.tty_in_pos < c.tty_in_len) {
				c.ac = (ushort)c.tty_in[c.tty_in_pos++];
			} else {
				c.ac = 0;
			}
		case 0o6041: // TSF
			c.pc = (c.pc + 1) & 0o7777;
		case 0o6042: // TCF
			break;
		case 0o6044: // TPC
		case 0o6046: // TLS
			if (c.tty_len < 128) {
				c.tty_out[c.tty_len++] = (char)(c.ac & 0x7F);
			}
		default:
			break;
	}
	c.cycles += 2;
}

fn void exec_opr(Pdp8Cpu* c, ushort instr) {
	if ((instr & 0o0400) == 0) {
		// Group 1 microinstructions (canonical sequence)
		if (instr & 0o0200) c.ac = 0;                      // CLA
		if (instr & 0o0100) c.link = false;                // CLL
		if (instr & 0o0040) c.ac ^= 0o7777;                // CMA
		if (instr & 0o0020) c.link = !c.link;              // CML
		if (instr & 0o0001) {                              // IAC
			ushort s = c.ac + 1;
			if (s & 0o10000) c.link = !c.link;
			c.ac = s & 0o7777;
		}
		ushort rot = instr & 0o0016;
		if (rot == 0o0010 || rot == 0o0012) {              // RAR / RTR
			int steps = (rot == 0o0012) ? 2 : 1;
			for (int k = 0; k < steps; k++) {
				bool nl = (c.ac & 1) != 0;
				c.ac = (c.ac >> 1) | (c.link ? 0o4000 : 0);
				c.link = nl;
			}
		} else if (rot == 0o0004 || rot == 0o0006) {       // RAL / RTL
			int steps = (rot == 0o0006) ? 2 : 1;
			for (int k = 0; k < steps; k++) {
				bool nl = (c.ac & 0o4000) != 0;
				c.ac = ((c.ac << 1) & 0o7777) | (c.link ? 1 : 0);
				c.link = nl;
			}
		} else if (rot == 0o0002) {                        // BSW (6-bit swap)
			c.ac = ((c.ac & 0o0077) << 6) | ((c.ac >> 6) & 0o0077);
		}
		c.cycles += 1;
		return;
	}

	if ((instr & 0o0001) == 0) {
		// Group 2 microinstructions
		bool rev = (instr & 0o0010) != 0;
		bool cond = ((instr & 0o0100) != 0 && (c.ac & 0o4000) != 0)
			|| ((instr & 0o0040) != 0 && c.ac == 0)
			|| ((instr & 0o0020) != 0 && c.link);
		bool skip = rev ? !cond : cond;
		if (skip) {
			c.pc = (c.pc + 1) & 0o7777;
		}
		if (instr & 0o0200) c.ac = 0;                      // CLA
		if (instr & 0o0004) c.ac |= c.sr;                  // OSR
		if (instr & 0o0002) c.halted = true;               // HLT
		c.cycles += 1;
		return;
	}

	// Group 3 microinstructions (CLA, MQA, MQL, SWP)
	ushort orig_ac = c.ac;
	if (instr & 0o0200) {
		c.ac = 0;
		orig_ac = 0;
	}
	bool mqa = (instr & 0o0100) != 0;
	bool mql = (instr & 0o0020) != 0;
	if (mqa && mql) {
		// SWP: exchange AC and MQ
		c.ac = c.mq;
		c.mq = orig_ac;
	} else if (mql) {
		c.mq = orig_ac;
		c.ac = 0;
	} else if (mqa) {
		c.ac |= c.mq;
	}
	c.cycles += 1;
}

fn bool Pdp8Cpu.step(&self) {
	if (self.halted) return false;
	ushort instr_pc = self.pc;
	ushort instr = self.mem[instr_pc] & 0o7777;
	self.pc = (self.pc + 1) & 0o7777;
	self.instrs += 1;

	ushort op = (instr >> 9) & 7;
	if (op == 6) {
		exec_iot(self, instr);
		return !self.halted;
	}
	if (op == 7) {
		exec_opr(self, instr);
		return !self.halted;
	}

	ushort ea = resolve_ea(self, instr, instr_pc);
	self.cycles += 2;

	switch (op) {
		case 0: // AND
			self.ac &= self.mem[ea];
		case 1: // TAD
			ushort s = self.ac + (self.mem[ea] & 0o7777);
			if (s & 0o10000) self.link = !self.link;
			self.ac = s & 0o7777;
		case 2: // ISZ
			ushort v = (self.mem[ea] + 1) & 0o7777;
			self.mem[ea] = v;
			if (v == 0) self.pc = (self.pc + 1) & 0o7777;
		case 3: // DCA
			self.mem[ea] = self.ac;
			self.ac = 0;
		case 4: // JMS
			self.mem[ea] = self.pc;
			self.pc = (ea + 1) & 0o7777;
		case 5: // JMP
			self.pc = ea;
		default:
			break;
	}
	return !self.halted;
}

fn uint Pdp8Cpu.run(&self, uint max_instrs) {
	uint n = 0;
	while (n < max_instrs && self.step()) {
		n += 1;
	}
	return n;
}
