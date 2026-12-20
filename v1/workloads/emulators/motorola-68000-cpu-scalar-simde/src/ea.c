#include "m68k.h"

// Compute 68000 brief extension word indexed offset: (d8, Base, Xn.W/L)
static uint32_t decode_brief_ext(M68K *cpu, uint32_t base) {
    uint16_t ext = m68k_fetch16(cpu);
    int32_t disp = (int8_t)(ext & 0xFFu);
    uint32_t xreg = (ext >> 12) & 7u;
    int is_addr = (ext & 0x8000u) != 0;
    int is_long = (ext & 0x0800u) != 0;
    uint32_t xval = is_addr ? cpu->a[xreg] : cpu->d[xreg];
    int32_t idx = is_long ? (int32_t)xval : (int32_t)(int16_t)(xval & 0xFFFFu);
    return (base + (uint32_t)disp + (uint32_t)idx) & 0x00FFFFFFu;
}

static uint32_t step_size(uint32_t reg, uint32_t size) {
    // MC68000 hardware rule: byte post-inc/pre-dec on A7 adjusts SP by 2 to keep stack word-aligned
    if (size == SZ_B && reg == 7u) return 2u;
    return size;
}

M68K_EA m68k_resolve_ea(M68K *cpu, uint32_t mode, uint32_t reg, uint32_t size) {
    M68K_EA ea;
    ea.kind = 2;
    ea.reg = (uint8_t)reg;
    ea.addr = 0;

    switch (mode) {
    case 0: // Dn
        ea.kind = 0;
        return ea;
    case 1: // An
        ea.kind = 1;
        return ea;
    case 2: // (An)
        ea.addr = cpu->a[reg] & 0x00FFFFFFu;
        return ea;
    case 3: // (An)+
        ea.addr = cpu->a[reg] & 0x00FFFFFFu;
        cpu->a[reg] = (cpu->a[reg] + step_size(reg, size)) & 0x00FFFFFFu;
        return ea;
    case 4: // -(An)
        cpu->a[reg] = (cpu->a[reg] - step_size(reg, size)) & 0x00FFFFFFu;
        ea.addr = cpu->a[reg] & 0x00FFFFFFu;
        return ea;
    case 5: { // (d16, An)
        int16_t d16 = (int16_t)m68k_fetch16(cpu);
        ea.addr = (cpu->a[reg] + (uint32_t)(int32_t)d16) & 0x00FFFFFFu;
        return ea;
    }
    case 6: // (d8, An, Xn)
        ea.addr = decode_brief_ext(cpu, cpu->a[reg]);
        return ea;
    case 7:
        switch (reg) {
        case 0: { // (xxx).W
            int16_t a16 = (int16_t)m68k_fetch16(cpu);
            ea.addr = (uint32_t)(int32_t)a16 & 0x00FFFFFFu;
            return ea;
        }
        case 1: // (xxx).L
            ea.addr = m68k_fetch32(cpu) & 0x00FFFFFFu;
            return ea;
        case 2: { // (d16, PC)
            uint32_t pc_base = cpu->pc;
            int16_t d16 = (int16_t)m68k_fetch16(cpu);
            ea.addr = (pc_base + (uint32_t)(int32_t)d16) & 0x00FFFFFFu;
            return ea;
        }
        case 3: { // (d8, PC, Xn)
            uint32_t pc_base = cpu->pc;
            ea.addr = decode_brief_ext(cpu, pc_base);
            return ea;
        }
        case 4: // #imm
            ea.kind = 3;
            if (size == SZ_L) {
                ea.addr = m68k_fetch32(cpu);
            } else if (size == SZ_W) {
                ea.addr = m68k_fetch16(cpu);
            } else {
                ea.addr = m68k_fetch16(cpu) & 0xFFu;
            }
            return ea;
        }
        break;
    }
    return ea;
}

uint32_t m68k_ea_addr(M68K *cpu, uint32_t mode, uint32_t reg) {
    M68K_EA ea = m68k_resolve_ea(cpu, mode, reg, SZ_L);
    return ea.addr;
}

uint32_t m68k_ea_read(M68K *cpu, const M68K_EA *ea, uint32_t size) {
    if (ea->kind == 0) {
        uint32_t v = cpu->d[ea->reg];
        if (size == SZ_B) return v & 0xFFu;
        if (size == SZ_W) return v & 0xFFFFu;
        return v;
    }
    if (ea->kind == 1) {
        uint32_t v = cpu->a[ea->reg];
        if (size == SZ_W) return v & 0xFFFFu;
        return v;
    }
    if (ea->kind == 3) {
        return ea->addr;
    }
    if (size == SZ_B) return m68k_read8(cpu, ea->addr);
    if (size == SZ_W) return m68k_read16(cpu, ea->addr);
    return m68k_read32(cpu, ea->addr);
}

void m68k_ea_write(M68K *cpu, const M68K_EA *ea, uint32_t size, uint32_t val) {
    if (ea->kind == 0) {
        if (size == SZ_B) {
            cpu->d[ea->reg] = (cpu->d[ea->reg] & 0xFFFFFF00u) | (val & 0xFFu);
        } else if (size == SZ_W) {
            cpu->d[ea->reg] = (cpu->d[ea->reg] & 0xFFFF0000u) | (val & 0xFFFFu);
        } else {
            cpu->d[ea->reg] = val;
        }
        return;
    }
    if (ea->kind == 1) {
        if (size == SZ_W) {
            cpu->a[ea->reg] = (uint32_t)(int32_t)(int16_t)(val & 0xFFFFu);
        } else {
            cpu->a[ea->reg] = val;
        }
        return;
    }
    if (ea->kind == 2) {
        if (size == SZ_B) m68k_write8(cpu, ea->addr, (uint8_t)(val & 0xFFu));
        else if (size == SZ_W) m68k_write16(cpu, ea->addr, (uint16_t)(val & 0xFFFFu));
        else m68k_write32(cpu, ea->addr, val);
    }
}
