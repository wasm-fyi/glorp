module main;

import cpu;
import exec;
import prog;

@nogc nothrow:

__gshared Pdp11Cpu g_cpu;

ulong fnv1aU64(ulong h, ulong v) {
    h ^= v;
    return h * 0x0000_0100_0000_01b3UL;
}

extern (C) ulong benchmark() {
    ulong h = 0xcbf2_9ce4_8422_2325UL;

    loadProgram1(&g_cpu);
    run(&g_cpu, 10000);

    if (!g_cpu.halted || g_cpu.out_len != 8) {
        return 0xdead_0001UL;
    }

    // Verify outputs:
    // out[0] = 0xFB (-5), out[1] = 0xFF (sign-extended high byte via SWAB),
    // out[2..3] = sum(0x0100 + i*31, i=0..15) = 16*256 + 31*120 = 7816 = 0x1E88 -> 0x88, 0x1E,
    // out[4] = 3 (7500 % 7), out[5] = 0x2F (1071 & 0xFF),
    // out[6] = 0xF8 ((0x0100 + 8*31) & 0xFF = 504 & 0xFF = 0xF8),
    // out[7] = 0x77 (TRAP handler).
    if (g_cpu.out_buf[0] != 0xFB || g_cpu.out_buf[1] != 0xFF ||
        g_cpu.out_buf[2] != 0x88 || g_cpu.out_buf[3] != 0x1E ||
        g_cpu.out_buf[4] != 3 || g_cpu.out_buf[5] != 0x2F ||
        g_cpu.out_buf[6] != 0xF8 || g_cpu.out_buf[7] != 0x77) {
        return 0xdead_0002UL;
    }

    for (int i = 0; i < 8; i++) {
        h = fnv1aU64(h, g_cpu.r[i]);
    }
    h = fnv1aU64(h, g_cpu.psw);
    h = fnv1aU64(h, g_cpu.cycles);
    h = fnv1aU64(h, g_cpu.instrs);
    for (uint i = 0; i < g_cpu.out_len; i++) {
        h = fnv1aU64(h, g_cpu.out_buf[i]);
    }
    return h;
}
