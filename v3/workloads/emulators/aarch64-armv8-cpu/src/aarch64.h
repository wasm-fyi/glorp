#ifndef GLORP_AARCH64_H
#define GLORP_AARCH64_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

#define A64_RAM_SIZE   (256u * 1024u)
#define A64_RAM_MASK   (A64_RAM_SIZE - 1u)

#define NZCV_N (1u << 31)
#define NZCV_Z (1u << 30)
#define NZCV_C (1u << 29)
#define NZCV_V (1u << 28)

/* ARMv8 Condition Codes */
enum {
    COND_EQ = 0x0, COND_NE = 0x1, COND_CS = 0x2, COND_CC = 0x3,
    COND_MI = 0x4, COND_PL = 0x5, COND_VS = 0x6, COND_VC = 0x7,
    COND_HI = 0x8, COND_LS = 0x9, COND_GE = 0xA, COND_LT = 0xB,
    COND_GT = 0xC, COND_LE = 0xD, COND_AL = 0xE, COND_NV = 0xF
};

typedef struct __attribute__((aligned(16))) AArch64Cpu {
    v128_t   v[32];        /* 32 x 128-bit NEON SIMD/FP registers V0-V31 */
    uint64_t x[31];        /* 31 x 64-bit general-purpose X0-X30 (X30=LR) */
    uint64_t sp;           /* 64-bit Stack Pointer */
    uint64_t pc;           /* 64-bit Program Counter */
    uint32_t nzcv;         /* PSTATE NZCV condition flags */
    uint32_t ram_size;
    uint8_t *ram;          /* Flat guest physical RAM (256 KB, 16-byte aligned) */
    uint64_t insn_count;
    uint64_t alu_ops;
    uint64_t mem_ops;
    uint64_t neon_ops;
    uint64_t branch_ops;
    int      halted;
    int      fault_code;
} AArch64Cpu;

/* Register accessors honoring XZR (31) vs SP (31) semantics */
static inline uint64_t a64_get_x(const AArch64Cpu *cpu, uint32_t reg) {
    return (reg == 31u) ? 0ULL : cpu->x[reg];
}
static inline void a64_set_x(AArch64Cpu *cpu, uint32_t reg, uint64_t val) {
    if (reg != 31u) cpu->x[reg] = val;
}
static inline uint64_t a64_get_xsp(const AArch64Cpu *cpu, uint32_t reg) {
    return (reg == 31u) ? cpu->sp : cpu->x[reg];
}
static inline void a64_set_xsp(AArch64Cpu *cpu, uint32_t reg, uint64_t val) {
    if (reg == 31u) cpu->sp = val;
    else cpu->x[reg] = val;
}

static inline int64_t a64_sext(uint64_t v, unsigned bits) {
    unsigned sh = 64u - bits;
    return (int64_t)(v << sh) >> sh;
}

/* Guest RAM helpers (little-endian ARMv8-A) */
static inline uint32_t a64_read32(const AArch64Cpu *cpu, uint64_t addr) {
    uint32_t off = (uint32_t)(addr & (A64_RAM_SIZE - 4u));
    uint32_t v;
    __builtin_memcpy(&v, cpu->ram + off, 4);
    return v;
}
static inline uint64_t a64_read64(const AArch64Cpu *cpu, uint64_t addr) {
    uint32_t off = (uint32_t)(addr & (A64_RAM_SIZE - 8u));
    uint64_t v;
    __builtin_memcpy(&v, cpu->ram + off, 8);
    return v;
}
static inline v128_t a64_read128(const AArch64Cpu *cpu, uint64_t addr) {
    uint32_t off = (uint32_t)(addr & (A64_RAM_SIZE - 16u));
    return wasm_v128_load(cpu->ram + off);
}
static inline void a64_write32(AArch64Cpu *cpu, uint64_t addr, uint32_t v) {
    uint32_t off = (uint32_t)(addr & (A64_RAM_SIZE - 4u));
    __builtin_memcpy(cpu->ram + off, &v, 4);
}
static inline void a64_write64(AArch64Cpu *cpu, uint64_t addr, uint64_t v) {
    uint32_t off = (uint32_t)(addr & (A64_RAM_SIZE - 8u));
    __builtin_memcpy(cpu->ram + off, &v, 8);
}
static inline void a64_write128(AArch64Cpu *cpu, uint64_t addr, v128_t v) {
    uint32_t off = (uint32_t)(addr & (A64_RAM_SIZE - 16u));
    wasm_v128_store(cpu->ram + off, v);
}

