module main;

import cpu;
import opcodes;
import rom_suite;

private __gshared Lr35902 g_cpu;

private ulong fnv_mix(ulong h, ulong v) nothrow @nogc {
    return (h ^ v) * 1099511628211UL;
}

extern(C) ulong benchmark() nothrow @nogc {
    g_cpu.reset();
    build_gb_rom_suite(g_cpu);

    uint guard = 0;
    while (!g_cpu.exit_hit && guard < 100000) {
        step_cpu(g_cpu);
        ++guard;
    }

    ulong h = g_cpu.bus.serial_hash;
    h = fnv_mix(h, g_cpu.exit_hit ? 1UL : 0UL);
    h = fnv_mix(h, g_cpu.bus.tcycles);
    h = fnv_mix(h, g_cpu.instr_count);
    h = fnv_mix(h, g_cpu.irq_serviced);
    h = fnv_mix(h, g_cpu.halt_bug_triggers);
    h = fnv_mix(h, g_cpu.af());
    h = fnv_mix(h, g_cpu.bc());
    h = fnv_mix(h, g_cpu.de());
    h = fnv_mix(h, g_cpu.hl());
    h = fnv_mix(h, g_cpu.sp);
    h = fnv_mix(h, g_cpu.pc);

    for (uint i = 0; i < 64; ++i) {
        h = fnv_mix(h, g_cpu.bus.wram[i]);
    }
    for (uint i = 0; i < 160; ++i) {
        h = fnv_mix(h, g_cpu.bus.oam[i]);
    }
    for (uint i = 0; i < 512; ++i) {
        h = fnv_mix(h, g_cpu.bus.vram[i]);
    }
    for (uint i = 0; i < 64; ++i) {
        h = fnv_mix(h, g_cpu.bus.eram[i]);
    }

    return h;
}
