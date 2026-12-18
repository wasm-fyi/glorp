#include "pic16f84.h"
#include <stdint.h>

static Pic16F84 g_pic;

static inline uint64_t fnv1a_u64(uint64_t h, uint64_t v) {
    h ^= v;
    return h * 1099511628211ULL;
}

uint64_t benchmark(void) {
    uint64_t h = 14695981039346656037ULL;

    pic_load_firmware(&g_pic);
    pic_run(&g_pic, 10000u);

    if (!g_pic.halted || g_pic.out_len != 11u || g_pic.isr_count == 0u) {
        return 0xDEAD0001ULL;
    }

    /* Verify lookup table outputs (out[1..8]) and EEPROM readback (out[9] == out[0]) */
    static const uint8_t kLut[8] = {0x11u, 0x22u, 0x44u, 0x88u, 0x99u, 0xAAu, 0xCCu, 0xF0u};
    for (int i = 0; i < 8; ++i) {
        if (g_pic.out_buf[1 + i] != kLut[i]) {
            return 0xDEAD0002ULL;
        }
    }
    if (g_pic.out_buf[9] != g_pic.out_buf[0] || g_pic.eeprom[5] != g_pic.out_buf[0]) {
        return 0xDEAD0003ULL;
    }

    h = fnv1a_u64(h, g_pic.w);
    h = fnv1a_u64(h, g_pic.pc);
    h = fnv1a_u64(h, g_pic.ram[REG_STATUS]);
    h = fnv1a_u64(h, g_pic.cycles);
    h = fnv1a_u64(h, g_pic.isr_count);
    for (uint16_t i = 0; i < g_pic.out_len; ++i) {
        h = fnv1a_u64(h, g_pic.out_buf[i]);
    }
    for (uint16_t addr = 0x20u; addr <= 0x2Fu; ++addr) {
        h = fnv1a_u64(h, g_pic.ram[addr]);
    }
    return h;
}