/* PSTATE condition evaluation */
static inline int a64_eval_cond(uint32_t nzcv, uint32_t cond) {
    int n = (int)((nzcv >> 31) & 1u);
    int z = (int)((nzcv >> 30) & 1u);
    int c = (int)((nzcv >> 29) & 1u);
    int v = (int)((nzcv >> 28) & 1u);
    int res;
    switch (cond & 0xEu) {
        case 0x0: res = (z == 1); break;
        case 0x2: res = (c == 1); break;
        case 0x4: res = (n == 1); break;
        case 0x6: res = (v == 1); break;
        case 0x8: res = (c == 1 && z == 0); break;
        case 0xA: res = (n == v); break;
        case 0xC: res = (z == 0 && n == v); break;
        default:  res = 1; break;
    }
    return ((cond & 1u) && ((cond & 0xEu) != 0xEu)) ? !res : res;
}

/* Decoder entrypoints */
void a64_exec_dp_imm(AArch64Cpu *cpu, uint32_t insn);
void a64_exec_dp_reg(AArch64Cpu *cpu, uint32_t insn);
void a64_exec_branch_sys(AArch64Cpu *cpu, uint32_t insn);
void a64_exec_ldst(AArch64Cpu *cpu, uint32_t insn);
void a64_exec_neon(AArch64Cpu *cpu, uint32_t insn);

void a64_step(AArch64Cpu *cpu);
uint64_t a64_run(AArch64Cpu *cpu, uint64_t max_insns);

/* Guest benchmark program suite */
uint64_t run_guest_programs(AArch64Cpu *cpu, uint64_t seed);

/* ==========================================================================
 * Exact ARMv8-A A64 Machine Code Instruction Encoders
 * ========================================================================== */
