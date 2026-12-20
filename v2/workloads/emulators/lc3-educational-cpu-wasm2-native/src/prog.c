#include "lc3.h"

static inline uint16_t op_add_reg(uint16_t dr, uint16_t sr1, uint16_t sr2) {
    return (uint16_t)((OP_ADD << 12) | (dr << 9) | (sr1 << 6) | sr2);
}
static inline uint16_t op_add_imm(uint16_t dr, uint16_t sr1, int imm5) {
    return (uint16_t)((OP_ADD << 12) | (dr << 9) | (sr1 << 6) | 0x20u | (imm5 & 0x1Fu));
}
static inline uint16_t op_and_reg(uint16_t dr, uint16_t sr1, uint16_t sr2) {
    return (uint16_t)((OP_AND << 12) | (dr << 9) | (sr1 << 6) | sr2);
}
static inline uint16_t op_and_imm(uint16_t dr, uint16_t sr1, int imm5) {
    return (uint16_t)((OP_AND << 12) | (dr << 9) | (sr1 << 6) | 0x20u | (imm5 & 0x1Fu));
}
static inline uint16_t op_not(uint16_t dr, uint16_t sr) {
    return (uint16_t)((OP_NOT << 12) | (dr << 9) | (sr << 6) | 0x3Fu);
}
static inline uint16_t op_br(uint16_t nzp, int off9) {
    return (uint16_t)((OP_BR << 12) | (nzp << 9) | (off9 & 0x1FFu));
}
static inline uint16_t op_jmp(uint16_t br) {
    return (uint16_t)((OP_JMP << 12) | (br << 6));
}
static inline uint16_t op_jsr(int off11) {
    return (uint16_t)((OP_JSR << 12) | 0x0800u | (off11 & 0x7FFu));
}
static inline uint16_t op_jsrr(uint16_t br) {
    return (uint16_t)((OP_JSR << 12) | (br << 6));
}
static inline uint16_t op_ld(uint16_t dr, int off9) {
    return (uint16_t)((OP_LD << 12) | (dr << 9) | (off9 & 0x1FFu));
}
static inline uint16_t op_ldi(uint16_t dr, int off9) {
    return (uint16_t)((OP_LDI << 12) | (dr << 9) | (off9 & 0x1FFu));
}
static inline uint16_t op_ldr(uint16_t dr, uint16_t br, int off6) {
    return (uint16_t)((OP_LDR << 12) | (dr << 9) | (br << 6) | (off6 & 0x3Fu));
}
static inline uint16_t op_lea(uint16_t dr, int off9) {
    return (uint16_t)((OP_LEA << 12) | (dr << 9) | (off9 & 0x1FFu));
}
static inline uint16_t op_st(uint16_t sr, int off9) {
    return (uint16_t)((OP_ST << 12) | (sr << 9) | (off9 & 0x1FFu));
}
static inline uint16_t op_sti(uint16_t sr, int off9) {
    return (uint16_t)((OP_STI << 12) | (sr << 9) | (off9 & 0x1FFu));
}
static inline uint16_t op_str(uint16_t sr, uint16_t br, int off6) {
    return (uint16_t)((OP_STR << 12) | (sr << 9) | (br << 6) | (off6 & 0x3Fu));
}
static inline uint16_t op_trap(uint16_t vec) {
    return (uint16_t)((OP_TRAP << 12) | (vec & 0xFFu));
}

static inline int rel_off(uint16_t target, uint16_t cur_pc) {
    return (int)target - (int)(cur_pc + 1u);
}

/*
 * Program 1 at 0x3000:
 * Computes recursive Fibonacci(n) for n = 1..10 using stack R6,
 * writes results into table at 0x4000 via STR, exercises STI/LDI,
 * prints header via PUTS & PUTSP, prints ASCII letter via OUT, and halts via TRAP HALT.
 */
