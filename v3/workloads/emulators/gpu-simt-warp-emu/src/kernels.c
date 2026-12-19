#include "warp.h"

#define EMIT(op_, rd_, rs1_, rs2_, rs3_, imm_) do { \
    if (n < cap) buf[n++] = (SimtInsn){ (op_), (rd_), (rs1_), (rs2_), (rs3_), (imm_) }; \
} while (0)

/* Kernel 1: Banked Shared-SRAM Bitonic / Butterfly Reduction + IPDOM Divergence */
uint32_t build_kernel_bitonic_scan(SimtInsn *buf, uint32_t cap) {
    uint32_t n = 0;
    /* r0 = tid (0..127), r1 = lane_id (0..31) */
    EMIT(OP_TID, 0, 0, 0, 0, 0);
    EMIT(OP_LANEID, 1, 0, 0, 0, 0);

    /* r2 = (tid * 13 + 7) & 255 ; r3 = tid * 2 (stride-2 shared mem -> 2-way bank conflicts!) */
    EMIT(OP_MOVI, 4, 0, 0, 0, 13);
    EMIT(OP_MOVI, 5, 0, 0, 0, 7);
    EMIT(OP_IMAD, 2, 0, 4, 5, 0);
    EMIT(OP_MOVI, 6, 0, 0, 0, 255);
    EMIT(OP_IAND, 2, 2, 6, 0, 0);
    EMIT(OP_IADD, 3, 0, 0, 0, 0);

    /* Store to shared SRAM at stride-2 address (creates 2-way bank conflicts) */
    EMIT(OP_STS, 0, 3, 2, 0, 0);
    EMIT(OP_BAR_SYNC, 0, 0, 0, 0, 0);

    /* Load neighbor from shared SRAM */
    EMIT(OP_LDS, 7, 3, 0, 0, 256);
    EMIT(OP_IADD, 2, 2, 7, 0, 0);

    /* Divergent even/odd lane transform with SSY + BRA + SYNC */
    EMIT(OP_ISETP_AND_NZ, 0, 1, 0, 0, 1); /* p0 = (lane_id & 1) != 0 */
    uint32_t ssy_pc = n;
    EMIT(OP_SSY, 0, 0, 0, 0, 0);        /* patched below */
    EMIT(OP_BRA, 0, 0, 0, 0, 0);        /* patched to odd branch */
    /* Even lanes: r2 = r2 + 19; r8 = r2 ^ r1 */
    EMIT(OP_IADDI, 2, 2, 0, 0, 19);
    EMIT(OP_IXOR, 8, 2, 1, 0, 0);
    EMIT(OP_SYNC, 0, 0, 0, 0, 0);
    uint32_t odd_pc = n;
    /* Odd lanes: r2 = r2 * 3 + 5; r8 = r2 - r1 */
    EMIT(OP_MOVI, 9, 0, 0, 0, 3);
    EMIT(OP_MOVI, 10, 0, 0, 0, 5);
    EMIT(OP_IMAD, 2, 2, 9, 10, 0);
    EMIT(OP_ISUB, 8, 2, 1, 0, 0);
    EMIT(OP_SYNC, 0, 0, 0, 0, 0);
    uint32_t reconv_pc = n;

    buf[ssy_pc].imm = (int32_t)reconv_pc;
    buf[ssy_pc + 1].imm = (int32_t)odd_pc;

    /* 5-stage warp butterfly reduction via SHFL_XOR (16, 8, 4, 2, 1) */
    for (int32_t mask = 16; mask >= 1; mask >>= 1) {
        EMIT(OP_SHFL_XOR, 11, 8, 0, 0, mask);
        EMIT(OP_IADD, 8, 8, 11, 0, 0);
    }

    /* Ballot + atomic accumulate per warp leader (lane 0) */
    EMIT(OP_BALLOT, 12, 0, 0, 0, 0);
    EMIT(OP_IADD, 8, 8, 12, 0, 0);
    EMIT(OP_MOVI, 13, 0, 0, 0, 0);
    EMIT(OP_ISETP_EQ, 1, 1, 13, 0, 0); /* p1 = (lane_id == 0) */

    uint32_t ssy2 = n;
    EMIT(OP_SSY, 0, 0, 0, 0, 0);
    EMIT(OP_BRA, 0, 1, 0, 0, 0);
    /* Non-zero lanes just store to global[tid] */
    EMIT(OP_STG, 0, 0, 8, 0, 0);
    EMIT(OP_SYNC, 0, 0, 0, 0, 0);
    uint32_t leader_pc = n;
    EMIT(OP_ATOM_ADD, 14, 13, 8, 0, 512);
    EMIT(OP_STG, 0, 0, 8, 0, 0);
    EMIT(OP_SYNC, 0, 0, 0, 0, 0);
    uint32_t reconv2 = n;

    buf[ssy2].imm = (int32_t)reconv2;
    buf[ssy2 + 1].imm = (int32_t)leader_pc;

    EMIT(OP_RET, 0, 0, 0, 0, 0);
    return n;
}

