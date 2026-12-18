module main;
import pdp8;

Pdp8Cpu g_cpu;

fn ushort mri(ushort op, bool ind, bool curr_page, ushort off) @inline {
	return (ushort)((op << 9) | (ind ? 0o0400 : 0) | (curr_page ? 0o0200 : 0) | (off & 0o0177));
}

/*
 * Program at 0200 (octal):
 * 1. Uses auto-index locations 0010 & 0011 to copy and transform 16 words from 1000..1017 -> 1100..1117,
 *    calling JMS MUL12 subroutine at 0400 (cross-page via page-zero pointer 0020) for each element.
 * 2. Computes 12-bit checksum using TAD, CMA IAC, SWP/MQA/MQL, BSW, Group 2 SKP/SNA/CLA.
 * 3. Formats 4 octal digits of checksum via TLS (06046) and executes HLT (07402).
 */
fn void load_pdp8_program(Pdp8Cpu* c) {
	c.init();
	c.sr = 0o1234;

	// Source array at 0o1000..0o1017 (16 words)
	for (ushort i = 0; i < 16; i++) {
		c.mem[0o1000 + i] = (ushort)((17 + i * 13) & 0o7777);
	}

	// Page-zero variables & auto-index pointers
	c.mem[0o0010] = 0o0777; // Auto-index src -> increments to 0o1000 on first TAD I 010
	c.mem[0o0011] = 0o1077; // Auto-index dst -> increments to 0o1100 on first DCA I 011
	c.mem[0o0012] = 0o1077; // Auto-index readback for checksum
	c.mem[0o0020] = (ushort)((-16) & 0o7777); // loop counter = -16 (4080)
	c.mem[0o0021] = 0o0400; // pointer to MUL12 subroutine
	c.mem[0o0022] = 0;      // running checksum
	c.mem[0o0023] = (ushort)((-4) & 0o7777);  // 4 octal digits
	c.mem[0o0024] = 0o0007; // 3-bit mask
	c.mem[0o0025] = 0o0060; // ASCII '0' (060 octal = 48 decimal)

	// Main program at 0o0200
	ushort p = 0o0200;
	c.mem[p++] = 0o7300; // CLA CLL

	// Loop at 0o0201: load *src++, multiply by 5 via JMS I 021, add to checksum, store *dst++
	ushort loop1 = p;
	c.mem[p++] = mri(1, true, false, 0o0010);  // TAD I 010 (auto-inc src)
	c.mem[p++] = mri(4, true, false, 0o0021);  // JMS I 021 (call MUL5 at 0400)
	c.mem[p++] = mri(3, true, false, 0o0011);  // DCA I 011 (auto-inc dst, AC=0)
	c.mem[p++] = mri(2, false, false, 0o0020); // ISZ 020
	c.mem[p++] = mri(5, false, true, loop1);   // JMP loop1

	// Reset counter to -16 and sum 0o1100..0o1117 using auto-index 0012 + Group 3 MQ ops
	c.mem[p++] = mri(1, false, true, 0o0050);  // TAD (-16 constant at 0250)
	c.mem[p++] = mri(3, false, false, 0o0020); // DCA 020
	ushort loop2 = p;
	c.mem[p++] = mri(1, true, false, 0o0012);  // TAD I 012
	c.mem[p++] = mri(1, false, false, 0o0022); // TAD 022 (checksum)
	c.mem[p++] = mri(3, false, false, 0o0022); // DCA 022
	c.mem[p++] = mri(2, false, false, 0o0020); // ISZ 020
	c.mem[p++] = mri(5, false, true, loop2);   // JMP loop2

	// Exercise Group 1 BSW, CMA IAC, Group 3 SWP, Group 2 OSR + SZA/SNA
	c.mem[p++] = mri(1, false, false, 0o0022); // TAD 022
	c.mem[p++] = 0o7002;                       // BSW (swap 6-bit halves)
	c.mem[p++] = 0o7421;                       // MQL (AC -> MQ, AC = 0)
	c.mem[p++] = 0o7404;                       // OSR (AC |= SR)
	c.mem[p++] = 0o7501;                       // MQA (AC |= MQ)
	c.mem[p++] = 0o7521;                       // SWP (AC <-> MQ)
	c.mem[p++] = 0o7501;                       // MQA (combine back)
	c.mem[p++] = mri(3, false, false, 0o0022); // DCA 022

	// Print 4 octal digits of 022 (MSB first via RTL/RAL) to TTY via TLS (06046)
	c.mem[p++] = mri(1, false, false, 0o0022); // TAD 022
	c.mem[p++] = 0o7421;                       // MQL (save value in MQ)
	ushort dig_loop = p;
	c.mem[p++] = 0o7501;                       // MQA (AC = MQ)
	c.mem[p++] = 0o7106;                       // CLL RTL
	c.mem[p++] = 0o7004;                       // RAL (rotate top 3 bits around? Let's shift 3 bits into MQ!)
	// Actually easier: rotate MQ via AC: RTL + RAL puts top 3 bits in bottom 3!
	// Wait: with 13-bit (L+AC) rotate: 3x RAL moves bit 11..9 -> L -> bit 0..1? No, 4x RAL puts bits 11..9 into bits 2..0!
	c.mem[p++] = 0o7004;                       // RAL (4th rotate -> top 3 bits now in bits 2..0!)
	c.mem[p++] = 0o7421;                       // MQL (MQ = rotated value for next digit)
	c.mem[p++] = 0o7501;                       // MQA
	c.mem[p++] = mri(0, false, false, 0o0024); // AND 024 (mask 0007)
	c.mem[p++] = mri(1, false, false, 0o0025); // TAD 025 (+ '0')
	c.mem[p++] = 0o6046;                       // TLS (emit digit!)
	c.mem[p++] = 0o7200;                       // CLA
	c.mem[p++] = mri(2, false, false, 0o0023); // ISZ 023
	c.mem[p++] = mri(5, false, true, dig_loop);// JMP dig_loop

	// Group 2 skip check & HLT
	c.mem[p++] = 0o7201;                       // CLA IAC (AC = 0001)
	c.mem[p++] = 0o7450;                       // SNA (AC != 0 -> skips!)
	c.mem[p++] = 0o7402;                       // HLT (skipped!)
	c.mem[p++] = 0o7402;                       // HLT (executed!)

	// Constant -16 at 0o0250
	c.mem[0o0250] = (ushort)((-16) & 0o7777);

	// Subroutine MUL5 at 0o0400: AC = (AC * 5) & 07777
	ushort s = 0o0400;
	ushort ret_word = s++;
	c.mem[s++] = mri(3, false, true, 0o0020); // DCA 0420 (save x)
	c.mem[s++] = 0o7100;                      // CLL
	c.mem[s++] = mri(1, false, true, 0o0020); // TAD 0420
	c.mem[s++] = 0o7106;                      // CLL RTL (4 * x)
	c.mem[s++] = mri(1, false, true, 0o0020); // TAD 0420 (5 * x)
	c.mem[s++] = mri(5, true, true, ret_word & 0o0177); // JMP I 0400
}

