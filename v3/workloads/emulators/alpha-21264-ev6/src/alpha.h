#ifndef GLORP_ALPHA_EV6_H
#define GLORP_ALPHA_EV6_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

#define ALPHA_RAM_SIZE  (256u * 1024u)
#define ALPHA_RAM_MASK  (ALPHA_RAM_SIZE - 1u)
#define ALPHA_DTB_SIZE  8u

/* Internal Processor Registers (IPRs) for HW_MFPR / HW_MTPR */
enum {
    IPR_VA       = 0x01u,
    IPR_PTBR     = 0x02u,
    IPR_EXC_ADDR = 0x03u,
    IPR_PALBR    = 0x04u,
    IPR_DTB_TAG  = 0x05u,
    IPR_DTB_PTE  = 0x06u,
    IPR_PS       = 0x07u
};

/* CALL_PAL function codes */
enum {
    PAL_HALT       = 0x0000u,
    PAL_DTB_INSERT = 0x002Bu,
    PAL_REI        = 0x003Fu,
    PAL_CALLSYS    = 0x0083u,
    PAL_SWPPAL     = 0x0086u,
    PAL_RDUNIQ     = 0x009Eu,
    PAL_WRUNIQ     = 0x009Fu
};

/* MVI / Relaxed-SIMD vector sub-opcodes (opcode 0x1C) */
enum {
    MVI_MINUB8    = 0x001u,
    MVI_MAXUB8    = 0x002u,
    MVI_PERR      = 0x031u,
    MVI_VEC_MADD  = 0x101u,
    MVI_VEC_NMADD = 0x102u,
    MVI_VEC_DOT7  = 0x103u,
    MVI_VEC_PERM  = 0x104u,
    MVI_VEC_SEL   = 0x105u,
    MVI_VEC_Q15M  = 0x106u,
    MVI_VEC_FMIN  = 0x107u,
    MVI_VEC_FMAX  = 0x108u,
    MVI_VEC_ADD32 = 0x109u,
    MVI_VEC_CMPGT = 0x10Au,
    MVI_GPR_TO_V  = 0x110u,
    MVI_V_TO_GPR  = 0x111u
};

typedef struct __attribute__((aligned(16))) AlphaEv6Cpu {
    v128_t   v[32];                    /* 32 x 128-bit MVI / vector registers (V31 = 0) */
    uint64_t r[32];                    /* 31 x 64-bit GPRs + R31 = 0 */
    uint64_t f[32];                    /* 31 x 64-bit FPRs + F31 = 0 */
    uint64_t pal_shadow[4];            /* EV6 PALmode shadow registers for R4..R7 */
    uint64_t pc;                       /* 64-bit Program Counter */

    /* EV6 Dual-Cluster Integer Execution State */
    uint64_t cycle;                    /* Global EV6 cycle counter */
    uint64_t fetch_cycle;              /* Instruction fetch/issue frontier cycle */
    uint64_t cluster_busy_until[2];    /* Per-cluster issue port availability */
    uint64_t cluster_reg_ready[2][32]; /* Per-cluster register readiness cycle */
    uint8_t  reg_producer_cluster[32]; /* Last cluster (0 or 1) that wrote Rn */
    uint32_t issue_pair_count;         /* Superscalar 2-wide integer bundle counter */

    /* Load-Locked / Store-Conditional State (64-byte cache-line lock block) */
    uint64_t lock_addr;
    uint8_t  lock_flag;
    uint8_t  pal_mode;
    uint16_t ps;                       /* Processor Status / IPL */

    /* PALcode / Privileged Registers & 8-entry DTB CAM */
    uint64_t palbr;
    uint64_t ptbr;
    uint64_t uniq;
    uint64_t exc_addr;
    uint64_t va_fault;
    uint64_t dtb_tag_latch;
    uint64_t dtb_vpn[ALPHA_DTB_SIZE];
    uint64_t dtb_pfn[ALPHA_DTB_SIZE];
    uint8_t  dtb_valid[ALPHA_DTB_SIZE];
    uint32_t dtb_next;

    /* Guest RAM */
    uint32_t ram_size;
    uint8_t *ram;

    /* Architectural & Microarchitectural Telemetry */
    uint64_t insn_count;
    uint64_t cluster0_ops;
    uint64_t cluster1_ops;
    uint64_t inter_cluster_bypasses;
    uint64_t mem_ops;
    uint64_t branch_ops;
    uint64_t ll_sc_attempts;
    uint64_t ll_sc_successes;
    uint64_t pal_calls;
    uint64_t tlb_misses;
    uint64_t mvi_ops;

    int      halted;
    int      fault_code;
} AlphaEv6Cpu;

