module bpf;

const ushort BPF_LD   = 0x00;
const ushort BPF_LDX  = 0x01;
const ushort BPF_ST   = 0x02;
const ushort BPF_STX  = 0x03;
const ushort BPF_ALU  = 0x04;
const ushort BPF_JMP  = 0x05;
const ushort BPF_RET  = 0x06;
const ushort BPF_MISC = 0x07;

const ushort BPF_W    = 0x00;
const ushort BPF_IMM  = 0x00;
const ushort BPF_ABS  = 0x20;
const ushort BPF_MEM  = 0x60;
const ushort BPF_LEN  = 0x80;

const ushort BPF_ADD  = 0x00;
const ushort BPF_SUB  = 0x10;
const ushort BPF_MUL  = 0x20;
const ushort BPF_DIV  = 0x30;
const ushort BPF_OR   = 0x40;
const ushort BPF_AND  = 0x50;
const ushort BPF_LSH  = 0x60;
const ushort BPF_RSH  = 0x70;
const ushort BPF_NEG  = 0x80;
const ushort BPF_MOD  = 0x90;
const ushort BPF_XOR  = 0xa0;

const ushort BPF_JA   = 0x00;
const ushort BPF_JEQ  = 0x10;
const ushort BPF_JGT  = 0x20;
const ushort BPF_JGE  = 0x30;
const ushort BPF_JSET = 0x40;

const ushort BPF_K    = 0x00;
const ushort BPF_X    = 0x08;
const ushort BPF_A    = 0x10;

const ushort BPF_TAX  = 0x00;
const ushort BPF_TXA  = 0x80;

const uint SECCOMP_RET_KILL_PROCESS = 0x80000000;
const uint SECCOMP_RET_KILL_THREAD  = 0x00000000;
const uint SECCOMP_RET_TRAP         = 0x00030000;
const uint SECCOMP_RET_ERRNO        = 0x00050000;
const uint SECCOMP_RET_TRACE        = 0x7ff00000;
const uint SECCOMP_RET_ALLOW        = 0x7fff0000;

struct SockFilter
{
	ushort code;
	char jt;
	char jf;
	uint k;
}

// 48-byte seccomp_data packet: nr(4), arch(4), ip(8), args[4](32)
struct SeccompData
{
	uint nr;
	uint arch;
	ulong ip;
	ulong[4] args;
}

fn uint read_pkt_u32(SeccompData* pkt, uint offset)
{
	if (offset == 0) return pkt.nr;
	if (offset == 4) return pkt.arch;
	if (offset == 8) return (uint)(pkt.ip & 0xffffffff);
	if (offset == 12) return (uint)(pkt.ip >> 32);
	if (offset >= 16 && offset <= 44 && (offset & 3) == 0)
	{
		uint idx = (offset - 16) >> 3;
		if ((offset & 4) == 0)
		{
			return (uint)(pkt.args[idx] & 0xffffffff);
		}
		else
		{
			return (uint)(pkt.args[idx] >> 32);
		}
	}
	return 0;
}

fn uint bpf_run(SockFilter* prog, int len, SeccompData* pkt, ulong* steps_out)
{
	uint reg_a = 0;
	uint reg_x = 0;
	uint[16] mem;
	for (int i = 0; i < 16; i++) mem[i] = 0;

	int pc = 0;
	ulong steps = 0;
	while (pc < len)
	{
		steps++;
		SockFilter* ins = &prog[pc];
		ushort cls = ins.code & 0x07;
		ushort op = ins.code & 0xf0;
		ushort src = ins.code & 0x08;
		uint k = ins.k;

		switch (cls)
		{
			case BPF_LD:
				ushort mode = ins.code & 0xe0;
				if (mode == BPF_IMM) { reg_a = k; }
				else if (mode == BPF_ABS) { reg_a = read_pkt_u32(pkt, k); }
				else if (mode == BPF_MEM) { reg_a = mem[k & 15]; }
				else if (mode == BPF_LEN) { reg_a = 48; }
				pc++;
			case BPF_LDX:
				ushort mode_x = ins.code & 0xe0;
				if (mode_x == BPF_IMM) { reg_x = k; }
				else if (mode_x == BPF_MEM) { reg_x = mem[k & 15]; }
				else if (mode_x == BPF_LEN) { reg_x = 48; }
				pc++;
			case BPF_ST:
				mem[k & 15] = reg_a;
				pc++;
			case BPF_STX:
				mem[k & 15] = reg_x;
				pc++;
			case BPF_ALU:
				uint rhs = (src == BPF_X) ? reg_x : k;
				switch (op)
				{
					case BPF_ADD: reg_a += rhs;
					case BPF_SUB: reg_a -= rhs;
					case BPF_MUL: reg_a *= rhs;
					case BPF_DIV:
						if (rhs == 0) { *steps_out += steps; return SECCOMP_RET_KILL_THREAD; }
						reg_a /= rhs;
					case BPF_MOD:
						if (rhs == 0) { *steps_out += steps; return SECCOMP_RET_KILL_THREAD; }
						reg_a %= rhs;
					case BPF_OR:  reg_a |= rhs;
					case BPF_AND: reg_a &= rhs;
					case BPF_LSH: reg_a = (rhs < 32) ? (reg_a << rhs) : 0;
					case BPF_RSH: reg_a = (rhs < 32) ? (reg_a >> rhs) : 0;
					case BPF_NEG: reg_a = (uint)(-(int)reg_a);
					case BPF_XOR: reg_a ^= rhs;
				}
				pc++;
			case BPF_JMP:
				if (op == BPF_JA)
				{
					pc += 1 + (int)k;
				}
				else
				{
					uint cmp_rhs = (src == BPF_X) ? reg_x : k;
					bool cond = false;
					if (op == BPF_JEQ) { cond = (reg_a == cmp_rhs); }
					else if (op == BPF_JGT) { cond = (reg_a > cmp_rhs); }
					else if (op == BPF_JGE) { cond = (reg_a >= cmp_rhs); }
					else if (op == BPF_JSET) { cond = ((reg_a & cmp_rhs) != 0); }
					pc += 1 + (cond ? (int)ins.jt : (int)ins.jf);
				}
			case BPF_MISC:
				if ((ins.code & 0xf8) == BPF_TAX) { reg_x = reg_a; }
				else if ((ins.code & 0xf8) == BPF_TXA) { reg_a = reg_x; }
				pc++;
			case BPF_RET:
				*steps_out += steps;
				if ((ins.code & 0x18) == BPF_A) return reg_a;
				return k;
			default:
				*steps_out += steps;
				return SECCOMP_RET_KILL_THREAD;
		}
	}
	*steps_out += steps;
	return SECCOMP_RET_KILL_THREAD;
}