fn ulong fnv1a_u64(ulong h, ulong v) @inline {
	return (h ^ v) * 1099511628211;
}

fn ulong benchmark() @export("benchmark") {
	ulong h = 14695981039346656037;

	load_pdp8_program(&g_cpu);
	g_cpu.run(10000);

	if (!g_cpu.halted || g_cpu.tty_len != 4 || g_cpu.ac != 1) {
		return 0xDEAD_0001;
	}

	h = fnv1a_u64(h, (ulong)g_cpu.ac);
	h = fnv1a_u64(h, (ulong)g_cpu.mq);
	h = fnv1a_u64(h, (ulong)g_cpu.pc);
	h = fnv1a_u64(h, (ulong)(g_cpu.link ? 1 : 0));
	h = fnv1a_u64(h, g_cpu.cycles);
	h = fnv1a_u64(h, (ulong)g_cpu.instrs);
	h = fnv1a_u64(h, (ulong)g_cpu.mem[0o0022]);
	for (uint i = 0; i < g_cpu.tty_len; i++) {
		h = fnv1a_u64(h, (ulong)g_cpu.tty_out[i]);
	}
	for (ushort a = 0o1100; a < 0o1120; a++) {
		h = fnv1a_u64(h, (ulong)g_cpu.mem[a]);
	}
	return h;
}
