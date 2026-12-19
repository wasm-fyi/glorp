const Cpu = @import("cpu.zig").Cpu;
const progs = @import("programs.zig");

var g_cpu: Cpu = undefined;

fn fnv1a64(h_in: u64, v: u64) u64 {
    var h = h_in;
    var s: u6 = 0;
    while (true) : (s += 8) {
        h ^= (v >> s) & 0xFF;
        h *%= 1099511628211;
        if (s == 56) break;
    }
    return h;
}

export fn benchmark() u64 {
    var h: u64 = 14695981039346656037;

    // Workload 1: Load delay slot + unaligned LWL/LWR/SWL/SWR + recursive Quicksort
    g_cpu.reset(0x80010000);
    const halt1 = progs.loadProgramQuicksortAndUnaligned(&g_cpu);
    if (!g_cpu.runUntilHalt(halt1, 200_000)) return 0xDEAD0001;

    // Verify load delay slot observed pre-load value in S1 and post-load value in S2
    if (g_cpu.gpr[progs.S1] != 0xAABBCCDD) return 0xDEAD0002;
    if (g_cpu.gpr[progs.S2] != 0x11223344) return 0xDEAD0003;

    // Verify unaligned SWL/SWR round-tripped bytes [1..8] from 0x80030001 -> 0x80030203
    var k: u32 = 0;
    while (k < 8) : (k += 1) {
        const src_b = g_cpu.bus.read8(0x80030001 +% k) catch return 0xDEAD0004;
        const dst_b = g_cpu.bus.read8(0x80030203 +% k) catch return 0xDEAD0005;
        if (src_b != dst_b) return 0xDEAD0006;
        h = fnv1a64(h, dst_b);
    }

    // Verify 256-element sorted order in RAM
    var prev: i32 = -0x7FFFFFFF;
    var i: u32 = 0;
    while (i < 256) : (i += 1) {
        const w = g_cpu.bus.read32(0x80020000 +% (i * 4)) catch return 0xDEAD0007;
        const cur: i32 = @bitCast(w);
        if (cur < prev) return 0xDEAD0008;
        prev = cur;
        h = fnv1a64(h, w);
    }

    h = fnv1a64(h, g_cpu.cycles);
    h = fnv1a64(h, g_cpu.instructions);
    h = fnv1a64(h, g_cpu.forwarding_events);
    h = fnv1a64(h, g_cpu.branch_delay_slots);
    h = fnv1a64(h, g_cpu.load_delay_slots);
    h = fnv1a64(h, g_cpu.bus.icache_hits);
    h = fnv1a64(h, g_cpu.bus.dcache_hits);

    // Workload 2: Arithmetic + COP0 Exceptions (Syscall, Delay-slot Overflow, AdEL, Timer IRQ)
    g_cpu.reset(0x80012000);
    const halt2 = progs.loadProgramArithmeticAndExceptions(&g_cpu);
    if (!g_cpu.runUntilHalt(halt2, 100_000)) return 0xDEAD0010;

    const total_exc = g_cpu.bus.read32(0x80040000) catch return 0xDEAD0011;
    const sys_cnt = g_cpu.bus.read32(0x80040004) catch return 0xDEAD0012;
    const ov_cnt = g_cpu.bus.read32(0x80040008) catch return 0xDEAD0013;
    const irq_cnt = g_cpu.bus.read32(0x8004000C) catch return 0xDEAD0014;
    const bd_cnt = g_cpu.bus.read32(0x80040010) catch return 0xDEAD0015;
    const bad_va = g_cpu.bus.read32(0x80040014) catch return 0xDEAD0016;
    const adel_cnt = g_cpu.bus.read32(0x80040018) catch return 0xDEAD0017;
    const modexp_sum = g_cpu.bus.read32(0x80040020) catch return 0xDEAD0018;

    if (sys_cnt != 2) return 0xDEAD0020;
    if (ov_cnt != 1) return 0xDEAD0021;
    if (adel_cnt != 1 or bad_va != 0x80030002) return 0xDEAD0022;
    if (bd_cnt < 1) return 0xDEAD0023;
    if (irq_cnt == 0) return 0xDEAD0024;
    if (total_exc < 5) return 0xDEAD0025;

    h = fnv1a64(h, total_exc);
    h = fnv1a64(h, sys_cnt);
    h = fnv1a64(h, ov_cnt);
    h = fnv1a64(h, irq_cnt);
    h = fnv1a64(h, bd_cnt);
    h = fnv1a64(h, bad_va);
    h = fnv1a64(h, modexp_sum);
    h = fnv1a64(h, g_cpu.cop0.exceptions_taken);
    h = fnv1a64(h, g_cpu.cop0.rfe_count);
    h = fnv1a64(h, g_cpu.pipeline_stalls);

    for (g_cpu.gpr) |r| {
        h = fnv1a64(h, r);
    }

    return h;
}
