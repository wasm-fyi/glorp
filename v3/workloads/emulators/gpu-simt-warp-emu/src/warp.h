#ifndef WARP_H
#define WARP_H

#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define WARP_LANES 32u
#define NUM_WARPS  4u
#define NUM_VREGS  24u
#define NUM_PREDS  8u
#define IPDOM_MAX  32u
#define SHARED_WORDS 4096u  /* 16 KiB = 32 banks * 128 words */
#define GLOBAL_WORDS 8192u  /* 32 KiB global device memory */

typedef enum {
    OP_NOP = 0,
    OP_MOVI,     /* R[rd] = imm (signed/unsigned) */
    OP_TID,      /* R[rd] = warp_id * 32 + lane_id */
    OP_LANEID,   /* R[rd] = lane_id (0..31) */
    OP_IADD,     /* R[rd] = R[rs1] + R[rs2] */
    OP_IADDI,    /* R[rd] = R[rs1] + imm */
    OP_ISUB,     /* R[rd] = R[rs1] - R[rs2] */
    OP_IMAD,     /* R[rd] = R[rs1] * R[rs2] + R[rs3] */
    OP_ISHL,     /* R[rd] = R[rs1] << (R[rs2] & 31) */
    OP_ISHR,     /* R[rd] = ((uint32_t)R[rs1]) >> (R[rs2] & 31) */
    OP_IAND,     /* R[rd] = R[rs1] & R[rs2] */
    OP_IXOR,     /* R[rd] = R[rs1] ^ R[rs2] */
    OP_ISETP_LT, /* P[rd] = (R[rs1] < R[rs2]) */
    OP_ISETP_EQ, /* P[rd] = (R[rs1] == R[rs2]) */
    OP_ISETP_AND_NZ, /* P[rd] = ((R[rs1] & imm) != 0) */

    /* Relaxed-SIMD floating-point & select ops (strictly deterministic domains) */
    OP_CVT_F32_I32, /* F[rd] = (float)R[rs1] */
    OP_CVT_I32_F32, /* R[rd] = (int32_t)F[rs1] */
    OP_FFMA,     /* F[rd] = relaxed_madd(F[rs1], F[rs2], F[rs3]) */
    OP_FNMA,     /* F[rd] = relaxed_nmadd(F[rs1], F[rs2], F[rs3]) */
    OP_FMAX,     /* F[rd] = relaxed_max(F[rs1], F[rs2]) */
    OP_SELP,     /* R[rd] = P[rs3] ? R[rs1] : R[rs2] via relaxed_laneselect */

    /* Warp-wide primitives */
    OP_SHFL_XOR, /* R[rd] = lane[(lane_id ^ imm) & 31] of R[rs1] */
    OP_BALLOT,   /* R[rd] = active_mask & pred_mask[rs1] */

    /* SIMT IPDOM Divergence & Convergence */
    OP_SSY,      /* Push reconvergence token (target_pc = imm) */
    OP_BRA,      /* Conditional branch on P[rs1] -> imm; splits active_mask on divergence */
    OP_SYNC,     /* Reconverge at top IPDOM frame if PC matches or pop branch token */

    /* Banked Shared SRAM & Global Memory */
    OP_LDS,      /* R[rd] = shared_mem[(R[rs1] + imm) & (SHARED_WORDS - 1)] */
    OP_STS,      /* shared_mem[(R[rs1] + imm) & (SHARED_WORDS - 1)] = R[rs2] */
    OP_LDG,      /* R[rd] = global_mem[(R[rs1] + imm) & (GLOBAL_WORDS - 1)] */
    OP_STG,      /* global_mem[(R[rs1] + imm) & (GLOBAL_WORDS - 1)] = R[rs2] */
    OP_ATOM_ADD, /* R[rd] = atomicAdd(&global_mem[...], R[rs2]) */

    OP_BAR_SYNC, /* Inter-warp CTA barrier across all NUM_WARPS warps */
    OP_RET       /* Exit warp */
} SimtOp;

typedef struct {
    uint8_t op;
    uint8_t rd;
    uint8_t rs1;
    uint8_t rs2;
    uint8_t rs3;
    int32_t imm;
} SimtInsn;

typedef enum {
    TOKEN_SPLIT = 0,
    TOKEN_SYNC  = 1
} StackTokenKind;

typedef struct {
    uint32_t reconv_pc;
    uint32_t next_pc;
    uint32_t active_mask;
    uint8_t  kind;
} IpdomEntry;

typedef struct {
    __attribute__((aligned(16))) int32_t vreg[NUM_VREGS][WARP_LANES];
    uint32_t pred[NUM_PREDS]; /* 1 bit per lane (0..31) */
    uint32_t active_mask;
    uint32_t pc;
    IpdomEntry stack[IPDOM_MAX];
    uint32_t sp;
    bool at_barrier;
    bool exited;
    uint32_t warp_id;
} SimtWarp;

typedef struct {
    SimtWarp warps[NUM_WARPS];
    uint32_t *shared_mem;
    uint32_t *global_mem;
    const SimtInsn *prog;
    uint32_t prog_len;

    /* Perf & verification counters */
    uint64_t insn_issued;
    uint64_t active_thread_ops;
    uint64_t divergent_branches;
    uint64_t ipdom_pushes;
    uint64_t ipdom_pops;
    uint64_t shfl_ops;
    uint64_t relaxed_simd_ops;
    uint64_t shared_loads;
    uint64_t shared_stores;
    uint64_t bank_conflicts;
    uint64_t barrier_events;
    uint64_t atomic_ops;
} SimtSm;

void sm_init(SimtSm *sm, uint32_t *shared_mem, uint32_t *global_mem);
void sm_launch(SimtSm *sm, const SimtInsn *prog, uint32_t prog_len);

void warp_exec_insn(SimtSm *sm, SimtWarp *w, const SimtInsn *ins);
void shared_mem_load(SimtSm *sm, SimtWarp *w, uint8_t rd, uint8_t rs1, int32_t imm);
void shared_mem_store(SimtSm *sm, SimtWarp *w, uint8_t rs1, uint8_t rs2, int32_t imm);

uint32_t build_kernel_bitonic_scan(SimtInsn *buf, uint32_t cap);
uint32_t build_kernel_sgemm_tile(SimtInsn *buf, uint32_t cap);
uint32_t build_kernel_divergent_collatz(SimtInsn *buf, uint32_t cap);

#endif
