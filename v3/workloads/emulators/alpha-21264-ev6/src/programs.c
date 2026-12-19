#include "alpha.h"
#include "glorp_shim.h"

typedef struct AsmBuf {
    AlphaEv6Cpu *cpu;
    uint64_t     base;
    uint32_t     count;
} AsmBuf;

static inline uint32_t emit(AsmBuf *ab, uint32_t insn) {
    uint32_t idx = ab->count++;
    ev6_phys_write32(ab->cpu, ab->base + (uint64_t)idx * 4ULL, insn);
    return idx;
}

static inline void patch_br(AsmBuf *ab, uint32_t at_idx, uint32_t op, uint32_t ra, uint32_t target_idx) {
    int32_t disp = (int32_t)target_idx - (int32_t)(at_idx + 1u);
    ev6_phys_write32(ab->cpu, ab->base + (uint64_t)at_idx * 4ULL, a_br(op, ra, disp));
}

static void reset_cpu_for_program(AlphaEv6Cpu *cpu, uint64_t entry_pc) {
    for (uint32_t i = 0; i < 32u; i++) {
        cpu->r[i] = 0ULL;
        cpu->f[i] = 0ULL;
        cpu->v[i] = wasm_i32x4_splat(0);
        cpu->cluster_reg_ready[0][i] = 0ULL;
        cpu->cluster_reg_ready[1][i] = 0ULL;
        cpu->reg_producer_cluster[i] = 0u;
    }
    for (uint32_t i = 0; i < 4u; i++) cpu->pal_shadow[i] = 0ULL;
    for (uint32_t i = 0; i < ALPHA_DTB_SIZE; i++) {
        cpu->dtb_vpn[i] = 0ULL;
        cpu->dtb_pfn[i] = 0ULL;
        cpu->dtb_valid[i] = 0u;
    }
    cpu->dtb_next = 0u;
    cpu->cluster_busy_until[0] = 0ULL;
    cpu->cluster_busy_until[1] = 0ULL;
    cpu->fetch_cycle = 0ULL;
    cpu->lock_flag = 0u;
    cpu->lock_addr = 0ULL;
    cpu->pal_mode = 0u;
    cpu->ps = 0u;
    cpu->halted = 0;
    cpu->fault_code = 0;
    cpu->r[30] = 0x0003E000ULL; /* SP */
    cpu->pc = entry_pc;
}

/* Install PALcode DTB_MISS (0x1080) & CALLSYS (0x1100) vectors */
static void install_palcode(AlphaEv6Cpu *cpu) {
    cpu->palbr = 0x00001000ULL;

    /* DTB_MISS handler at palbr + 0x0080 (uses EV6 PAL shadow R4..R7) */
    AsmBuf dtb = { cpu, 0x00001080ULL, 0u };
    emit(&dtb, a_hw_ipr(0x19u, 4u, IPR_VA));           /* R4 = va_fault */
    emit(&dtb, a_hw_ipr(0x19u, 5u, IPR_PTBR));         /* R5 = ptbr */
    emit(&dtb, a_opr_lit(0x12u, 4u, 12u, 0x34u, 6u));  /* SRL R4, #12, R6 */
    emit(&dtb, a_opr_lit(0x11u, 6u, 0x0Fu, 0x00u, 6u));/* AND R6, #15, R6 */
    emit(&dtb, a_opr_reg(0x10u, 6u, 5u, 0x32u, 6u));   /* S8ADDQ R6, R5, R6 */
    emit(&dtb, a_mem(0x29u, 7u, 6u, 0));               /* LDQ R7, 0(R6) */
    emit(&dtb, a_hw_ipr(0x1Du, 4u, IPR_DTB_TAG));      /* HW_MTPR R4, IPR_DTB_TAG */
    emit(&dtb, a_hw_ipr(0x1Du, 7u, IPR_DTB_PTE));      /* HW_MTPR R7, IPR_DTB_PTE */
    emit(&dtb, a_pal(PAL_REI));                        /* CALL_PAL REI */

    /* CALLSYS handler at palbr + 0x0100 */
    AsmBuf sys = { cpu, 0x00001100ULL, 0u };
    emit(&sys, a_hw_ipr(0x19u, 4u, IPR_PS));           /* R4 = ps */
    emit(&sys, a_opr_lit(0x10u, 4u, 1u, 0x20u, 4u));   /* ADDQ R4, 1, R4 */
    emit(&sys, a_hw_ipr(0x1Du, 4u, IPR_PS));           /* ps = R4 */
    emit(&sys, a_opr_lit(0x12u, 16u, 3u, 0x39u, 0u));  /* SLL R16, #3, R0 */
    emit(&sys, a_opr_lit(0x10u, 0u, 0x55u, 0x20u, 0u));/* ADDQ R0, #0x55, R0 */
    emit(&sys, a_pal(PAL_REI));                        /* CALL_PAL REI */
}

