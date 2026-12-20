#include "lc3.h"

void *memset(void *dst, int c, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    uint8_t v = (uint8_t)c;
    for (size_t i = 0; i < n; ++i) d[i] = v;
    return dst;
}

void *memcpy(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    for (size_t i = 0; i < n; ++i) d[i] = s[i];
    return dst;
}

static inline uint16_t sext(uint16_t x, int bit_count) {
    uint16_t sign = (uint16_t)(1u << (bit_count - 1));
    if (x & sign) {
        x |= (uint16_t)(0xFFFFu << bit_count);
    }
    return x;
}

static inline void update_flags(Lc3Cpu *cpu, uint16_t reg) {
    uint16_t val = cpu->r[reg];
    if (val == 0) {
        cpu->cond = FL_ZRO;
    } else if (val & 0x8000u) {
        cpu->cond = FL_NEG;
    } else {
        cpu->cond = FL_POS;
    }
}

static inline void push_output(Lc3Cpu *cpu, uint8_t ch) {
    if (cpu->out_len < LC3_IO_CAP) {
        cpu->out_buf[cpu->out_len++] = ch;
    }
}

static uint16_t mem_read(Lc3Cpu *cpu, uint16_t addr) {
    if (addr == MMIO_KBSR) {
        return (cpu->in_pos < cpu->in_len) ? 0x8000u : 0x0000u;
    }
    if (addr == MMIO_KBDR) {
        if (cpu->in_pos < cpu->in_len) {
            return (uint16_t)cpu->in_buf[cpu->in_pos++];
        }
        return 0;
    }
    if (addr == MMIO_DSR) {
        return 0x8000u;
    }
    return cpu->mem[addr];
}

static void mem_write(Lc3Cpu *cpu, uint16_t addr, uint16_t val) {
    if (addr == MMIO_DDR) {
        push_output(cpu, (uint8_t)(val & 0xFFu));
        cpu->mem[addr] = val;
        return;
    }
    if (addr == MMIO_MCR) {
        cpu->mem[addr] = val;
        if ((val & 0x8000u) == 0) {
            cpu->halted = 1;
        }
        return;
    }
    cpu->mem[addr] = val;
}

void lc3_init(Lc3Cpu *cpu) {
    for (uint32_t i = 0; i < LC3_MEM_SIZE; ++i) {
        cpu->mem[i] = 0;
    }
    for (int i = 0; i < 8; ++i) {
        cpu->r[i] = 0;
    }
    cpu->pc = 0x3000u;
    cpu->cond = FL_ZRO;
    cpu->psr = 0x8002u;
    cpu->halted = 0;
    cpu->cycles = 0;
    cpu->in_len = 0;
    cpu->in_pos = 0;
    cpu->out_len = 0;
    cpu->mem[MMIO_MCR] = 0x8000u;
}

void lc3_set_input(Lc3Cpu *cpu, const uint8_t *data, uint16_t len) {
    uint16_t n = (len > LC3_IO_CAP) ? LC3_IO_CAP : len;
    for (uint16_t i = 0; i < n; ++i) {
        cpu->in_buf[i] = data[i];
    }
    cpu->in_len = n;
    cpu->in_pos = 0;
}

static void exec_trap(Lc3Cpu *cpu, uint16_t trapvec) {
    cpu->r[7] = cpu->pc;
    switch (trapvec) {
        case TRAP_GETC:
            if (cpu->in_pos < cpu->in_len) {
                cpu->r[0] = (uint16_t)cpu->in_buf[cpu->in_pos++];
            } else {
                cpu->r[0] = 0;
            }
            update_flags(cpu, 0);
            break;
        case TRAP_OUT:
            push_output(cpu, (uint8_t)(cpu->r[0] & 0xFFu));
            break;
        case TRAP_PUTS: {
            uint16_t addr = cpu->r[0];
            uint16_t ch = mem_read(cpu, addr);
            while (ch != 0) {
                push_output(cpu, (uint8_t)(ch & 0xFFu));
                addr = (uint16_t)(addr + 1u);
                ch = mem_read(cpu, addr);
            }
            break;
        }
        case TRAP_IN:
            push_output(cpu, (uint8_t)'>');
            if (cpu->in_pos < cpu->in_len) {
                cpu->r[0] = (uint16_t)cpu->in_buf[cpu->in_pos++];
                push_output(cpu, (uint8_t)(cpu->r[0] & 0xFFu));
            } else {
                cpu->r[0] = 0;
            }
            update_flags(cpu, 0);
            break;
        case TRAP_PUTSP: {
            uint16_t addr = cpu->r[0];
            uint16_t w = mem_read(cpu, addr);
            while (w != 0) {
                uint8_t c1 = (uint8_t)(w & 0xFFu);
                push_output(cpu, c1);
                uint8_t c2 = (uint8_t)(w >> 8);
                if (c2 != 0) {
                    push_output(cpu, c2);
                }
                addr = (uint16_t)(addr + 1u);
                w = mem_read(cpu, addr);
            }
            break;
        }
        case TRAP_HALT:
            cpu->mem[MMIO_MCR] &= 0x7FFFu;
            cpu->halted = 1;
            break;
        default:
            cpu->halted = 1;
            break;
    }
}

