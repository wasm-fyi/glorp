#include "m68k.h"
#include <string.h>
#include <wasm_simd128.h>

void m68k_reset(M68K *cpu) {
    memset(cpu, 0, sizeof(*cpu));
    cpu->sr = SR_S | 0x0700u; // Supervisor mode, IPL=7
}

uint8_t m68k_read8(M68K *cpu, uint32_t addr) {
    uint32_t a = addr & 0x00FFFFFFu;
    if (a < M68K_RAM_SIZE) {
        return cpu->ram[a];
    }
    if (a >= M68K_ROM_BASE && a < M68K_ROM_BASE + M68K_ROM_SIZE) {
        return cpu->rom[a - M68K_ROM_BASE];
    }
    return 0;
}

uint16_t m68k_read16(M68K *cpu, uint32_t addr) {
    uint32_t a = addr & 0x00FFFFFFu;
    if (a + 1u < M68K_RAM_SIZE) {
        return ((uint16_t)cpu->ram[a] << 8) | (uint16_t)cpu->ram[a + 1u];
    }
    if (a >= M68K_ROM_BASE && a + 1u < M68K_ROM_BASE + M68K_ROM_SIZE) {
        uint32_t off = a - M68K_ROM_BASE;
        return ((uint16_t)cpu->rom[off] << 8) | (uint16_t)cpu->rom[off + 1u];
    }
    return ((uint16_t)m68k_read8(cpu, a) << 8) | (uint16_t)m68k_read8(cpu, a + 1u);
}

uint32_t m68k_read32(M68K *cpu, uint32_t addr) {
    uint32_t a = addr & 0x00FFFFFFu;
    if (a + 3u < M68K_RAM_SIZE) {
        return ((uint32_t)cpu->ram[a] << 24) |
               ((uint32_t)cpu->ram[a + 1u] << 16) |
               ((uint32_t)cpu->ram[a + 2u] << 8) |
               (uint32_t)cpu->ram[a + 3u];
    }
    if (a >= M68K_ROM_BASE && a + 3u < M68K_ROM_BASE + M68K_ROM_SIZE) {
        uint32_t off = a - M68K_ROM_BASE;
        return ((uint32_t)cpu->rom[off] << 24) |
               ((uint32_t)cpu->rom[off + 1u] << 16) |
               ((uint32_t)cpu->rom[off + 2u] << 8) |
               (uint32_t)cpu->rom[off + 3u];
    }
    return ((uint32_t)m68k_read16(cpu, a) << 16) | (uint32_t)m68k_read16(cpu, a + 2u);
}

void m68k_write8(M68K *cpu, uint32_t addr, uint8_t val) {
    uint32_t a = addr & 0x00FFFFFFu;
    if (a < M68K_RAM_SIZE) {
        cpu->ram[a] = val;
    } else if (a == M68K_IO_HALT && val != 0) {
        cpu->halted = 1;
    }
}

void m68k_write16(M68K *cpu, uint32_t addr, uint16_t val) {
    uint32_t a = addr & 0x00FFFFFFu;
    if (a + 1u < M68K_RAM_SIZE) {
        cpu->ram[a] = (uint8_t)(val >> 8);
        cpu->ram[a + 1u] = (uint8_t)(val & 0xFFu);
    } else if (a == M68K_IO_HALT && val != 0) {
        cpu->halted = 1;
    }
}

void m68k_write32(M68K *cpu, uint32_t addr, uint32_t val) {
    uint32_t a = addr & 0x00FFFFFFu;
    if (a + 3u < M68K_RAM_SIZE) {
        cpu->ram[a]      = (uint8_t)(val >> 24);
        cpu->ram[a + 1u] = (uint8_t)(val >> 16);
        cpu->ram[a + 2u] = (uint8_t)(val >> 8);
        cpu->ram[a + 3u] = (uint8_t)(val & 0xFFu);
    } else if (a == M68K_IO_HALT && val != 0) {
        cpu->halted = 1;
    }
}

uint16_t m68k_fetch16(M68K *cpu) {
    uint16_t w = m68k_read16(cpu, cpu->pc);
    cpu->pc = (cpu->pc + 2u) & 0x00FFFFFFu;
    return w;
}

uint32_t m68k_fetch32(M68K *cpu) {
    uint32_t l = m68k_read32(cpu, cpu->pc);
    cpu->pc = (cpu->pc + 4u) & 0x00FFFFFFu;
    return l;
}