/* ==========================================================================
 * Program 1: Lock-Free LL/SC Atomic Ring Buffer & CAS Stress
 * ========================================================================== */
static uint64_t run_prog1_llsc(AlphaEv6Cpu *cpu, uint64_t seed) {
    /* Initialize ring memory */
    ev6_phys_write64(cpu, 0x00004000ULL, 0ULL); /* head */
    ev6_phys_write64(cpu, 0x00004040ULL, 0ULL); /* tail */
    ev6_phys_write64(cpu, 0x00004080ULL, 0ULL); /* atomic_sum */
    for (uint32_t i = 0; i < 64u; i++) {
        ev6_phys_write64(cpu, 0x00004400ULL + (uint64_t)i * 8ULL, 0ULL);
    }

    AsmBuf ab = { cpu, 0x00002000ULL, 0u };
    /* R1 = &head (0x4000), R2 = &atomic_sum (0x4080), R3 = &ring (0x4400) */
    emit(&ab, a_mem(0x08u, 1u, 31u, 0x4000));
    emit(&ab, a_mem(0x08u, 2u, 31u, 0x4080));
    emit(&ab, a_mem(0x08u, 3u, 31u, 0x4400));
    emit(&ab, a_opr_lit(0x11u, 31u, 120u, 0x20u, 4u)); /* R4 = 120 iterations */
    emit(&ab, a_opr_lit(0x11u, 31u, 0u, 0x20u, 5u));   /* R5 = i = 0 */
    emit(&ab, a_opr_lit(0x11u, 31u, 0u, 0x20u, 20u));  /* R20 = retry_count */
    emit(&ab, a_opr_lit(0x11u, 31u, 0x5Au, 0x20u, 6u));/* R6 = val_acc */

    /* loop: */
    uint32_t lbl_loop = ab.count;
    /* Reserve slot via LL/SC on head (0x4000) */
    uint32_t lbl_hd_retry = ab.count;
    emit(&ab, a_mem(0x2Bu, 10u, 1u, 0));               /* LDQ_L R10, 0(R1) */
    emit(&ab, a_opr_lit(0x10u, 10u, 1u, 0x20u, 11u));  /* ADDQ R10, 1, R11 */
    emit(&ab, a_mem(0x2Fu, 11u, 1u, 0));               /* STQ_C R11, 0(R1) */
    uint32_t br_hd_fail = emit(&ab, a_br(0x39u, 11u, 0)); /* BEQ R11, hd_retry */

    /* Compute payload value = (R5 * 37 + R6) ^ (R10 << 3) */
    emit(&ab, a_opr_lit(0x13u, 5u, 37u, 0x20u, 12u));  /* MULQ R5, 37, R12 */
    emit(&ab, a_opr_reg(0x10u, 12u, 6u, 0x20u, 12u));  /* ADDQ R12, R6, R12 */
    emit(&ab, a_opr_lit(0x12u, 10u, 3u, 0x39u, 13u));  /* SLL R10, 3, R13 */
    emit(&ab, a_opr_reg(0x11u, 12u, 13u, 0x40u, 12u)); /* XOR R12, R13, R12 */

    /* Store payload into ring[R10 & 63] */
    emit(&ab, a_opr_lit(0x11u, 10u, 63u, 0x00u, 14u)); /* AND R10, 63, R14 */
    emit(&ab, a_opr_reg(0x10u, 14u, 3u, 0x32u, 15u));  /* S8ADDQ R14, R3, R15 */
    emit(&ab, a_mem(0x2Du, 12u, 15u, 0));              /* STQ R12, 0(R15) */

    /* Atomic sum accumulation via LL/SC on 0x4080 (subject to snoop invalidation) */
    uint32_t lbl_sum_retry = ab.count;
    emit(&ab, a_mem(0x2Bu, 16u, 2u, 0));               /* LDQ_L R16, 0(R2) */
    emit(&ab, a_opr_reg(0x10u, 16u, 12u, 0x20u, 17u)); /* ADDQ R16, R12, R17 */
    emit(&ab, a_mem(0x2Fu, 17u, 2u, 0));               /* STQ_C R17, 0(R2) */
    uint32_t br_sum_fail = emit(&ab, a_br(0x39u, 17u, 0)); /* BEQ R17, sum_inc */
    uint32_t br_sum_ok = emit(&ab, a_br(0x30u, 31u, 0));   /* BR sum_ok */

    uint32_t lbl_sum_inc = ab.count;
    emit(&ab, a_opr_lit(0x10u, 20u, 1u, 0x20u, 20u));  /* ADDQ R20, 1, R20 */
    uint32_t br_sum_back = emit(&ab, a_br(0x30u, 31u, 0));

    uint32_t lbl_sum_ok = ab.count;
    /* Update val_acc and loop counter */
    emit(&ab, a_opr_reg(0x11u, 6u, 12u, 0x40u, 6u));   /* XOR R6, R12, R6 */
    emit(&ab, a_opr_lit(0x10u, 5u, 1u, 0x20u, 5u));    /* ADDQ R5, 1, R5 */
    emit(&ab, a_opr_reg(0x10u, 5u, 4u, 0x1Du, 18u));   /* CMPULT R5, R4, R18 */
    uint32_t br_loop = emit(&ab, a_br(0x3Du, 18u, 0)); /* BNE R18, loop */

    emit(&ab, a_mem(0x2Du, 20u, 1u, 0xC0));            /* STQ R20, 0xC0(R1) -> 0x40C0 */
    emit(&ab, a_pal(PAL_HALT));

    patch_br(&ab, br_hd_fail, 0x39u, 11u, lbl_hd_retry);
    patch_br(&ab, br_sum_fail, 0x39u, 17u, lbl_sum_inc);
    patch_br(&ab, br_sum_ok, 0x30u, 31u, lbl_sum_ok);
    patch_br(&ab, br_sum_back, 0x30u, 31u, lbl_sum_retry);
    patch_br(&ab, br_loop, 0x3Du, 18u, lbl_loop);

    reset_cpu_for_program(cpu, 0x00002000ULL);
    cpu->r[6] = seed & 0xFFFFULL;
    ev6_run(cpu, 200000ULL, 11u, 0x00004080ULL);
    return ev6_phys_read64(cpu, 0x00004080ULL) ^ ev6_phys_read64(cpu, 0x00004000ULL);
}

