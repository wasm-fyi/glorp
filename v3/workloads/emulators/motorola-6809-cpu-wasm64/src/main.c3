module main;
import cpu6809;
import exec6809;
import prog6809;

Cpu6809 g_cpu;

fn ulong fnv1a_u64(ulong h, ulong v) @inline {
	return (h ^ v) * 1099511628211;
}

fn ulong benchmark() @export("benchmark") {
	ulong h = 14695981039346656037;

	prog6809::load_program1(&g_cpu);
	exec6809::run(&g_cpu, 10000);

	if (!g_cpu.halted || g_cpu.out_len != 8) {
		return 0xDEAD_0001;
	}

	// Verify outputs:
	// out[0] = 0xFF (SEX of 0xF5), out[1] = ram[0x3005],
	// out[2] = 0x2A (SWI incremented B from 0x29), out[3] = 0x07 (DAA of 0x59+0x48),
	// out[4..7] = 32-bit dot product of (120+37*i) * (45+29*(7-i)) for i=0..7 = 247348
	if (g_cpu.out_buf[0] != 0xFF || g_cpu.out_buf[2] != 0x2A || g_cpu.out_buf[3] != 0x07) {
		return 0xDEAD_0002;
	}
	uint dot = ((uint)g_cpu.out_buf[4] << 24)
		| ((uint)g_cpu.out_buf[5] << 16)
		| ((uint)g_cpu.out_buf[6] << 8)
		| (uint)g_cpu.out_buf[7];
	if (dot != 247348) {
		return 0xDEAD_0003;
	}

	h = fnv1a_u64(h, (ulong)g_cpu.a);
	h = fnv1a_u64(h, (ulong)g_cpu.b);
	h = fnv1a_u64(h, (ulong)g_cpu.dp);
	h = fnv1a_u64(h, (ulong)g_cpu.cc);
	h = fnv1a_u64(h, (ulong)g_cpu.x);
	h = fnv1a_u64(h, (ulong)g_cpu.y);
	h = fnv1a_u64(h, (ulong)g_cpu.u);
	h = fnv1a_u64(h, (ulong)g_cpu.s);
	h = fnv1a_u64(h, (ulong)g_cpu.pc);
	h = fnv1a_u64(h, g_cpu.cycles);
	h = fnv1a_u64(h, (ulong)g_cpu.instrs);
	for (uint i = 0; i < g_cpu.out_len; i++) {
		h = fnv1a_u64(h, (ulong)g_cpu.out_buf[i]);
	}
	return h;
}