/* Kernel 2: Tiled SGEMM + ReLU using Relaxed-SIMD FFMA / FNMA / FMAX + Shared SRAM */
uint32_t build_kernel_sgemm_tile(SimtInsn *buf, uint32_t cap) {
    uint32_t n = 0;
    EMIT(OP_TID, 0, 0, 0, 0, 0);
    EMIT(OP_LANEID, 1, 0, 0, 0, 0);

    /* Load A[tid] and B[tid] from global memory */
    EMIT(OP_LDG, 2, 0, 0, 0, 1024);
    EMIT(OP_LDG, 3, 0, 0, 0, 1280);

    /* Store tile into shared SRAM with 4-way conflict stride (lane * 4) */
    EMIT(OP_MOVI, 4, 0, 0, 0, 4);
    EMIT(OP_MOVI, 5, 0, 0, 0, 0);
    EMIT(OP_IMAD, 6, 0, 4, 5, 0); /* r6 = tid * 4 */
    EMIT(OP_STS, 0, 6, 2, 0, 0);
    EMIT(OP_STS, 0, 6, 3, 0, 1024);
    EMIT(OP_BAR_SYNC, 0, 0, 0, 0, 0);

    /* Convert integer tile inputs to bounded float32 in [-2048, 2048] */
    EMIT(OP_MOVI, 7, 0, 0, 0, 0);
    EMIT(OP_CVT_F32_I32, 8, 7, 0, 0, 0); /* f_acc = 0.0f */
    EMIT(OP_MOVI, 9, 0, 0, 0, 15);
    EMIT(OP_IAND, 10, 2, 9, 0, 0);
    EMIT(OP_IAND, 11, 3, 9, 0, 0);
    EMIT(OP_CVT_F32_I32, 12, 10, 0, 0, 0);
    EMIT(OP_CVT_F32_I32, 13, 11, 0, 0, 0);

    /* 8-step inner product across shuffled tile lanes with FFMA and FNMA */
    for (int k = 0; k < 8; k++) {
        EMIT(OP_SHFL_XOR, 14, 12, 0, 0, (k & 3) + 1);
        EMIT(OP_SHFL_XOR, 15, 13, 0, 0, ((k + 1) & 3) + 1);
        if ((k & 1) == 0) {
            EMIT(OP_FFMA, 8, 14, 15, 8, 0);
        } else {
            EMIT(OP_FNMA, 8, 14, 15, 8, 0);
            EMIT(OP_FFMA, 8, 12, 13, 8, 0);
        }
    }

    /* ReLU clamp via relaxed FMAX(f_acc, 0.0f) */
    EMIT(OP_CVT_F32_I32, 16, 7, 0, 0, 0);
    EMIT(OP_FMAX, 8, 8, 16, 0, 0);
    EMIT(OP_CVT_I32_F32, 17, 8, 0, 0, 0);

    /* Store output back to global memory */
    EMIT(OP_STG, 0, 0, 17, 0, 2048);
    EMIT(OP_RET, 0, 0, 0, 0, 0);
    return n;
}

