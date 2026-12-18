module cpu6809;

const char CC_C = 0x01;
const char CC_V = 0x02;
const char CC_Z = 0x04;
const char CC_N = 0x08;
const char CC_I = 0x10;
const char CC_H = 0x20;
const char CC_F = 0x40;
const char CC_E = 0x80;

const ushort IO_OUT = 0xFF00;
const ushort IO_HALT = 0xFF01;

struct Cpu6809 {
	char[65536] ram;
	char a;
	char b;
	char dp;
	char cc;
	ushort x;
	ushort y;
	ushort u;
	ushort s;
	ushort pc;
	ulong cycles;
	uint instrs;
	bool halted;
	char[256] out_buf;
	uint out_len;
}

fn void Cpu6809.init(&self) {
	for (int i = 0; i < 65536; i++) {
		self.ram[i] = 0;
	}
	self.a = 0;
	self.b = 0;
	self.dp = 0;
	self.cc = CC_I | CC_F;
	self.x = 0;
	self.y = 0;
	self.u = 0;
	self.s = 0;
	self.pc = 0;
	self.cycles = 0;
	self.instrs = 0;
	self.halted = false;
	self.out_len = 0;
}

fn ushort Cpu6809.d(&self) @inline {
	return ((ushort)self.a << 8) | (ushort)self.b;
}

fn void Cpu6809.set_d(&self, ushort v) @inline {
	self.a = (char)(v >> 8);
	self.b = (char)(v & 0xFF);
}

fn void Cpu6809.set_flag(&self, char mask, bool on) @inline {
	if (on) {
		self.cc |= mask;
	} else {
		self.cc &= ~mask;
	}
}

fn char Cpu6809.read8(&self, ushort addr) {
	self.cycles += 1;
	return self.ram[addr];
}

fn void Cpu6809.write8(&self, ushort addr, char val) {
	self.cycles += 1;
	if (addr == IO_OUT) {
		if (self.out_len < 256) {
			self.out_buf[self.out_len++] = val;
		}
		return;
	}
	if (addr == IO_HALT) {
		self.halted = true;
		return;
	}
	self.ram[addr] = val;
}

fn ushort Cpu6809.read16(&self, ushort addr) {
	ushort hi = (ushort)self.read8(addr);
	ushort lo = (ushort)self.read8((ushort)(addr + 1));
	return (hi << 8) | lo;
}

fn void Cpu6809.write16(&self, ushort addr, ushort val) {
	self.write8(addr, (char)(val >> 8));
	self.write8((ushort)(addr + 1), (char)(val & 0xFF));
}

fn char Cpu6809.fetch8(&self) @inline {
	char v = self.read8(self.pc);
	self.pc += 1;
	return v;
}

fn ushort Cpu6809.fetch16(&self) @inline {
	ushort v = self.read16(self.pc);
	self.pc += 2;
	return v;
}

fn void Cpu6809.push_s8(&self, char v) @inline {
	self.s -= 1;
	self.write8(self.s, v);
}

fn void Cpu6809.push_s16(&self, ushort v) @inline {
	self.push_s8((char)(v & 0xFF));
	self.push_s8((char)(v >> 8));
}

fn char Cpu6809.pull_s8(&self) @inline {
	char v = self.read8(self.s);
	self.s += 1;
	return v;
}

fn ushort Cpu6809.pull_s16(&self) @inline {
	ushort hi = (ushort)self.pull_s8();
	ushort lo = (ushort)self.pull_s8();
	return (hi << 8) | lo;
}

fn void Cpu6809.push_u8(&self, char v) @inline {
	self.u -= 1;
	self.write8(self.u, v);
}

fn void Cpu6809.push_u16(&self, ushort v) @inline {
	self.push_u8((char)(v & 0xFF));
	self.push_u8((char)(v >> 8));
}

fn char Cpu6809.pull_u8(&self) @inline {
	char v = self.read8(self.u);
	self.u += 1;
	return v;
}

fn ushort Cpu6809.pull_u16(&self) @inline {
	ushort hi = (ushort)self.pull_u8();
	ushort lo = (ushort)self.pull_u8();
	return (hi << 8) | lo;
}

fn void Cpu6809.reset(&self, ushort reset_vec) {
	self.ram[0xFFFE] = (char)(reset_vec >> 8);
	self.ram[0xFFFF] = (char)(reset_vec & 0xFF);
	self.dp = 0;
	self.cc = CC_I | CC_F;
	self.pc = self.read16(0xFFFE);
	self.halted = false;
}
