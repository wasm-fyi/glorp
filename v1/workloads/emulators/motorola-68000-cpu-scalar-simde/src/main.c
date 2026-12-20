#include "m68k.h"
#include "glorp_shim.h"
#include "xxhash.h"

static M68K g_m68k;

static inline uint64_t mix64(uint64_t h, uint64_t v) {
    h ^= v;
    h *= 0x100000001B3ULL;
    return h;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t total = 0xCBF29CE484222325ULL;
    const uint32_t seeds[2] = { 0x68000ACEu, 0xCAFEBABEu };

    for (uint32_t run = 0; run < 2u; run++) {
        m68k_reset(&g_m68k);
        m68k_load_program(&g_m68k, seeds[run]);

        for (uint32_t step = 0; step < 600000u; step++) {
            m68k_step(&g_m68k);
            if (g_m68k.halted) break;
        }

        // Fold architectural register file + USP/SSP + counters
        for (int i = 0; i < 8; i++) {
            total = mix64(total, g_m68k.d[i]);
            total = mix64(total, g_m68k.a[i]);
        }
        total = mix64(total, ((uint64_t)g_m68k.usp << 32) | g_m68k.ssp);
        total = mix64(total, ((uint64_t)g_m68k.pc << 16) | g_m68k.sr);
        total = mix64(total, g_m68k.insn_count);
        total = mix64(total, g_m68k.cycles);
        total = mix64(total, ((uint64_t)g_m68k.line_a_traps << 32) | g_m68k.line_f_traps);
        total = mix64(total, ((uint64_t)g_m68k.movem_count << 32) | g_m68k.bcd_count);
        total = mix64(total, ((uint64_t)g_m68k.trap_count << 32) | g_m68k.halted);

        // SIMD128 vector digest of BCD ledger + sorted array + DSP output
        uint64_t simd_bcd = m68k_simd_ram_digest(&g_m68k.ram[0x010000], 0x2000u, seeds[run]);
        uint64_t simd_dsp = m68k_simd_ram_digest(&g_m68k.ram[0x020000], 0x9000u, seeds[run] ^ 0x55AAu);
        total = mix64(total, simd_bcd);
        total = mix64(total, simd_dsp);

        // Vendored xxHash (XXH64) over exception counters, BCD ledger, and sorted integer array
        uint64_t xxh_meta = XXH64(&g_m68k.ram[0x000800], 0x40u, seeds[run]);
        uint64_t xxh_bcd  = XXH64(&g_m68k.ram[0x010000], 0x0800u, seeds[run] + 1u);
        uint64_t xxh_sort = XXH64(&g_m68k.ram[0x020000], 512u * 4u, seeds[run] + 2u);
        total = mix64(total, xxh_meta);
        total = mix64(total, xxh_bcd);
        total = mix64(total, xxh_sort);
    }

    return total;
}