int lc3_step(Lc3Cpu *cpu) {
    if (cpu->halted) return 0;

    uint16_t instr = mem_read(cpu, cpu->pc);
    cpu->pc = (uint16_t)(cpu->pc + 1u);
    uint16_t op = instr >> 12;

    switch (op) {
        case OP_ADD: {
            uint16_t dr = (instr >> 9) & 0x7u;
            uint16_t sr1 = (instr >> 6) & 0x7u;
            if ((instr >> 5) & 0x1u) {
                uint16_t imm5 = sext(instr & 0x1Fu, 5);
                cpu->r[dr] = (uint16_t)(cpu->r[sr1] + imm5);
            } else {
                uint16_t sr2 = instr & 0x7u;
                cpu->r[dr] = (uint16_t)(cpu->r[sr1] + cpu->r[sr2]);
            }
            update_flags(cpu, dr);
            break;
        }
        case OP_AND: {
            uint16_t dr = (instr >> 9) & 0x7u;
            uint16_t sr1 = (instr >> 6) & 0x7u;
            if ((instr >> 5) & 0x1u) {
                uint16_t imm5 = sext(instr & 0x1Fu, 5);
                cpu->r[dr] = (uint16_t)(cpu->r[sr1] & imm5);
            } else {
                uint16_t sr2 = instr & 0x7u;
                cpu->r[dr] = (uint16_t)(cpu->r[sr1] & cpu->r[sr2]);
            }
            update_flags(cpu, dr);
            break;
        }
        case OP_NOT: {
            uint16_t dr = (instr >> 9) & 0x7u;
            uint16_t sr = (instr >> 6) & 0x7u;
            cpu->r[dr] = (uint16_t)(~cpu->r[sr]);
            update_flags(cpu, dr);
            break;
        }
        case OP_BR: {
            uint16_t cond_flag = (instr >> 9) & 0x7u;
            uint16_t pc_off = sext(instr & 0x1FFu, 9);
            if (cond_flag & cpu->cond) {
                cpu->pc = (uint16_t)(cpu->pc + pc_off);
            }
            break;
        }
        case OP_JMP: {
            uint16_t base_r = (instr >> 6) & 0x7u;
            cpu->pc = cpu->r[base_r];
            break;
        }
        case OP_JSR: {
            cpu->r[7] = cpu->pc;
            if ((instr >> 11) & 0x1u) {
                uint16_t pc_off = sext(instr & 0x7FFu, 11);
                cpu->pc = (uint16_t)(cpu->pc + pc_off);
            } else {
                uint16_t base_r = (instr >> 6) & 0x7u;
                cpu->pc = cpu->r[base_r];
            }
            break;
        }
        case OP_LD: {
            uint16_t dr = (instr >> 9) & 0x7u;
            uint16_t pc_off = sext(instr & 0x1FFu, 9);
            cpu->r[dr] = mem_read(cpu, (uint16_t)(cpu->pc + pc_off));
            update_flags(cpu, dr);
            break;
        }
        case OP_LDI: {
            uint16_t dr = (instr >> 9) & 0x7u;
            uint16_t pc_off = sext(instr & 0x1FFu, 9);
            uint16_t ptr = mem_read(cpu, (uint16_t)(cpu->pc + pc_off));
            cpu->r[dr] = mem_read(cpu, ptr);
            update_flags(cpu, dr);
            break;
        }
        case OP_LDR: {
            uint16_t dr = (instr >> 9) & 0x7u;
            uint16_t base_r = (instr >> 6) & 0x7u;
            uint16_t off6 = sext(instr & 0x3Fu, 6);
            cpu->r[dr] = mem_read(cpu, (uint16_t)(cpu->r[base_r] + off6));
            update_flags(cpu, dr);
            break;
        }
        case OP_LEA: {
            uint16_t dr = (instr >> 9) & 0x7u;
            uint16_t pc_off = sext(instr & 0x1FFu, 9);
            cpu->r[dr] = (uint16_t)(cpu->pc + pc_off);
            update_flags(cpu, dr);
            break;
        }
        case OP_ST: {
            uint16_t sr = (instr >> 9) & 0x7u;
            uint16_t pc_off = sext(instr & 0x1FFu, 9);
            mem_write(cpu, (uint16_t)(cpu->pc + pc_off), cpu->r[sr]);
            break;
        }
        case OP_STI: {
            uint16_t sr = (instr >> 9) & 0x7u;
            uint16_t pc_off = sext(instr & 0x1FFu, 9);
            uint16_t ptr = mem_read(cpu, (uint16_t)(cpu->pc + pc_off));
            mem_write(cpu, ptr, cpu->r[sr]);
            break;
        }
        case OP_STR: {
            uint16_t sr = (instr >> 9) & 0x7u;
            uint16_t base_r = (instr >> 6) & 0x7u;
            uint16_t off6 = sext(instr & 0x3Fu, 6);
            mem_write(cpu, (uint16_t)(cpu->r[base_r] + off6), cpu->r[sr]);
            break;
        }
        case OP_TRAP:
            exec_trap(cpu, instr & 0xFFu);
            break;
        case OP_RTI:
        case OP_RES:
        default:
            cpu->halted = 1;
            break;
    }

    cpu->cycles += 1;
    return !cpu->halted;
}

uint64_t lc3_run(Lc3Cpu *cpu, uint32_t max_steps) {
    uint32_t n = 0;
    while (!cpu->halted && n < max_steps) {
        lc3_step(cpu);
        n++;
    }
    return cpu->cycles;
}