/* ==========================================================================
 * Program 2: Cluster-Scheduled DSP & MVI Vector Kernel (Relaxed-SIMD)
 * ========================================================================== */
static uint64_t run_prog2_dsp_mvi(AlphaEv6Cpu *cpu, uint64_t seed) {
    uint64_t rng = seed ^ 0xA21264E6ULL;
    /* Populate macroblocks A (0x8000), B (0x8800), and dyadic float/perm tables (0x9000) */
    for (uint32_t i = 0; i < 64u; i++) {
        uint8_t blkA[16], blkB[16];
        for (uint32_t k = 0; k < 16u; k++) {
            uint64_t r = glorp_splitmix64(&rng);
            blkA[k] = (uint8_t)(r & 0x7Fu);
            blkB[k] = (uint8_t)((r >> 8) & 0x7Fu);
        }
        ev6_phys_write128(cpu, 0x00008000ULL + (uint64_t)i * 16ULL, wasm_v128_load(blkA));
        ev6_phys_write128(cpu, 0x00008800ULL + (uint64_t)i * 16ULL, wasm_v128_load(blkB));
    }

    /* Permutation table (indices 0..15 plus 2 out-of-range lanes >= 16) */
    static const uint8_t perm_idx[16] = {3, 7, 11, 15, 0, 4, 8, 12, 2, 6, 10, 14, 1, 5, 20, 25};
    /* Dyadic exact integer floats for relaxed FMA */
    static const float f_scale[4] = {2.0f, -4.0f, 0.5f, 8.0f};
    static const float f_bias[4]  = {16.0f, 32.0f, 64.0f, 128.0f};
    /* Q15 weights */
    static const int16_t q15_w[8] = {16384, -12000, 8192, -20000, 24000, -16384, 10000, -8192};

    ev6_phys_write128(cpu, 0x00009000ULL, wasm_v128_load(perm_idx));
    ev6_phys_write128(cpu, 0x00009010ULL, wasm_v128_load(f_scale));
    ev6_phys_write128(cpu, 0x00009020ULL, wasm_v128_load(f_bias));
    ev6_phys_write128(cpu, 0x00009030ULL, wasm_v128_load(q15_w));

    AsmBuf ab = { cpu, 0x00006000ULL, 0u };
    /* Load 0x8000, 0x8800, 0x9000, 0x9400 cleanly via LDA + ADDQ */
    emit(&ab, a_mem(0x08u, 1u, 31u, 0x4000));                    /* LDA R1, 0x4000 */
    emit(&ab, a_opr_reg(0x10u, 1u, 1u, 0x20u, 1u));              /* ADDQ R1, R1, R1 -> 0x8000 */
    emit(&ab, a_mem(0x08u, 2u, 1u, 0x0800));                     /* LDA R2, 0x800(R1) -> 0x8800 */
    emit(&ab, a_mem(0x08u, 3u, 1u, 0x1000));                     /* LDA R3, 0x1000(R1) -> 0x9000 */
    emit(&ab, a_mem(0x08u, 4u, 1u, 0x1400));                     /* LDA R4, 0x1400(R1) -> 0x9400 */

    /* Load constant vectors V10=perm_idx, V11=f_scale, V12=f_bias, V13=q15_w */
    emit(&ab, a_mem(0x1Eu, 10u, 3u, 0x00));                      /* VLDV V10, 0(R3) */
    emit(&ab, a_mem(0x1Eu, 11u, 3u, 0x10));                      /* VLDV V11, 16(R3) */
    emit(&ab, a_mem(0x1Eu, 12u, 3u, 0x20));                      /* VLDV V12, 32(R3) */
    emit(&ab, a_mem(0x1Eu, 13u, 3u, 0x30));                      /* VLDV V13, 48(R3) */
    /* V14 = 0 accumulator */
    emit(&ab, a_mvi(31u, 31u, MVI_GPR_TO_V, 14u));
    /* V15 = f_bias initial */
    emit(&ab, a_mem(0x1Eu, 15u, 3u, 0x20));

    emit(&ab, a_opr_lit(0x11u, 31u, 64u, 0x20u, 5u));            /* R5 = 64 blocks */
    emit(&ab, a_opr_lit(0x11u, 31u, 0u, 0x20u, 6u));             /* R6 = sad_total */
    emit(&ab, a_opr_lit(0x11u, 31u, 0u, 0x20u, 7u));             /* R7 = scalar_hash */

    uint32_t lbl_loop = ab.count;
    emit(&ab, a_mem(0x1Eu, 1u, 1u, 0));                          /* VLDV V1, 0(R1) */
    emit(&ab, a_mem(0x1Eu, 2u, 2u, 0));                          /* VLDV V2, 0(R2) */

    /* MVI operations: PERR (SAD), MINUB8, MAXUB8, VEC_PERM, VEC_SEL, VEC_DOT7, VEC_Q15M, VEC_MADD */
    emit(&ab, a_mvi(1u, 2u, MVI_PERR, 8u));                      /* R8 = SAD(V1, V2) */
    emit(&ab, a_mvi(1u, 2u, MVI_MINUB8, 3u));                    /* V3 = min_u8(V1, V2) */
    emit(&ab, a_mvi(1u, 2u, MVI_MAXUB8, 4u));                    /* V4 = max_u8(V1, V2) */
    emit(&ab, a_mvi(3u, 10u, MVI_VEC_PERM, 5u));                 /* V5 = permute(V3, V10) */
    emit(&ab, a_mvi(4u, 3u, MVI_VEC_CMPGT, 6u));                 /* V6 = mask (V4 > V3) */
    emit(&ab, a_mvi(5u, 4u, MVI_VEC_SEL, 6u));                   /* V6 = select(V5, V4, V6) */
    emit(&ab, a_mvi(6u, 1u, MVI_VEC_DOT7, 14u));                 /* V14 += dot7(V6, V1 & 0x7F) */
    emit(&ab, a_mvi(6u, 13u, MVI_VEC_Q15M, 7u));                 /* V7 = q15mulr(V6, V13) */
    emit(&ab, a_mvi(11u, 12u, MVI_VEC_MADD, 15u));               /* V15 = V11 * V12 + V15 */
    emit(&ab, a_mvi(15u, 12u, MVI_VEC_FMIN, 16u));               /* V16 = fmin(V15, V12) */
    emit(&ab, a_mvi(16u, 11u, MVI_VEC_FMAX, 16u));               /* V16 = fmax(V16, V11) */
    emit(&ab, a_mvi(14u, 7u, MVI_VEC_ADD32, 9u));                /* V9 = V14 + V7 */
    emit(&ab, a_mem(0x1Fu, 9u, 4u, 0));                          /* VSTV V9, 0(R4) */

    /* Interleaved EV6 dual-cluster integer ops (deliberately cross-cluster MULQ + CMOV + byte ops) */
    emit(&ab, a_opr_reg(0x10u, 6u, 8u, 0x20u, 6u));              /* ADDQ R6, R8, R6 */
    emit(&ab, a_opr_lit(0x13u, 8u, 13u, 0x20u, 9u));             /* MULQ R8, 13, R9 (Cluster 1, 7-cyc) */
    emit(&ab, a_opr_lit(0x12u, 9u, 0xF0u, 0x31u, 10u));          /* ZAPNOT R9, 0xF0, R10 */
    emit(&ab, a_opr_lit(0x12u, 9u, 2u, 0x06u, 11u));             /* EXTBL R9, 2, R11 */
    emit(&ab, a_opr_lit(0x12u, 11u, 5u, 0x0Bu, 11u));            /* INSBL R11, 5, R11 */
    emit(&ab, a_opr_reg(0x11u, 10u, 11u, 0x40u, 10u));           /* XOR R10, R11, R10 */
    emit(&ab, a_opr_lit(0x11u, 8u, 1u, 0x00u, 12u));             /* AND R8, 1, R12 */
    emit(&ab, a_opr_reg(0x11u, 12u, 10u, 0x26u, 7u));            /* CMOVNE R12, R10, R7 */
    emit(&ab, a_opr_reg(0x10u, 7u, 9u, 0x20u, 7u));              /* ADDQ R7, R9, R7 */

    /* Advance pointers & decrement counter */
    emit(&ab, a_opr_lit(0x10u, 1u, 16u, 0x20u, 1u));
    emit(&ab, a_opr_lit(0x10u, 2u, 16u, 0x20u, 2u));
    emit(&ab, a_opr_lit(0x10u, 4u, 16u, 0x20u, 4u));
    emit(&ab, a_opr_lit(0x10u, 5u, 1u, 0x29u, 5u));              /* SUBQ R5, 1, R5 */
    uint32_t br_loop = emit(&ab, a_br(0x3Du, 5u, 0));            /* BNE R5, loop */

    /* Extract final vector lanes & store summary */
    emit(&ab, a_mvi(14u, 0u, MVI_V_TO_GPR, 13u));
    emit(&ab, a_mvi(16u, 1u, MVI_V_TO_GPR, 14u));
    emit(&ab, a_opr_reg(0x11u, 6u, 7u, 0x40u, 15u));
    emit(&ab, a_opr_reg(0x11u, 15u, 13u, 0x40u, 15u));
    emit(&ab, a_opr_reg(0x11u, 15u, 14u, 0x40u, 15u));
    emit(&ab, a_mem(0x2Du, 15u, 3u, 0x80));                      /* STQ R15, 0x9080 */
    emit(&ab, a_pal(PAL_HALT));

    patch_br(&ab, br_loop, 0x3Du, 5u, lbl_loop);

    reset_cpu_for_program(cpu, 0x00006000ULL);
    ev6_run(cpu, 200000ULL, 0u, 0ULL);
    return ev6_phys_read64(cpu, 0x00009080ULL);
}

