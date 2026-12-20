module main;

import cpu65816;
import exec65816;
import snes_programs;

cpu65816::SnesBus g_bus;
cpu65816::Cpu65816 g_cpu;

fn ulong fnv64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong total = 0xcbf29ce484222325;
    uint[2] seeds = { 0x65816ACE, 0x5AE51990 };

    for (uint run = 0; run < 2; run++) {
        snes_programs::load_snes_suite(&g_cpu, &g_bus, seeds[run]);
        for (uint step = 0; step < 100000; step++) {
            exec65816::step65816(&g_cpu, &g_bus);
            if (g_cpu.stopped) break;
        }

        // Verify BCD sanity check ($1995 + $2468 = $4463 in BCD)
        ushort bcd_sum = cpu65816::bus_read16(&g_bus, 0x7E, 0x0802);
        if (bcd_sum != 0x4463) return 0xDEAD6581;

        total = fnv64(total, (ulong)g_cpu.a);
        total = fnv64(total, (ulong)g_cpu.x);
        total = fnv64(total, (ulong)g_cpu.y);
        total = fnv64(total, (ulong)g_cpu.sp);
        total = fnv64(total, (ulong)g_cpu.dp);
        total = fnv64(total, (ulong)g_cpu.pc);
        total = fnv64(total, (ulong)g_cpu.p);
        total = fnv64(total, (ulong)g_cpu.dbr);
        total = fnv64(total, (ulong)g_cpu.pbr);
        total = fnv64(total, g_cpu.insns);
        total = fnv64(total, g_cpu.cycles);
        total = fnv64(total, g_cpu.block_moves);
        total = fnv64(total, g_cpu.mode_switches);
        total = fnv64(total, g_cpu.bcd_ops);
        total = fnv64(total, g_cpu.interrupts);

        for (uint i = 0; i < 16384; i += 16) {
            total = fnv64(total, (ulong)g_bus.wram[i]);
            total = fnv64(total, (ulong)g_bus.wram[65536 + i]);
        }
    }

    return total;
}