void lc3_load_fib_program(Lc3Cpu *cpu) {
    uint16_t *m = cpu->mem;
    cpu->pc = 0x3000u;

    const uint16_t ADDR_STACK   = 0x3080u;
    const uint16_t ADDR_OUTPTR  = 0x3081u;
    const uint16_t ADDR_COUNT   = 0x3082u;
    const uint16_t ADDR_SUB_FIB = 0x3083u;
    const uint16_t ADDR_STR     = 0x3084u;
    const uint16_t ADDR_STRP    = 0x3090u;

    m[ADDR_STACK]   = 0xFD00u;
    m[ADDR_OUTPTR]  = 0x4000u;
    m[ADDR_COUNT]   = 10u;
    m[ADDR_SUB_FIB] = 0x3030u;

    m[ADDR_STR + 0] = 'F';
    m[ADDR_STR + 1] = 'I';
    m[ADDR_STR + 2] = 'B';
    m[ADDR_STR + 3] = ':';
    m[ADDR_STR + 4] = 0;

    m[ADDR_STRP + 0] = (uint16_t)('O' | ('K' << 8));
    m[ADDR_STRP + 1] = (uint16_t)('!' | ('\n' << 8));
    m[ADDR_STRP + 2] = 0;

    uint16_t p = 0x3000u;
    m[p] = op_ld(6, rel_off(ADDR_STACK, p)); p++;
    m[p] = op_lea(0, rel_off(ADDR_STR, p)); p++;
    m[p++] = op_trap(TRAP_PUTS);
    m[p] = op_ld(4, rel_off(ADDR_OUTPTR, p)); p++;
    m[p++] = op_and_imm(1, 1, 0);
    m[p++] = op_add_imm(1, 1, 1);
    m[p] = op_ld(5, rel_off(ADDR_COUNT, p)); p++;

    uint16_t loop_pc = p;
    m[p++] = op_add_imm(0, 1, 0);
    m[p] = op_ld(2, rel_off(ADDR_SUB_FIB, p)); p++;
    m[p++] = op_jsrr(2);
    m[p++] = op_str(0, 4, 0);
    m[p++] = op_add_imm(4, 4, 1);
    m[p++] = op_add_imm(1, 1, 1);
    m[p++] = op_add_imm(5, 5, -1);
    m[p] = op_br(FL_POS, rel_off(loop_pc, p)); p++;

    m[p] = op_st(4, rel_off(ADDR_OUTPTR, p)); p++;
    m[p] = op_sti(0, rel_off(ADDR_OUTPTR, p)); p++;
    m[p] = op_ldi(3, rel_off(ADDR_OUTPTR, p)); p++;
    m[p++] = op_add_imm(0, 3, 10);
    m[p++] = op_trap(TRAP_OUT);
    m[p] = op_lea(0, rel_off(ADDR_STRP, p)); p++;
    m[p++] = op_trap(TRAP_PUTSP);
    m[p++] = op_trap(TRAP_HALT);

    /* Recursive fib(n=R0) -> R0 at 0x3030 */
    p = 0x3030u;
    m[p++] = op_add_imm(6, 6, -3);
    m[p++] = op_str(7, 6, 0);
    m[p++] = op_str(1, 6, 1);
    m[p++] = op_str(2, 6, 2);

    m[p++] = op_add_imm(1, 0, -1);
    uint16_t br_base = p;
    m[p++] = op_br(FL_NEG | FL_ZRO, 0);

    m[p++] = op_add_imm(2, 0, 0);
    m[p++] = op_add_imm(0, 2, -1);
    m[p] = op_jsr(rel_off(0x3030u, p)); p++;
    m[p++] = op_add_imm(1, 0, 0);
    m[p++] = op_add_imm(0, 2, -2);
    m[p] = op_jsr(rel_off(0x3030u, p)); p++;
    m[p++] = op_add_reg(0, 0, 1);
    uint16_t br_done = p;
    m[p++] = op_br(FL_POS | FL_ZRO | FL_NEG, 0);

    uint16_t base_pc = p;
    m[br_base] = op_br(FL_NEG | FL_ZRO, rel_off(base_pc, br_base));

    uint16_t done_pc = p;
    m[br_done] = op_br(FL_POS | FL_ZRO | FL_NEG, rel_off(done_pc, br_done));
    m[p++] = op_ldr(7, 6, 0);
    m[p++] = op_ldr(1, 6, 1);
    m[p++] = op_ldr(2, 6, 2);
    m[p++] = op_add_imm(6, 6, 3);
    m[p++] = op_jmp(7);
}

/*
 * Program 2 at 0x3200:
 * Reads characters via TRAP GETC until 0,
 * uppercases 'a'..'z' via NOT/AND/ADD, accumulates checksum,
 * writes transformed chars to MMIO DDR, then halts via MCR (0xFFFE).
 */
void lc3_load_io_program(Lc3Cpu *cpu) {
    uint16_t *m = cpu->mem;
    cpu->pc = 0x3200u;

    const uint16_t ADDR_MASK_CASE = 0x3260u;
    const uint16_t ADDR_NEG_A     = 0x3261u;
    const uint16_t ADDR_NEG_Z     = 0x3262u;
    const uint16_t ADDR_DDR_PTR   = 0x3263u;
    const uint16_t ADDR_MCR_PTR   = 0x3264u;
    const uint16_t ADDR_CKSUM     = 0x3265u;

    m[ADDR_MASK_CASE] = 0x0020u;
    m[ADDR_NEG_A]     = (uint16_t)(-((int16_t)'a'));
    m[ADDR_NEG_Z]     = (uint16_t)(-((int16_t)'z'));
    m[ADDR_DDR_PTR]   = MMIO_DDR;
    m[ADDR_MCR_PTR]   = MMIO_MCR;
    m[ADDR_CKSUM]     = 0x1357u;

    uint16_t p = 0x3200u;
    m[p] = op_ld(4, rel_off(ADDR_CKSUM, p)); p++;

    uint16_t loop_pc = p;
    m[p++] = op_trap(TRAP_GETC);
    uint16_t br_end = p;
    m[p++] = op_br(FL_ZRO, 0);

    m[p] = op_ld(1, rel_off(ADDR_NEG_A, p)); p++;
    m[p++] = op_add_reg(2, 0, 1);
    uint16_t br_skip1 = p;
    m[p++] = op_br(FL_NEG, 0);
    m[p] = op_ld(1, rel_off(ADDR_NEG_Z, p)); p++;
    m[p++] = op_add_reg(2, 0, 1);
    uint16_t br_skip2 = p;
    m[p++] = op_br(FL_POS, 0);

    m[p] = op_ld(1, rel_off(ADDR_MASK_CASE, p)); p++;
    m[p++] = op_not(1, 1);
    m[p++] = op_and_reg(0, 0, 1);

    uint16_t emit_pc = p;
    m[br_skip1] = op_br(FL_NEG, rel_off(emit_pc, br_skip1));
    m[br_skip2] = op_br(FL_POS, rel_off(emit_pc, br_skip2));

    m[p] = op_sti(0, rel_off(ADDR_DDR_PTR, p)); p++;
    m[p++] = op_add_reg(4, 4, 0);
    m[p] = op_br(FL_POS | FL_ZRO | FL_NEG, rel_off(loop_pc, p)); p++;

    uint16_t end_pc = p;
    m[br_end] = op_br(FL_ZRO, rel_off(end_pc, br_end));
    m[p] = op_st(4, rel_off(ADDR_CKSUM, p)); p++;
    m[p++] = op_and_imm(5, 5, 0);
    m[p] = op_sti(5, rel_off(ADDR_MCR_PTR, p)); p++;
}