/* Kernel 3: Nested 2-level Divergent Collatz / SELP Kernel exercising IPDOM stack */
uint32_t build_kernel_divergent_collatz(SimtInsn *buf, uint32_t cap) {
    uint32_t n = 0;
    EMIT(OP_TID, 0, 0, 0, 0, 0);
    EMIT(OP_LANEID, 1, 0, 0, 0, 0);

    /* x = tid + 17 */
    EMIT(OP_IADDI, 2, 0, 0, 0, 17);
    EMIT(OP_MOVI, 3, 0, 0, 0, 0); /* step count */
    EMIT(OP_MOVI, 4, 0, 0, 0, 1);
    EMIT(OP_MOVI, 5, 0, 0, 0, 3);
    EMIT(OP_MOVI, 6, 0, 0, 0, 16);

    /* Loop 12 iterations with divergent even/odd & threshold branches */
    EMIT(OP_MOVI, 7, 0, 0, 0, 0); /* iter = 0 */
    uint32_t loop_top = n;
    EMIT(OP_ISETP_LT, 0, 7, 6, 0, 0); /* p0 = (iter < 16) */

    /* Nested divergence: if (x & 1) { x = 3*x + 1 } else { x = x >> 1 } */
    EMIT(OP_ISETP_AND_NZ, 1, 2, 0, 0, 1); /* p1 = odd */
    uint32_t ssy_outer = n;
    EMIT(OP_SSY, 0, 0, 0, 0, 0);
    EMIT(OP_BRA, 0, 1, 0, 0, 0);

    /* Even branch: x >>= 1; if (x & 2) step += 2 */
    EMIT(OP_ISHR, 2, 2, 4, 0, 0);
    EMIT(OP_ISETP_AND_NZ, 2, 2, 0, 0, 2);
    uint32_t ssy_inner = n;
    EMIT(OP_SSY, 0, 0, 0, 0, 0);
    EMIT(OP_BRA, 0, 2, 0, 0, 0);
    EMIT(OP_IADDI, 3, 3, 0, 0, 1);
    EMIT(OP_SYNC, 0, 0, 0, 0, 0);
    uint32_t inner_taken = n;
    EMIT(OP_IADDI, 3, 3, 0, 0, 3);
    EMIT(OP_SYNC, 0, 0, 0, 0, 0);
    uint32_t inner_reconv = n;
    buf[ssy_inner].imm = (int32_t)inner_reconv;
    buf[ssy_inner + 1].imm = (int32_t)inner_taken;
    EMIT(OP_SYNC, 0, 0, 0, 0, 0);

    /* Odd branch: x = 3*x + 1; step += 2 */
    uint32_t odd_branch = n;
    EMIT(OP_IMAD, 2, 2, 5, 4, 0);
    EMIT(OP_IADDI, 3, 3, 0, 0, 2);
    EMIT(OP_SYNC, 0, 0, 0, 0, 0);
    uint32_t outer_reconv = n;

    buf[ssy_outer].imm = (int32_t)outer_reconv;
    buf[ssy_outer + 1].imm = (int32_t)odd_branch;

    /* Predicated SELP update */
    EMIT(OP_IADDI, 8, 2, 0, 0, 7);
    EMIT(OP_SELP, 2, 8, 2, 1, 0);

    /* iter++ and branch back if p0 */
    EMIT(OP_IADDI, 7, 7, 0, 0, 1);
    EMIT(OP_ISETP_LT, 0, 7, 6, 0, 0);
    EMIT(OP_BRA, 0, 0, 0, 0, (int32_t)loop_top);

    /* Store final x and step count to global memory */
    EMIT(OP_IADD, 9, 2, 3, 0, 0);
    EMIT(OP_STG, 0, 0, 9, 0, 3072);
    EMIT(OP_RET, 0, 0, 0, 0, 0);
    return n;
}