/* Register accessors honoring R31/F31 hardwired zero */
static inline uint64_t ev6_get_r(const AlphaEv6Cpu *cpu, uint32_t reg) {
    return (reg == 31u) ? 0ULL : cpu->r[reg & 31u];
}
static inline void ev6_set_r(AlphaEv6Cpu *cpu, uint32_t reg, uint64_t val) {
    if ((reg & 31u) != 31u) cpu->r[reg & 31u] = val;
}
static inline uint64_t ev6_get_f(const AlphaEv6Cpu *cpu, uint32_t reg) {
    return (reg == 31u) ? 0ULL : cpu->f[reg & 31u];
}
static inline void ev6_set_f(AlphaEv6Cpu *cpu, uint32_t reg, uint64_t val) {
    if ((reg & 31u) != 31u) cpu->f[reg & 31u] = val;
}

static inline int64_t ev6_sext(uint64_t v, unsigned bits) {
    unsigned sh = 64u - bits;
    return (int64_t)(v << sh) >> sh;
}

/* Physical RAM accessors (little-endian Alpha) */
static inline uint8_t ev6_phys_read8(const AlphaEv6Cpu *cpu, uint64_t paddr) {
    return cpu->ram[(uint32_t)(paddr & ALPHA_RAM_MASK)];
}
static inline uint16_t ev6_phys_read16(const AlphaEv6Cpu *cpu, uint64_t paddr) {
    uint32_t off = (uint32_t)(paddr & (ALPHA_RAM_SIZE - 2u));
    uint16_t v;
    __builtin_memcpy(&v, cpu->ram + off, 2);
    return v;
}
static inline uint32_t ev6_phys_read32(const AlphaEv6Cpu *cpu, uint64_t paddr) {
    uint32_t off = (uint32_t)(paddr & (ALPHA_RAM_SIZE - 4u));
    uint32_t v;
    __builtin_memcpy(&v, cpu->ram + off, 4);
    return v;
}
static inline uint64_t ev6_phys_read64(const AlphaEv6Cpu *cpu, uint64_t paddr) {
    uint32_t off = (uint32_t)(paddr & (ALPHA_RAM_SIZE - 8u));
    uint64_t v;
    __builtin_memcpy(&v, cpu->ram + off, 8);
    return v;
}
static inline v128_t ev6_phys_read128(const AlphaEv6Cpu *cpu, uint64_t paddr) {
    uint32_t off = (uint32_t)(paddr & (ALPHA_RAM_SIZE - 16u));
    return wasm_v128_load(cpu->ram + off);
}
static inline void ev6_phys_write8(AlphaEv6Cpu *cpu, uint64_t paddr, uint8_t v) {
    cpu->ram[(uint32_t)(paddr & ALPHA_RAM_MASK)] = v;
}
static inline void ev6_phys_write16(AlphaEv6Cpu *cpu, uint64_t paddr, uint16_t v) {
    uint32_t off = (uint32_t)(paddr & (ALPHA_RAM_SIZE - 2u));
    __builtin_memcpy(cpu->ram + off, &v, 2);
}
static inline void ev6_phys_write32(AlphaEv6Cpu *cpu, uint64_t paddr, uint32_t v) {
    uint32_t off = (uint32_t)(paddr & (ALPHA_RAM_SIZE - 4u));
    __builtin_memcpy(cpu->ram + off, &v, 4);
}
static inline void ev6_phys_write64(AlphaEv6Cpu *cpu, uint64_t paddr, uint64_t v) {
    uint32_t off = (uint32_t)(paddr & (ALPHA_RAM_SIZE - 8u));
    __builtin_memcpy(cpu->ram + off, &v, 8);
}
static inline void ev6_phys_write128(AlphaEv6Cpu *cpu, uint64_t paddr, v128_t v) {
    uint32_t off = (uint32_t)(paddr & (ALPHA_RAM_SIZE - 16u));
    wasm_v128_store(cpu->ram + off, v);
}

