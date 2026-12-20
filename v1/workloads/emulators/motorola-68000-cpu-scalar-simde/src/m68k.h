#ifndef M68K_H
#define M68K_H

#include <stdint.h>
#include <stddef.h>

// MC68000 Status Register bits
#define SR_C   0x0001u
#define SR_V   0x0002u
#define SR_Z   0x0004u
#define SR_N   0x0008u
#define SR_X   0x0010u
#define SR_CCR 0x001Fu
#define SR_IPL 0x0700u
#define SR_S   0x2000u
#define SR_T   0x8000u
#define SR_MASK 0xA71Fu

// MC68000 Exception Vectors
#define VEC_ILLEGAL   4u
#define VEC_ZERO_DIV  5u
#define VEC_CHK       6u
#define VEC_TRAPV     7u
#define VEC_PRIVILEGE 8u
#define VEC_TRACE     9u
#define VEC_LINE_A    10u
#define VEC_LINE_F    11u
#define VEC_TRAP_BASE 32u

// 24-bit address space regions
#define M68K_RAM_SIZE (512u * 1024u) // 0x000000 .. 0x07FFFF
#define M68K_ROM_BASE 0x00F00000u
#define M68K_ROM_SIZE (64u * 1024u)  // 0xF00000 .. 0xF0FFFF
#define M68K_IO_HALT  0x00FF0000u

// Operand sizes
#define SZ_B 1u
#define SZ_W 2u
#define SZ_L 4u

typedef struct {
    uint32_t d[8];
    uint32_t a[8]; // a[7] is active stack pointer (SSP if SR_S, else USP)
    uint32_t usp;  // saved User Stack Pointer when in Supervisor mode
    uint32_t ssp;  // saved Supervisor Stack Pointer when in User mode
    uint32_t pc;
    uint16_t sr;

    uint64_t insn_count;
    uint64_t cycles;
    uint32_t line_a_traps;
    uint32_t line_f_traps;
    uint32_t trap_count;
    uint32_t movem_count;
    uint32_t bcd_count;
    uint32_t halted;

    uint8_t ram[M68K_RAM_SIZE];
    uint8_t rom[M68K_ROM_SIZE];
} M68K;

// Effective address descriptor
typedef struct {
    uint8_t  kind;  // 0=Dreg, 1=Areg, 2=Mem, 3=Imm
    uint8_t  reg;
    uint32_t addr;  // 24-bit address or immediate value
} M68K_EA;

// bus.c
void     m68k_reset(M68K *cpu);
uint8_t  m68k_read8(M68K *cpu, uint32_t addr);
uint16_t m68k_read16(M68K *cpu, uint32_t addr);
uint32_t m68k_read32(M68K *cpu, uint32_t addr);
void     m68k_write8(M68K *cpu, uint32_t addr, uint8_t val);
void     m68k_write16(M68K *cpu, uint32_t addr, uint16_t val);
void     m68k_write32(M68K *cpu, uint32_t addr, uint32_t val);
uint16_t m68k_fetch16(M68K *cpu);
uint32_t m68k_fetch32(M68K *cpu);
void     m68k_set_sr(M68K *cpu, uint16_t new_sr);
void     m68k_push16(M68K *cpu, uint16_t val);
void     m68k_push32(M68K *cpu, uint32_t val);
uint16_t m68k_pop16(M68K *cpu);
uint32_t m68k_pop32(M68K *cpu);
void     m68k_exception(M68K *cpu, uint32_t vector);
uint64_t m68k_simd_ram_digest(const uint8_t *buf, size_t len, uint32_t seed);

// ea.c
M68K_EA  m68k_resolve_ea(M68K *cpu, uint32_t mode, uint32_t reg, uint32_t size);
uint32_t m68k_ea_read(M68K *cpu, const M68K_EA *ea, uint32_t size);
void     m68k_ea_write(M68K *cpu, const M68K_EA *ea, uint32_t size, uint32_t val);
uint32_t m68k_ea_addr(M68K *cpu, uint32_t mode, uint32_t reg);

// alu.c
int      m68k_cond(const M68K *cpu, uint32_t cc);
void     m68k_set_nz(M68K *cpu, uint32_t val, uint32_t size);
uint32_t m68k_add(M68K *cpu, uint32_t dst, uint32_t src, uint32_t size, int with_x);
uint32_t m68k_sub(M68K *cpu, uint32_t dst, uint32_t src, uint32_t size, int with_x, int set_x);
uint8_t  m68k_abcd(M68K *cpu, uint8_t dst, uint8_t src);
uint8_t  m68k_sbcd(M68K *cpu, uint8_t dst, uint8_t src);
uint32_t m68k_shift(M68K *cpu, uint32_t val, uint32_t size, uint32_t type, uint32_t dir_left, uint32_t count);

// exec.c
void     m68k_step(M68K *cpu);

// programs.c
void     m68k_load_program(M68K *cpu, uint32_t seed);

#endif
