module verifier;
import bpf;

const int MAX_FILTER_LEN = 256;

fn bool bpf_verify(bpf::SockFilter* prog, int len)
{
	if (len <= 0 || len > MAX_FILTER_LEN) return false;

	// Track scratch initialization masks along forward edges (intersection at merge points)
	uint[MAX_FILTER_LEN] mem_valid;
	bool[MAX_FILTER_LEN] reachable;
	for (int i = 0; i < len; i++)
	{
		mem_valid[i] = 0xffff;
		reachable[i] = false;
	}
	reachable[0] = true;
	mem_valid[0] = 0;

	for (int pc = 0; pc < len; pc++)
	{
		if (!reachable[pc]) continue;
		bpf::SockFilter* ins = &prog[pc];
		ushort cls = ins.code & 0x07;
		ushort op = ins.code & 0xf0;
		ushort src = ins.code & 0x08;
		uint k = ins.k;
		uint cur_mem = mem_valid[pc];

		switch (cls)
		{
			case bpf::BPF_LD:
				ushort mode = ins.code & 0xe0;
				ushort bsize = ins.code & 0x18;
				if (bsize != bpf::BPF_W) return false;
				if (mode == bpf::BPF_ABS)
				{
					if ((k & 3) != 0 || k + 4 > 48) return false;
				}
				else if (mode == bpf::BPF_MEM)
				{
					if (k >= 16) return false;
					if ((cur_mem & (1u << k)) == 0) return false;
				}
				else if (mode != bpf::BPF_IMM && mode != bpf::BPF_LEN)
				{
					return false;
				}
				if (pc + 1 >= len) return false;
				reachable[pc + 1] = true;
				mem_valid[pc + 1] &= cur_mem;

			case bpf::BPF_LDX:
				ushort mode_x = ins.code & 0xe0;
				ushort bsize_x = ins.code & 0x18;
				if (bsize_x != bpf::BPF_W) return false;
				if (mode_x == bpf::BPF_MEM)
				{
					if (k >= 16) return false;
					if ((cur_mem & (1u << k)) == 0) return false;
				}
				else if (mode_x != bpf::BPF_IMM && mode_x != bpf::BPF_LEN)
				{
					return false;
				}
				if (pc + 1 >= len) return false;
				reachable[pc + 1] = true;
				mem_valid[pc + 1] &= cur_mem;

			case bpf::BPF_ST:
			case bpf::BPF_STX:
				if (k >= 16) return false;
				if (pc + 1 >= len) return false;
				uint nxt_mem = cur_mem | (1u << k);
				reachable[pc + 1] = true;
				mem_valid[pc + 1] &= nxt_mem;

			case bpf::BPF_ALU:
				if (op > bpf::BPF_XOR) return false;
				if ((op == bpf::BPF_DIV || op == bpf::BPF_MOD) && src == bpf::BPF_K && k == 0) return false;
				if ((op == bpf::BPF_LSH || op == bpf::BPF_RSH) && src == bpf::BPF_K && k >= 32) return false;
				if (pc + 1 >= len) return false;
				reachable[pc + 1] = true;
				mem_valid[pc + 1] &= cur_mem;

			case bpf::BPF_JMP:
				if (op == bpf::BPF_JA)
				{
					if (k > (uint)(len - pc - 2)) return false;
					int dst = pc + 1 + (int)k;
					if (dst <= pc || dst >= len) return false;
					reachable[dst] = true;
					mem_valid[dst] &= cur_mem;
				}
				else if (op == bpf::BPF_JEQ || op == bpf::BPF_JGT || op == bpf::BPF_JGE || op == bpf::BPF_JSET)
				{
					int dst_t = pc + 1 + (int)ins.jt;
					int dst_f = pc + 1 + (int)ins.jf;
					if (dst_t <= pc || dst_t >= len) return false;
					if (dst_f <= pc || dst_f >= len) return false;
					reachable[dst_t] = true;
					reachable[dst_f] = true;
					mem_valid[dst_t] &= cur_mem;
					mem_valid[dst_f] &= cur_mem;
				}
				else
				{
					return false;
				}

			case bpf::BPF_MISC:
				if ((ins.code & 0xf8) != bpf::BPF_TAX && (ins.code & 0xf8) != bpf::BPF_TXA) return false;
				if (pc + 1 >= len) return false;
				reachable[pc + 1] = true;
				mem_valid[pc + 1] &= cur_mem;

			case bpf::BPF_RET:
				ushort rsrc = ins.code & 0x18;
				if (rsrc != bpf::BPF_K && rsrc != bpf::BPF_A) return false;

			default:
				return false;
		}
	}
	return true;
}