/* ==========================================================================
 * Program 3: PALcode SWPPAL Context Switch + Virtual Memory DTB_MISS + REI
 * ========================================================================== */
static uint64_t run_prog3_pal_vm(AlphaEv6Cpu *cpu, uint64_t seed) {
    /* Setup Page Table A (0xE100) -> PFNs 0x10..0x13, Page Table B (0xE200) -> PFNs 0x14..0x17 */
    for (uint32_t i = 0; i < 16u; i++) {
        ev6_phys_write64(cpu, 0x0000E100ULL + (uint64_t)i * 8ULL, 0x10ULL + (i & 3u));
        ev6_phys_write64(cpu, 0x0000E200ULL + (uint64_t)i * 8ULL, 0x14ULL + (i & 3u));
    }
    /* Seed physical pages 0x10..0x17 */
    for (uint32_t p = 0; p < 8u; p++) {
        uint64_t pbase = (0x10ULL + p) << 12;
        for (uint32_t w = 0; w < 32u; w++) {
            ev6_phys_write64(cpu, pbase + (uint64_t)w * 8ULL,
                             seed ^ ((uint64_t)p << 16) ^ ((uint64_t)w * 0x9E37ULL));
        }
    }

    /* Setup PCB_A (0xE000) and PCB_B (0xE040) */
    ev6_phys_write64(cpu, 0x0000E000ULL, 0x0000C000ULL); /* PC_A */
    ev6_phys_write64(cpu, 0x0000E008ULL, 0x0003D000ULL); /* SP_A */
    ev6_phys_write64(cpu, 0x0000E010ULL, 0x0000E100ULL); /* PTBR_A */
    ev6_phys_write64(cpu, 0x0000E018ULL, 0xAAAA0001ULL); /* UNIQ_A */
    ev6_phys_write64(cpu, 0x0000E020ULL, 0ULL);          /* PS_A */

    ev6_phys_write64(cpu, 0x0000E040ULL, 0x0000C400ULL); /* PC_B */
    ev6_phys_write64(cpu, 0x0000E048ULL, 0x0003E000ULL); /* SP_B */
    ev6_phys_write64(cpu, 0x0000E050ULL, 0x0000E200ULL); /* PTBR_B */
    ev6_phys_write64(cpu, 0x0000E058ULL, 0xBBBB0002ULL); /* UNIQ_B */
    ev6_phys_write64(cpu, 0x0000E060ULL, 0ULL);          /* PS_B */

    /* Build Thread A at 0xC000:
     * Reads across 4 virtual pages (0x80010000..0x80013000) triggering DTB_MISS -> PAL -> REI,
     * invokes CALLSYS, updates UNIQ, SWPPAL to Thread B, and on return verifies & halts. */
    AsmBuf ta = { cpu, 0x0000C000ULL, 0u };
    /* Construct R1 = 0x80010000 via LDAH(0x8001 -> -32767? No, 1 << 16 | 0x8000 << 16):
     * Cleanly: R1 = 1; SLL R1, 31 -> 0x80000000; LDAH R1, 1(R1) -> 0x80010000! */
    emit(&ta, a_opr_lit(0x11u, 31u, 1u, 0x20u, 1u));
    emit(&ta, a_opr_lit(0x12u, 1u, 31u, 0x39u, 1u));   /* R1 = 0x80000000 */
    emit(&ta, a_mem(0x09u, 1u, 1u, 1));                /* LDAH R1, 1(R1) -> 0x80010000 */
    emit(&ta, a_opr_lit(0x11u, 31u, 4u, 0x20u, 2u));   /* R2 = 4 pages */
    emit(&ta, a_opr_lit(0x11u, 31u, 0u, 0x20u, 3u));   /* R3 = sum_A */

    uint32_t lbl_a_loop = ta.count;
    emit(&ta, a_mem(0x29u, 8u, 1u, 0));                /* LDQ R8, 0(R1) -> virtual! */
    emit(&ta, a_mem(0x29u, 9u, 1u, 64));               /* LDQ R9, 64(R1) */
    emit(&ta, a_opr_reg(0x10u, 8u, 9u, 0x20u, 8u));
    emit(&ta, a_opr_reg(0x10u, 3u, 8u, 0x20u, 3u));
    emit(&ta, a_mem(0x2Du, 3u, 1u, 128));              /* STQ R3, 128(R1) -> virtual write! */
    emit(&ta, a_mem(0x08u, 1u, 1u, 0x1000));           /* LDA R1, 0x1000(R1) -> next page */
    emit(&ta, a_opr_lit(0x10u, 2u, 1u, 0x29u, 2u));
    uint32_t br_a_loop = emit(&ta, a_br(0x3Du, 2u, 0));

    emit(&ta, a_pal(PAL_RDUNIQ));                      /* R0 = UNIQ_A */
    emit(&ta, a_opr_reg(0x10u, 3u, 0u, 0x20u, 3u));
    emit(&ta, a_opr_lit(0x11u, 31u, 0x2Au, 0x20u, 16u));
    emit(&ta, a_pal(PAL_CALLSYS));                     /* R0 = (0x2A << 3) + 0x55 */
    emit(&ta, a_opr_reg(0x10u, 3u, 0u, 0x20u, 3u));

    /* SWPPAL(old=0xE000, new=0xE040) */
    emit(&ta, a_mem(0x08u, 16u, 31u, 0x7000));
    emit(&ta, a_mem(0x08u, 16u, 16u, 0x7000));         /* R16 = 0xE000 */
    emit(&ta, a_mem(0x08u, 17u, 16u, 0x40));           /* R17 = 0xE040 */
    emit(&ta, a_pal(PAL_SWPPAL));

    /* Resumed by Thread B! Read shared result written by Thread B + verify UNIQ_A restored */
    emit(&ta, a_pal(PAL_RDUNIQ));
    emit(&ta, a_opr_reg(0x11u, 3u, 0u, 0x40u, 3u));
    emit(&ta, a_mem(0x08u, 18u, 31u, 0x7080));
    emit(&ta, a_mem(0x08u, 18u, 18u, 0x7080));         /* 0xE100 -> read 0xE080 */
    emit(&ta, a_mem(0x29u, 19u, 18u, -0x80));          /* LDQ R19, 0xE080 */
    emit(&ta, a_opr_reg(0x10u, 3u, 19u, 0x20u, 3u));
    emit(&ta, a_mem(0x2Du, 3u, 18u, -0x78));           /* STQ R3, 0xE088 */
    emit(&ta, a_pal(PAL_HALT));

    patch_br(&ta, br_a_loop, 0x3Du, 2u, lbl_a_loop);

    /* Build Thread B at 0xC400:
     * Accesses virtual pages 0x80010000..0x80013000 (which now map to physical 0x14..0x17 after DTB flush!),
     * writes result to 0xE080, calls WRUNIQ, then SWPPAL back to Thread A! */
    AsmBuf tb = { cpu, 0x0000C400ULL, 0u };
    emit(&tb, a_opr_lit(0x11u, 31u, 1u, 0x20u, 1u));
    emit(&tb, a_opr_lit(0x12u, 1u, 31u, 0x39u, 1u));   /* R1 = 0x80000000 */
    emit(&tb, a_mem(0x09u, 1u, 1u, 1));                /* R1 = 0x80010000 */
    emit(&tb, a_opr_lit(0x11u, 31u, 4u, 0x20u, 2u));   /* R2 = 4 pages */
    emit(&tb, a_opr_lit(0x11u, 31u, 0u, 0x20u, 21u));  /* R21 = sum_B */

    uint32_t lbl_b_loop = tb.count;
    emit(&tb, a_mem(0x29u, 8u, 1u, 16));               /* LDQ R8, 16(R1) */
    emit(&tb, a_opr_reg(0x10u, 21u, 8u, 0x20u, 21u));
    emit(&tb, a_mem(0x08u, 1u, 1u, 0x1000));
    emit(&tb, a_opr_lit(0x10u, 2u, 1u, 0x29u, 2u));
    uint32_t br_b_loop = emit(&tb, a_br(0x3Du, 2u, 0));

    emit(&tb, a_pal(PAL_RDUNIQ));
    emit(&tb, a_opr_reg(0x10u, 21u, 0u, 0x20u, 21u));
    emit(&tb, a_mem(0x08u, 18u, 31u, 0x7040));
    emit(&tb, a_mem(0x08u, 18u, 18u, 0x7040));         /* R18 = 0xE080 */
    emit(&tb, a_mem(0x2Du, 21u, 18u, 0));              /* STQ R21, 0xE080 */

    /* SWPPAL(old=0xE040, new=0xE000) back to Thread A */
    emit(&tb, a_mem(0x08u, 16u, 31u, 0x7020));
    emit(&tb, a_mem(0x08u, 16u, 16u, 0x7020));         /* R16 = 0xE040 */
    emit(&tb, a_mem(0x08u, 17u, 16u, -0x40));          /* R17 = 0xE000 */
    emit(&tb, a_pal(PAL_SWPPAL));

    patch_br(&tb, br_b_loop, 0x3Du, 2u, lbl_b_loop);

    reset_cpu_for_program(cpu, 0x0000C000ULL);
    cpu->ptbr = ev6_phys_read64(cpu, 0x0000E010ULL);
    cpu->uniq = ev6_phys_read64(cpu, 0x0000E018ULL);
    cpu->r[30] = ev6_phys_read64(cpu, 0x0000E008ULL);
    ev6_run(cpu, 200000ULL, 0u, 0ULL);
    return ev6_phys_read64(cpu, 0x0000E088ULL);
}

uint64_t run_alpha_programs(AlphaEv6Cpu *cpu, uint64_t seed) {
    install_palcode(cpu);
    uint64_t s1 = run_prog1_llsc(cpu, seed);
    if (cpu->fault_code != 0) return 0ULL;
    uint64_t s2 = run_prog2_dsp_mvi(cpu, seed ^ s1);
    if (cpu->fault_code != 0) return 0ULL;
    uint64_t s3 = run_prog3_pal_vm(cpu, seed ^ s2);
    if (cpu->fault_code != 0) return 0ULL;

    uint64_t sig = glorp_fnv1a64_init();
    sig = glorp_fnv1a64_u64(sig, s1);
    sig = glorp_fnv1a64_u64(sig, s2);
    sig = glorp_fnv1a64_u64(sig, s3);
    return sig;
}