/* EV6 Cluster Scheduler & Snoop Coherence */
uint64_t ev6_schedule_int(AlphaEv6Cpu *cpu, uint32_t src_a, uint32_t src_b,
                          uint32_t dst, uint32_t lat, uint32_t pref_cluster);
void ev6_snoop_invalidate(AlphaEv6Cpu *cpu, uint64_t paddr);
void ev6_enter_pal(AlphaEv6Cpu *cpu, uint64_t vector_addr, uint64_t exc_pc);
void ev6_exit_pal(AlphaEv6Cpu *cpu);

/* Instruction Decoders */
void ev6_exec_int(AlphaEv6Cpu *cpu, uint32_t insn, uint64_t next_pc);
void ev6_exec_branch(AlphaEv6Cpu *cpu, uint32_t insn, uint64_t next_pc);
void ev6_exec_mvi(AlphaEv6Cpu *cpu, uint32_t insn);
int  ev6_exec_mem_pal(AlphaEv6Cpu *cpu, uint32_t insn, uint64_t cur_pc, uint64_t next_pc);

void ev6_step(AlphaEv6Cpu *cpu);
uint64_t ev6_run(AlphaEv6Cpu *cpu, uint64_t max_insns, uint32_t snoop_period, uint64_t snoop_addr);

/* Guest Programs */
uint64_t run_alpha_programs(AlphaEv6Cpu *cpu, uint64_t seed);

/* ==========================================================================
 * Exact DEC Alpha EV6 32-bit Instruction Encoders
 * ========================================================================== */
static inline uint32_t a_mem(uint32_t op, uint32_t ra, uint32_t rb, int32_t disp16) {
    return ((op & 0x3Fu) << 26) | ((ra & 31u) << 21) | ((rb & 31u) << 16) | ((uint32_t)disp16 & 0xFFFFu);
}
static inline uint32_t a_br(uint32_t op, uint32_t ra, int32_t disp21_insns) {
    return ((op & 0x3Fu) << 26) | ((ra & 31u) << 21) | ((uint32_t)disp21_insns & 0x1FFFFFu);
}
static inline uint32_t a_opr_reg(uint32_t op, uint32_t ra, uint32_t rb, uint32_t func7, uint32_t rc) {
    return ((op & 0x3Fu) << 26) | ((ra & 31u) << 21) | ((rb & 31u) << 16) |
           ((func7 & 0x7Fu) << 5) | (rc & 31u);
}
static inline uint32_t a_opr_lit(uint32_t op, uint32_t ra, uint8_t lit8, uint32_t func7, uint32_t rc) {
    return ((op & 0x3Fu) << 26) | ((ra & 31u) << 21) | ((uint32_t)lit8 << 13) |
           (1u << 12) | ((func7 & 0x7Fu) << 5) | (rc & 31u);
}
static inline uint32_t a_jmp(uint32_t subtype, uint32_t ra, uint32_t rb, int32_t hint14) {
    return (0x1Au << 26) | ((ra & 31u) << 21) | ((rb & 31u) << 16) |
           ((subtype & 3u) << 14) | ((uint32_t)hint14 & 0x3FFFu);
}
static inline uint32_t a_pal(uint32_t func26) {
    return func26 & 0x03FFFFFFu;
}
static inline uint32_t a_mvi(uint32_t va, uint32_t vb, uint32_t func11, uint32_t vc) {
    return (0x1Cu << 26) | ((va & 31u) << 21) | ((vb & 31u) << 16) |
           ((func11 & 0x7FFu) << 5) | (vc & 31u);
}
static inline uint32_t a_hw_ipr(uint32_t op, uint32_t ra, uint32_t ipr_idx) {
    return ((op & 0x3Fu) << 26) | ((ra & 31u) << 21) | (ipr_idx & 0xFFFFu);
}

#endif /* GLORP_ALPHA_EV6_H */