// Switch Supervisor / User stack pointers (A7 <-> USP / SSP) whenever SR.S changes!
void m68k_set_sr(M68K *cpu, uint16_t new_sr) {
    new_sr &= SR_MASK;
    int old_s = (cpu->sr & SR_S) != 0;
    int new_s = (new_sr & SR_S) != 0;
    if (old_s != new_s) {
        if (new_s) {
            cpu->usp = cpu->a[7];
            cpu->a[7] = cpu->ssp;
        } else {
            cpu->ssp = cpu->a[7];
            cpu->a[7] = cpu->usp;
        }
    }
    cpu->sr = new_sr;
}

void m68k_push16(M68K *cpu, uint16_t val) {
    cpu->a[7] = (cpu->a[7] - 2u) & 0x00FFFFFFu;
    m68k_write16(cpu, cpu->a[7], val);
}

void m68k_push32(M68K *cpu, uint32_t val) {
    cpu->a[7] = (cpu->a[7] - 4u) & 0x00FFFFFFu;
    m68k_write32(cpu, cpu->a[7], val);
}

uint16_t m68k_pop16(M68K *cpu) {
    uint16_t val = m68k_read16(cpu, cpu->a[7]);
    cpu->a[7] = (cpu->a[7] + 2u) & 0x00FFFFFFu;
    return val;
}

uint32_t m68k_pop32(M68K *cpu) {
    uint32_t val = m68k_read32(cpu, cpu->a[7]);
    cpu->a[7] = (cpu->a[7] + 4u) & 0x00FFFFFFu;
    return val;
}

void m68k_exception(M68K *cpu, uint32_t vector) {
    uint16_t old_sr = cpu->sr;
    uint32_t old_pc = cpu->pc;
    // Enter supervisor mode (swaps USP -> SSP if currently in User mode!) and clear Trace bit
    m68k_set_sr(cpu, (uint16_t)((old_sr | SR_S) & ~SR_T));
    m68k_push32(cpu, old_pc);
    m68k_push16(cpu, old_sr);
    cpu->pc = m68k_read32(cpu, vector * 4u) & 0x00FFFFFFu;
    cpu->cycles += 34u;
}

// SIMD128 4-lane vector fold over the 68000's 24-bit memory bus buffer
uint64_t m68k_simd_ram_digest(const uint8_t *buf, size_t len, uint32_t seed) {
    v128_t acc0 = wasm_i32x4_make(
        (int32_t)(seed ^ 0x9E3779B9u),
        (int32_t)(seed ^ 0x85EBCA6Bu),
        (int32_t)(seed ^ 0xC2B2AE35u),
        (int32_t)(seed ^ 0x27D4EB2Fu));
    v128_t acc1 = wasm_i32x4_splat((int32_t)(seed + 0x165667B1u));
    const v128_t mul_k = wasm_i32x4_make(0x01000193, 0x1b873593, 0x2c1b3c6d, 0x297a2d39);

    size_t i = 0;
    for (; i + 16u <= len; i += 16u) {
        v128_t v = wasm_v128_load(buf + i);
        v128_t x = wasm_v128_xor(acc0, v);
        acc0 = wasm_i32x4_add(wasm_i32x4_mul(x, mul_k), wasm_i32x4_shr(acc1, 7));
        acc1 = wasm_v128_xor(wasm_i32x4_shl(acc1, 5), acc0);
    }

    uint32_t l0 = (uint32_t)wasm_i32x4_extract_lane(acc0, 0) ^ (uint32_t)wasm_i32x4_extract_lane(acc1, 3);
    uint32_t l1 = (uint32_t)wasm_i32x4_extract_lane(acc0, 1) ^ (uint32_t)wasm_i32x4_extract_lane(acc1, 2);
    uint32_t l2 = (uint32_t)wasm_i32x4_extract_lane(acc0, 2) ^ (uint32_t)wasm_i32x4_extract_lane(acc1, 1);
    uint32_t l3 = (uint32_t)wasm_i32x4_extract_lane(acc0, 3) ^ (uint32_t)wasm_i32x4_extract_lane(acc1, 0);

    uint64_t hi = ((uint64_t)l0 << 32) | (uint64_t)l1;
    uint64_t lo = ((uint64_t)l2 << 32) | (uint64_t)l3;
    return hi ^ (lo * 0x9E3779B97F4A7C15ULL);
}