static inline uint32_t enc_add_imm(int sf, int S, uint32_t rd, uint32_t rn, uint32_t imm12, int sh12) {
    return ((uint32_t)sf << 31) | (0u << 30) | ((uint32_t)S << 29) | (0x22u << 23) |
           ((uint32_t)sh12 << 22) | ((imm12 & 0xFFFu) << 10) | ((rn & 31u) << 5) | (rd & 31u);
}
static inline uint32_t enc_sub_imm(int sf, int S, uint32_t rd, uint32_t rn, uint32_t imm12, int sh12) {
    return ((uint32_t)sf << 31) | (1u << 30) | ((uint32_t)S << 29) | (0x22u << 23) |
           ((uint32_t)sh12 << 22) | ((imm12 & 0xFFFu) << 10) | ((rn & 31u) << 5) | (rd & 31u);
}
static inline uint32_t enc_movz(int sf, uint32_t rd, uint32_t imm16, uint32_t hw) {
    return ((uint32_t)sf << 31) | (2u << 29) | (0x25u << 23) | ((hw & 3u) << 21) | ((imm16 & 0xFFFFu) << 5) | (rd & 31u);
}
static inline uint32_t enc_movk(int sf, uint32_t rd, uint32_t imm16, uint32_t hw) {
    return ((uint32_t)sf << 31) | (3u << 29) | (0x25u << 23) | ((hw & 3u) << 21) | ((imm16 & 0xFFFFu) << 5) | (rd & 31u);
}
static inline uint32_t enc_adrp(uint32_t rd, int32_t page_delta) {
    uint32_t u = (uint32_t)page_delta;
    uint32_t immlo = u & 3u;
    uint32_t immhi = (u >> 2) & 0x7FFFFu;
    return (1u << 31) | (immlo << 29) | (0x10u << 24) | (immhi << 5) | (rd & 31u);
}
static inline uint32_t enc_adr(uint32_t rd, int32_t byte_delta) {
    uint32_t u = (uint32_t)byte_delta;
    uint32_t immlo = u & 3u;
    uint32_t immhi = (u >> 2) & 0x7FFFFu;
    return (0u << 31) | (immlo << 29) | (0x10u << 24) | (immhi << 5) | (rd & 31u);
}
static inline uint32_t enc_add_reg(int sf, int S, uint32_t rd, uint32_t rn, uint32_t rm, uint32_t sh_type, uint32_t imm6) {
    return ((uint32_t)sf << 31) | (0u << 30) | ((uint32_t)S << 29) | (0x0Bu << 24) |
           ((sh_type & 3u) << 22) | ((rm & 31u) << 16) | ((imm6 & 63u) << 10) | ((rn & 31u) << 5) | (rd & 31u);
}
static inline uint32_t enc_sub_reg(int sf, int S, uint32_t rd, uint32_t rn, uint32_t rm, uint32_t sh_type, uint32_t imm6) {
    return ((uint32_t)sf << 31) | (1u << 30) | ((uint32_t)S << 29) | (0x0Bu << 24) |
           ((sh_type & 3u) << 22) | ((rm & 31u) << 16) | ((imm6 & 63u) << 10) | ((rn & 31u) << 5) | (rd & 31u);
}
static inline uint32_t enc_log_reg(int sf, uint32_t opc, uint32_t N, uint32_t rd, uint32_t rn, uint32_t rm, uint32_t sh_type, uint32_t imm6) {
    return ((uint32_t)sf << 31) | ((opc & 3u) << 29) | (0x0Au << 24) |
           ((sh_type & 3u) << 22) | ((N & 1u) << 21) | ((rm & 31u) << 16) | ((imm6 & 63u) << 10) | ((rn & 31u) << 5) | (rd & 31u);
}
static inline uint32_t enc_and_reg(uint32_t rd, uint32_t rn, uint32_t rm) { return enc_log_reg(1, 0, 0, rd, rn, rm, 0, 0); }
static inline uint32_t enc_orr_reg(uint32_t rd, uint32_t rn, uint32_t rm) { return enc_log_reg(1, 1, 0, rd, rn, rm, 0, 0); }
static inline uint32_t enc_eor_reg(uint32_t rd, uint32_t rn, uint32_t rm) { return enc_log_reg(1, 2, 0, rd, rn, rm, 0, 0); }
static inline uint32_t enc_eor_ror(uint32_t rd, uint32_t rn, uint32_t rm, uint32_t ror_amt) {
    return enc_log_reg(1, 2, 0, rd, rn, rm, 3, ror_amt);
}
static inline uint32_t enc_madd(int sf, uint32_t rd, uint32_t rn, uint32_t rm, uint32_t ra) {
    return ((uint32_t)sf << 31) | (0x1Bu << 24) | ((rm & 31u) << 16) | ((ra & 31u) << 10) | ((rn & 31u) << 5) | (rd & 31u);
}
static inline uint32_t enc_dp2(int sf, uint32_t rd, uint32_t rn, uint32_t rm, uint32_t op6) {
    return ((uint32_t)sf << 31) | (0xD6u << 21) | ((rm & 31u) << 16) | ((op6 & 63u) << 10) | ((rn & 31u) << 5) | (rd & 31u);
}
static inline uint32_t enc_dp1(int sf, uint32_t rd, uint32_t rn, uint32_t op6) {
    return ((uint32_t)sf << 31) | (1u << 30) | (0xD6u << 21) | ((op6 & 63u) << 10) | ((rn & 31u) << 5) | (rd & 31u);
}
static inline uint32_t enc_csel(int sf, uint32_t rd, uint32_t rn, uint32_t rm, uint32_t cond, uint32_t op, uint32_t op2) {
    return ((uint32_t)sf << 31) | ((op & 1u) << 30) | (0xD4u << 21) | ((rm & 31u) << 16) |
           ((cond & 15u) << 12) | ((op2 & 1u) << 10) | ((rn & 31u) << 5) | (rd & 31u);
}

