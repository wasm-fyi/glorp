#ifndef LC3_H
#define LC3_H

#include <stdint.h>
#include <stddef.h>

enum {
    OP_BR   = 0,
    OP_ADD  = 1,
    OP_LD   = 2,
    OP_ST   = 3,
    OP_JSR  = 4,
    OP_AND  = 5,
    OP_LDR  = 6,
    OP_STR  = 7,
    OP_RTI  = 8,
    OP_NOT  = 9,
    OP_LDI  = 10,
    OP_STI  = 11,
    OP_JMP  = 12,
    OP_RES  = 13,
    OP_LEA  = 14,
    OP_TRAP = 15
};

enum {
    FL_POS = 1 << 0,
    FL_ZRO = 1 << 1,
    FL_NEG = 1 << 2
};

enum {
    TRAP_GETC  = 0x20,
    TRAP_OUT   = 0x21,
    TRAP_PUTS  = 0x22,
    TRAP_IN    = 0x23,
    TRAP_PUTSP = 0x24,
    TRAP_HALT  = 0x25
};

enum {
    MMIO_KBSR = 0xFE00,
    MMIO_KBDR = 0xFE02,
    MMIO_DSR  = 0xFE04,
    MMIO_DDR  = 0xFE06,
    MMIO_MCR  = 0xFFFE
};

#define LC3_MEM_SIZE 65536u
#define LC3_IO_CAP   256u

typedef struct {
    uint16_t mem[LC3_MEM_SIZE];
    uint16_t r[8];
    uint16_t pc;
    uint16_t cond;
    uint16_t psr;
    uint8_t halted;
    uint64_t cycles;

    uint8_t in_buf[LC3_IO_CAP];
    uint16_t in_len;
    uint16_t in_pos;

    uint8_t out_buf[LC3_IO_CAP];
    uint16_t out_len;
} Lc3Cpu;

void lc3_init(Lc3Cpu *cpu);
void lc3_set_input(Lc3Cpu *cpu, const uint8_t *data, uint16_t len);
int lc3_step(Lc3Cpu *cpu);
uint64_t lc3_run(Lc3Cpu *cpu, uint32_t max_steps);

void lc3_load_fib_program(Lc3Cpu *cpu);
void lc3_load_io_program(Lc3Cpu *cpu);

#endif
