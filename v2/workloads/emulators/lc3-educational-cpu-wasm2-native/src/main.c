#include "lc3.h"
#include <stdint.h>

static Lc3Cpu g_cpu;

static inline uint64_t fnv1a_u64(uint64_t h, uint64_t v) {
    h ^= v;
    return h * 1099511628211ULL;
}

uint64_t benchmark(void) {
    uint64_t h = 14695981039346656037ULL;

    /* Run 1: Recursive Fibonacci + Stack + PUTS/PUTSP/OUT + LDI/STI */
    lc3_init(&g_cpu);
    lc3_load_fib_program(&g_cpu);
    uint64_t cyc1 = lc3_run(&g_cpu, 100000u);
    if (!g_cpu.halted || g_cpu.mem[0x4009] != 55u) {
        return 0xDEAD0001ULL;
    }

    h = fnv1a_u64(h, cyc1);
    h = fnv1a_u64(h, g_cpu.pc);
    h = fnv1a_u64(h, g_cpu.cond);
    for (int i = 0; i < 8; ++i) {
        h = fnv1a_u64(h, g_cpu.r[i]);
    }
    for (uint16_t addr = 0x4000u; addr <= 0x400Bu; ++addr) {
        h = fnv1a_u64(h, g_cpu.mem[addr]);
    }
    h = fnv1a_u64(h, g_cpu.out_len);
    for (uint16_t i = 0; i < g_cpu.out_len; ++i) {
        h = fnv1a_u64(h, g_cpu.out_buf[i]);
    }

    /* Run 2: Input-driven ASCII case filter + MMIO DDR/MCR halt */
    static const uint8_t kInput[] = "lc3-Educational-Cpu-2026!#";
    lc3_init(&g_cpu);
    lc3_set_input(&g_cpu, kInput, (uint16_t)(sizeof(kInput) - 1u));
    lc3_load_io_program(&g_cpu);
    uint64_t cyc2 = lc3_run(&g_cpu, 50000u);
    if (!g_cpu.halted || g_cpu.out_len != (sizeof(kInput) - 1u)) {
        return 0xDEAD0002ULL;
    }

    h = fnv1a_u64(h, cyc2);
    h = fnv1a_u64(h, g_cpu.mem[0x3265u]);
    for (uint16_t i = 0; i < g_cpu.out_len; ++i) {
        h = fnv1a_u64(h, g_cpu.out_buf[i]);
    }

    return h;
}