/* Load/Store Pair (mode: 1=post, 2=signed-off, 3=pre; L: 0=STP, 1=LDP) */
static inline uint32_t enc_ldp_stp_x(int L, int mode, uint32_t rt, uint32_t rt2, uint32_t rn, int32_t imm_bytes) {
    uint32_t imm7 = ((uint32_t)(imm_bytes >> 3)) & 0x7Fu;
    return (2u << 30) | (5u << 27) | (0u << 26) | ((uint32_t)mode << 23) | ((uint32_t)L << 22) |
           (imm7 << 15) | ((rt2 & 31u) << 10) | ((rn & 31u) << 5) | (rt & 31u);
}
static inline uint32_t enc_ldp_stp_q(int L, int mode, uint32_t qt, uint32_t qt2, uint32_t rn, int32_t imm_bytes) {
    uint32_t imm7 = ((uint32_t)(imm_bytes >> 4)) & 0x7Fu;
    return (2u << 30) | (5u << 27) | (1u << 26) | ((uint32_t)mode << 23) | ((uint32_t)L << 22) |
           (imm7 << 15) | ((qt2 & 31u) << 10) | ((rn & 31u) << 5) | (qt & 31u);
}
static inline uint32_t enc_ldr_x_uoff(uint32_t rt, uint32_t rn, uint32_t imm_bytes) {
    return (3u << 30) | (0x39u << 24) | (1u << 22) | (((imm_bytes >> 3) & 0xFFFu) << 10) | ((rn & 31u) << 5) | (rt & 31u);
}
static inline uint32_t enc_str_x_uoff(uint32_t rt, uint32_t rn, uint32_t imm_bytes) {
    return (3u << 30) | (0x39u << 24) | (0u << 22) | (((imm_bytes >> 3) & 0xFFFu) << 10) | ((rn & 31u) << 5) | (rt & 31u);
}
static inline uint32_t enc_ldr_q_uoff(uint32_t qt, uint32_t rn, uint32_t imm_bytes) {
    return (0u << 30) | (0x3Du << 24) | (3u << 22) | (((imm_bytes >> 4) & 0xFFFu) << 10) | ((rn & 31u) << 5) | (qt & 31u);
}
static inline uint32_t enc_str_q_uoff(uint32_t qt, uint32_t rn, uint32_t imm_bytes) {
    return (0u << 30) | (0x3Du << 24) | (2u << 22) | (((imm_bytes >> 4) & 0xFFFu) << 10) | ((rn & 31u) << 5) | (qt & 31u);
}
static inline uint32_t enc_ldr_x_reg(uint32_t rt, uint32_t rn, uint32_t rm, int scaled) {
    return (3u << 30) | (0x38u << 24) | (1u << 22) | (1u << 21) | ((rm & 31u) << 16) |
           (3u << 13) | ((uint32_t)scaled << 12) | (2u << 10) | ((rn & 31u) << 5) | (rt & 31u);
}
static inline uint32_t enc_str_x_reg(uint32_t rt, uint32_t rn, uint32_t rm, int scaled) {
    return (3u << 30) | (0x38u << 24) | (0u << 22) | (1u << 21) | ((rm & 31u) << 16) |
           (3u << 13) | ((uint32_t)scaled << 12) | (2u << 10) | ((rn & 31u) << 5) | (rt & 31u);
}

/* Branches & Control Flow */
static inline uint32_t enc_b(int32_t word_off)   { return (0x05u << 26) | ((uint32_t)word_off & 0x03FFFFFFu); }
static inline uint32_t enc_bl(int32_t word_off)  { return (0x25u << 26) | ((uint32_t)word_off & 0x03FFFFFFu); }
static inline uint32_t enc_ret(uint32_t rn)      { return 0xD65F0000u | ((rn & 31u) << 5); }
static inline uint32_t enc_bcond(uint32_t cond, int32_t word_off) {
    return 0x54000000u | (((uint32_t)word_off & 0x7FFFFu) << 5) | (cond & 15u);
}
static inline uint32_t enc_cbz(int sf, int nz, uint32_t rt, int32_t word_off) {
    return ((uint32_t)sf << 31) | (0x1Au << 25) | ((uint32_t)nz << 24) |
           (((uint32_t)word_off & 0x7FFFFu) << 5) | (rt & 31u);
}
static inline uint32_t enc_tbz(int nz, uint32_t rt, uint32_t bit, int32_t word_off) {
    return (((bit >> 5) & 1u) << 31) | (0x1Bu << 25) | ((uint32_t)nz << 24) |
           ((bit & 31u) << 19) | (((uint32_t)word_off & 0x3FFFu) << 5) | (rt & 31u);
}
static inline uint32_t enc_hlt(uint32_t imm16)   { return 0xD4400000u | ((imm16 & 0xFFFFu) << 5); }

/* ARMv8-A NEON 128-bit Advanced SIMD Encoders */
static inline uint32_t enc_neon_3reg(uint32_t base, uint32_t vd, uint32_t vn, uint32_t vm) {
    return base | ((vm & 31u) << 16) | ((vn & 31u) << 5) | (vd & 31u);
}
static inline uint32_t enc_fmla_4s(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x4E20CC00u, vd, vn, vm); }
static inline uint32_t enc_fmls_4s(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x4EA0CC00u, vd, vn, vm); }
static inline uint32_t enc_fadd_4s(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x4E20D400u, vd, vn, vm); }
static inline uint32_t enc_fsub_4s(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x4EA0D400u, vd, vn, vm); }
static inline uint32_t enc_fmul_4s(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x6E20DC00u, vd, vn, vm); }
static inline uint32_t enc_fmin_4s(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x4EA0F400u, vd, vn, vm); }
static inline uint32_t enc_fmax_4s(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x4E20F400u, vd, vn, vm); }
static inline uint32_t enc_fcvtzs_4s(uint32_t vd, uint32_t vn)               { return 0x4EA1B800u | ((vn & 31u) << 5) | (vd & 31u); }
static inline uint32_t enc_sdot_4s(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x4E809400u, vd, vn, vm); }
static inline uint32_t enc_sqrdmulh_8h(uint32_t vd, uint32_t vn, uint32_t vm){ return enc_neon_3reg(0x6E60B400u, vd, vn, vm); }
static inline uint32_t enc_tbl_16b(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x4E000000u, vd, vn, vm); }
static inline uint32_t enc_bsl_16b(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x6E601C00u, vd, vn, vm); }
static inline uint32_t enc_eor_16b(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x6E201C00u, vd, vn, vm); }
static inline uint32_t enc_add_4s(uint32_t vd, uint32_t vn, uint32_t vm)     { return enc_neon_3reg(0x4EA08400u, vd, vn, vm); }
static inline uint32_t enc_sub_4s(uint32_t vd, uint32_t vn, uint32_t vm)     { return enc_neon_3reg(0x6EA08400u, vd, vn, vm); }
static inline uint32_t enc_mul_4s(uint32_t vd, uint32_t vn, uint32_t vm)     { return enc_neon_3reg(0x4EA09C00u, vd, vn, vm); }
static inline uint32_t enc_cmgt_4s(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x4EA03400u, vd, vn, vm); }
static inline uint32_t enc_zip1_4s(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x4E803800u, vd, vn, vm); }
static inline uint32_t enc_zip2_4s(uint32_t vd, uint32_t vn, uint32_t vm)    { return enc_neon_3reg(0x4E807800u, vd, vn, vm); }
static inline uint32_t enc_dup_4s_elt(uint32_t vd, uint32_t vn, uint32_t idx) {
    uint32_t imm5 = ((idx & 3u) << 3) | 4u;
    return 0x4E000400u | (imm5 << 16) | ((vn & 31u) << 5) | (vd & 31u);
}
static inline uint32_t enc_ext_16b(uint32_t vd, uint32_t vn, uint32_t vm, uint32_t imm4) {
    return 0x6E000000u | ((vm & 31u) << 16) | ((imm4 & 15u) << 11) | ((vn & 31u) << 5) | (vd & 31u);
}
static inline uint32_t enc_umov_x(uint32_t xd, uint32_t vn, uint32_t idx) {
    uint32_t imm5 = ((idx & 1u) << 4) | 8u;
    return 0x4E003C00u | (imm5 << 16) | ((vn & 31u) << 5) | (xd & 31u);
}
static inline uint32_t enc_ins_x(uint32_t vd, uint32_t xn, uint32_t idx) {
    uint32_t imm5 = ((idx & 1u) << 4) | 8u;
    return 0x4E001C00u | (imm5 << 16) | ((xn & 31u) << 5) | (vd & 31u);
}

#endif /* GLORP_AARCH64_H */
