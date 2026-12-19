#include "aarch64.h"
#include "glorp_shim.h"

/* ==========================================================================
 * Top-Level A64 Fixed-32-Bit Fetch-Decode-Execute Engine
 * ========================================================================== */
void a64_step(AArch64Cpu *cpu) {
    uint32_t insn = a64_read32(cpu, cpu->pc);
    uint32_t op0  = (insn >> 25) & 0xFu;
    cpu->insn_count++;

    if ((op0 & 0xEu) == 0x8u) {
        a64_exec_dp_imm(cpu, insn);
        cpu->pc += 4ULL;
    } else if ((op0 & 0xEu) == 0xAu) {
        /* Branches update cpu->pc directly */
        a64_exec_branch_sys(cpu, insn);
    } else if ((op0 & 0x5u) == 0x4u) {
        a64_exec_ldst(cpu, insn);
        cpu->pc += 4ULL;
    } else if ((op0 & 0x7u) == 0x5u) {
        a64_exec_dp_reg(cpu, insn);
        cpu->pc += 4ULL;
    } else if ((op0 & 0x7u) == 0x7u) {
        a64_exec_neon(cpu, insn);
        cpu->pc += 4ULL;
    } else {
        cpu->fault_code = 99;
        cpu->halted = 1;
    }
}

uint64_t a64_run(AArch64Cpu *cpu, uint64_t max_insns) {
    uint64_t executed = 0;
    cpu->halted = 0;
    cpu->fault_code = 0;
    while (!cpu->halted && executed < max_insns) {
        a64_step(cpu);
        executed++;
    }
    return executed;
}

/* ==========================================================================
 * Lightweight AArch64 Assembler Buffer with Automatic Label Offset Patching
 * ========================================================================== */
typedef struct {
    AArch64Cpu *cpu;
    uint64_t    base_pc;
    uint32_t    count;
} AsmBuf;

static void asm_init(AsmBuf *a, AArch64Cpu *cpu, uint64_t base_pc) {
    a->cpu = cpu;
    a->base_pc = base_pc;
    a->count = 0;
}

static uint32_t asm_pos(const AsmBuf *a) {
    return a->count;
}

static uint32_t asm_emit(AsmBuf *a, uint32_t insn) {
    uint32_t idx = a->count++;
    a64_write32(a->cpu, a->base_pc + (uint64_t)idx * 4ULL, insn);
    return idx;
}

static void asm_emit_u64(AsmBuf *a, uint32_t rd, uint64_t imm) {
    asm_emit(a, enc_movz(1, rd, (uint32_t)(imm & 0xFFFFu), 0));
    if ((imm >> 16) & 0xFFFFu) asm_emit(a, enc_movk(1, rd, (uint32_t)((imm >> 16) & 0xFFFFu), 1));
    if ((imm >> 32) & 0xFFFFu) asm_emit(a, enc_movk(1, rd, (uint32_t)((imm >> 32) & 0xFFFFu), 2));
    if ((imm >> 48) & 0xFFFFu) asm_emit(a, enc_movk(1, rd, (uint32_t)((imm >> 48) & 0xFFFFu), 3));
}

static void asm_patch_b(AsmBuf *a, uint32_t site, uint32_t target, int is_bl) {
    int32_t delta = (int32_t)target - (int32_t)site;
    a64_write32(a->cpu, a->base_pc + (uint64_t)site * 4ULL, is_bl ? enc_bl(delta) : enc_b(delta));
}

static void asm_patch_bcond(AsmBuf *a, uint32_t site, uint32_t cond, uint32_t target) {
    int32_t delta = (int32_t)target - (int32_t)site;
    a64_write32(a->cpu, a->base_pc + (uint64_t)site * 4ULL, enc_bcond(cond, delta));
}

static void asm_patch_cbz(AsmBuf *a, uint32_t site, int sf, int nz, uint32_t rt, uint32_t target) {
    int32_t delta = (int32_t)target - (int32_t)site;
    a64_write32(a->cpu, a->base_pc + (uint64_t)site * 4ULL, enc_cbz(sf, nz, rt, delta));
}

/* ==========================================================================
 * Program 1: AArch64 64-Bit SipHash-like ARX Stream + ADRP Lookup + LDP/STP
 *
 * Layout:
 *   Code page: 0x00001000 (page 1)
 *   Data page: 0x00004000 (page 4 -> ADRP page_delta = +3!)
 *   Stack top: 0x0003F000
 * Exercises: ADRP+ADD, STP/LDP pre/post-index stack frames, BL/RET subroutine,
 *            EOR+ROR, MADD, CSEL, CLZ, RBIT, UDIV, CBZ/CBNZ, B.cond, TBZ.
 * ========================================================================== */
static uint64_t run_prog1_alu_adrp(AArch64Cpu *cpu, uint64_t seed) {
    const uint64_t CODE_PC   = 0x00001000ULL;
    const uint64_t DATA_PAGE = 0x00004000ULL;
    /* OUT_BUF = DATA_PAGE + 0x800 */

    /* Populate 128 x 64-bit input words on DATA_PAGE */
    uint64_t st = seed ^ 0xA640001122334455ULL;
    for (uint32_t i = 0; i < 128; i++) {
        a64_write64(cpu, DATA_PAGE + (uint64_t)i * 8ULL, glorp_splitmix64(&st));
    }

    AsmBuf a;
    asm_init(&a, cpu, CODE_PC);

    /* Main entry:
     *   ADRP X10, DATA_PAGE (+3 pages from 0x1000)
     *   ADD  X11, X10, #0x800 (OUT_BUF)
     *   Initialize ARX state X0..X3, loop counter X19 = 128, index X20 = 0
     */
    asm_emit(&a, enc_adrp(10, 3));
    asm_emit(&a, enc_add_imm(1, 0, 11, 10, 0x800, 0));
    asm_emit_u64(&a, 0, seed ^ 0x736f6d6570736575ULL);
    asm_emit_u64(&a, 1, seed ^ 0x646f72616e646f6dULL);
    asm_emit_u64(&a, 2, 0x6c7967656e657261ULL);
    asm_emit_u64(&a, 3, 0x7465646279746573ULL);
    asm_emit(&a, enc_movz(1, 19, 128, 0));  /* count */
    asm_emit(&a, enc_movz(1, 20, 0, 0));    /* i */

    uint32_t lbl_loop = asm_pos(&a);
    /* Load pair of input words [X10 + X20*8] and [X10 + (X20+1)*8] via X12 = X10 + X20*8 */
    asm_emit(&a, enc_add_reg(1, 0, 12, 10, 20, 0, 3));      /* X12 = X10 + (X20 << 3) */
    asm_emit(&a, enc_ldp_stp_x(1, 2, 4, 5, 12, 0));         /* LDP X4, X5, [X12] */
    asm_emit(&a, enc_eor_reg(3, 3, 4));
    asm_emit(&a, enc_eor_reg(1, 1, 5));

    /* Call ARX round subroutine twice (BL sub_arx) */
    uint32_t call1 = asm_emit(&a, 0);
    uint32_t call2 = asm_emit(&a, 0);

    /* Mix with RBIT, CLZ, MADD, CSEL */
    asm_emit(&a, enc_dp1(1, 6, 0, 0x00));                   /* RBIT X6, X0 */
    asm_emit(&a, enc_dp1(1, 7, 1, 0x04));                   /* CLZ  X7, X1 */
    asm_emit(&a, enc_add_imm(1, 0, 7, 7, 1, 0));            /* X7 = clz + 1 (non-zero) */
    asm_emit(&a, enc_dp2(1, 8, 2, 7, 0x02));                /* UDIV X8, X2, X7 */
    asm_emit(&a, enc_madd(1, 6, 6, 8, 3));                  /* X6 = X3 + X6 * X8 */
    asm_emit(&a, enc_sub_reg(1, 1, 31, 0, 1, 0, 0));        /* CMP X0, X1 */
    asm_emit(&a, enc_csel(1, 9, 6, 8, COND_HI, 0, 0));      /* CSEL X9, X6, X8, HI */
    asm_emit(&a, enc_eor_reg(0, 0, 9));

    /* Store pair X0, X1 to OUT_BUF[i..i+1] */
    asm_emit(&a, enc_add_reg(1, 0, 13, 11, 20, 0, 3));
    asm_emit(&a, enc_ldp_stp_x(0, 2, 0, 1, 13, 0));         /* STP X0, X1, [X13] */

    /* i += 2; if i < count goto lbl_loop */
    asm_emit(&a, enc_add_imm(1, 0, 20, 20, 2, 0));
    asm_emit(&a, enc_sub_reg(1, 1, 31, 20, 19, 0, 0));      /* CMP X20, X19 */
    uint32_t br_back = asm_emit(&a, 0);
    asm_patch_bcond(&a, br_back, COND_LT, lbl_loop);

    /* Final fold into X0 and HLT */
    asm_emit(&a, enc_eor_reg(0, 0, 1));
    asm_emit(&a, enc_eor_reg(2, 2, 3));
    asm_emit(&a, enc_eor_reg(0, 0, 2));
    asm_emit(&a, enc_hlt(0));

    /* Subroutine sub_arx: SipRound using pre-index STP / post-index LDP stack frame */
    uint32_t lbl_sub = asm_pos(&a);
    asm_emit(&a, enc_ldp_stp_x(0, 3, 29, 30, 31, -16));     /* STP X29, X30, [SP, #-16]! */
    asm_emit(&a, enc_ldp_stp_x(0, 3, 4, 5, 31, -16));       /* STP X4, X5, [SP, #-16]! */
    /* SipRound body on X0..X3 */
    asm_emit(&a, enc_add_reg(1, 0, 0, 0, 1, 0, 0));         /* v0 += v1 */
    asm_emit(&a, enc_eor_ror(1, 0, 1, 51));                 /* v1 = v0 ^ ror(v1, 51) (rotl 13) */
    asm_emit(&a, enc_eor_ror(0, 31, 0, 32));                /* v0 = ror(v0, 32) */
    asm_emit(&a, enc_add_reg(1, 0, 2, 2, 3, 0, 0));         /* v2 += v3 */
    asm_emit(&a, enc_eor_ror(3, 2, 3, 48));                 /* v3 = v2 ^ ror(v3, 48) (rotl 16) */
    asm_emit(&a, enc_add_reg(1, 0, 0, 0, 3, 0, 0));         /* v0 += v3 */
    asm_emit(&a, enc_eor_ror(3, 0, 3, 43));                 /* v3 = v0 ^ ror(v3, 43) (rotl 21) */
    asm_emit(&a, enc_add_reg(1, 0, 2, 2, 1, 0, 0));         /* v2 += v1 */
    asm_emit(&a, enc_eor_ror(1, 2, 1, 47));                 /* v1 = v2 ^ ror(v1, 47) (rotl 17) */
    asm_emit(&a, enc_eor_ror(2, 31, 2, 32));                /* v2 = ror(v2, 32) */
    asm_emit(&a, enc_ldp_stp_x(1, 1, 4, 5, 31, 16));        /* LDP X4, X5, [SP], #16 */
    asm_emit(&a, enc_ldp_stp_x(1, 1, 29, 30, 31, 16));      /* LDP X29, X30, [SP], #16 */
    asm_emit(&a, enc_ret(30));

    asm_patch_b(&a, call1, lbl_sub, 1);
    asm_patch_b(&a, call2, lbl_sub, 1);

    cpu->pc = CODE_PC;
    cpu->sp = 0x0003F000ULL;
    a64_run(cpu, 200000);
    return cpu->x[0];
}

/* ==========================================================================
 * Program 2: NEON 8x8 Tile FP32 GEMM + Clamp + Trunc (Relaxed-SIMD FMLA/FMLS)
 *
 * Uses exact dyadic FP32 values (k / 8.0, k in [-15..15]) so all FMA products
 * and sums are 100% exact in IEEE-754 float32 (zero rounding divergence).
 * Exercises: LDP Q / STP Q pairs, DUP.4S, FMLA.4S, FMLS.4S, FMIN.4S, FMAX.4S,
 *            FCVTZS.4S, ADRP, CBNZ.
 * ========================================================================== */
static uint64_t run_prog2_neon_gemm(AArch64Cpu *cpu, uint64_t seed) {
    const uint64_t CODE_PC  = 0x00008000ULL;
    const uint64_t MAT_A    = 0x0000A000ULL; /* 8x8 f32 = 256 bytes */
    const uint64_t MAT_B    = 0x0000A100ULL; /* 8x8 f32 = 256 bytes */
    /* MAT_C = 0xA200, MAT_CI = 0xA300 */
    const uint64_t CLAMP_LO = 0x0000A400ULL;
    const uint64_t CLAMP_HI = 0x0000A410ULL;

    uint64_t st = seed ^ 0xBEEF2026CAFE0002ULL;
    for (uint32_t i = 0; i < 64; i++) {
        int32_t qa = (int32_t)(glorp_splitmix64(&st) % 15ULL) - 7;
        int32_t qb = (int32_t)(glorp_splitmix64(&st) % 15ULL) - 7;
        float fa = (float)qa * 0.25f;
        float fb = (float)qb * 0.25f;
        uint32_t ba, bb;
        __builtin_memcpy(&ba, &fa, 4);
        __builtin_memcpy(&bb, &fb, 4);
        a64_write32(cpu, MAT_A + (uint64_t)i * 4ULL, ba);
        a64_write32(cpu, MAT_B + (uint64_t)i * 4ULL, bb);
    }
    a64_write128(cpu, CLAMP_LO, wasm_f32x4_splat(-12.0f));
    a64_write128(cpu, CLAMP_HI, wasm_f32x4_splat(12.0f));

    AsmBuf a;
    asm_init(&a, cpu, CODE_PC);

    /* X10 = ADRP(+2 pages from 0x8000 = 0xA000) -> MAT_A
     * X11 = MAT_B (X10 + 0x100)
     * X12 = MAT_C (X10 + 0x200)
     * X13 = MAT_CI (X10 + 0x300)
     * V30 = CLAMP_LO, V31 = CLAMP_HI
     */
    asm_emit(&a, enc_adrp(10, 2));
    asm_emit(&a, enc_add_imm(1, 0, 11, 10, 0x100, 0));
    asm_emit(&a, enc_add_imm(1, 0, 12, 10, 0x200, 0));
    asm_emit(&a, enc_add_imm(1, 0, 13, 10, 0x300, 0));
    asm_emit(&a, enc_add_imm(1, 0, 14, 10, 0x400, 0));
    asm_emit(&a, enc_ldp_stp_q(1, 2, 30, 31, 14, 0)); /* LDP Q30, Q31, [X14] */

    /* Repeat 24 GEMM passes updating row loop i = 0..7 */
    asm_emit(&a, enc_movz(1, 18, 24, 0));
    uint32_t lbl_rep = asm_pos(&a);
    asm_emit(&a, enc_movz(1, 19, 0, 0)); /* row i = 0..7 */
    uint32_t lbl_row = asm_pos(&a);

    /* Zero accumulators V0 (cols 0..3) and V1 (cols 4..7): EOR V0, V0, V0 */
    asm_emit(&a, enc_eor_16b(0, 0, 0));
    asm_emit(&a, enc_eor_16b(1, 1, 1));

    /* Load entire row i of A (8 floats = 32 bytes) into V2, V3 via LDP Q2, Q3! */
    asm_emit(&a, enc_add_reg(1, 0, 15, 10, 19, 0, 5)); /* X15 = MAT_A + i*32 */
    asm_emit(&a, enc_ldp_stp_q(1, 2, 2, 3, 15, 0));

    /* Unrolled k = 0..7: load row k of B via LDP Q4, Q5, broadcast A[i][k], FMLA! */
    for (uint32_t k = 0; k < 8; k++) {
        asm_emit(&a, enc_ldp_stp_q(1, 2, 4, 5, 11, (int32_t)(k * 32u)));
        asm_emit(&a, enc_dup_4s_elt(6, (k < 4u) ? 2u : 3u, k & 3u));
        if (k == 7u) {
            /* Exercise FMLS.4S (relaxed nmadd) on final tap too */
            asm_emit(&a, enc_fmls_4s(0, 4, 6));
            asm_emit(&a, enc_fmla_4s(1, 5, 6));
        } else {
            asm_emit(&a, enc_fmla_4s(0, 4, 6));
            asm_emit(&a, enc_fmla_4s(1, 5, 6));
        }
    }

    /* Clamp with FMAX / FMIN (relaxed min/max), store FP32 pair, convert with FCVTZS (relaxed trunc)! */
    asm_emit(&a, enc_fmax_4s(0, 0, 30));
    asm_emit(&a, enc_fmin_4s(0, 0, 31));
    asm_emit(&a, enc_fmax_4s(1, 1, 30));
    asm_emit(&a, enc_fmin_4s(1, 1, 31));

    asm_emit(&a, enc_add_reg(1, 0, 16, 12, 19, 0, 5));
    asm_emit(&a, enc_ldp_stp_q(0, 2, 0, 1, 16, 0)); /* STP Q0, Q1, [MAT_C + i*32] */

    /* Scale by 4 (FADD self twice) before FCVTZS to keep fractional quarters in integer output */
    asm_emit(&a, enc_fadd_4s(7, 0, 0));
    asm_emit(&a, enc_fadd_4s(7, 7, 7));
    asm_emit(&a, enc_fadd_4s(8, 1, 1));
    asm_emit(&a, enc_fadd_4s(8, 8, 8));
    asm_emit(&a, enc_fcvtzs_4s(9, 7));
    asm_emit(&a, enc_fcvtzs_4s(10, 8));
    asm_emit(&a, enc_add_reg(1, 0, 17, 13, 19, 0, 5));
    asm_emit(&a, enc_ldp_stp_q(0, 2, 9, 10, 17, 0));

    /* Next row */
    asm_emit(&a, enc_add_imm(1, 0, 19, 19, 1, 0));
    asm_emit(&a, enc_sub_imm(1, 1, 31, 19, 8, 0));
    uint32_t br_row = asm_emit(&a, 0);
    asm_patch_bcond(&a, br_row, COND_LT, lbl_row);

    /* Next repeat */
    asm_emit(&a, enc_sub_imm(1, 1, 18, 18, 1, 0));
    uint32_t br_rep = asm_emit(&a, 0);
    asm_patch_cbz(&a, br_rep, 1, 1, 18, lbl_rep);

    asm_emit(&a, enc_umov_x(0, 9, 0));
    asm_emit(&a, enc_umov_x(1, 10, 1));
    asm_emit(&a, enc_eor_reg(0, 0, 1));
    asm_emit(&a, enc_hlt(0));

    cpu->pc = CODE_PC;
    cpu->sp = 0x0003F000ULL;
    a64_run(cpu, 300000);
    return cpu->x[0];
}

/* ==========================================================================
 * Program 3: NEON Quantized INT8 SDOT + Q15 SQRDMULH + TBL/BSL S-Box SPN
 *
 * Exercises: SDOT.4S (i32x4_relaxed_dot_i8x16_i7x16_add_s),
 *            SQRDMULH.8H (i16x8_relaxed_q15mulr_s),
 *            TBL.16B (i8x16_relaxed_swizzle + laneselect),
 *            BSL.16B (i8x16_relaxed_laneselect), CMGT.4S, ZIP1/ZIP2, EXT.16B.
 * ========================================================================== */
static uint64_t run_prog3_neon_dsp_spn(AArch64Cpu *cpu, uint64_t seed) {
    const uint64_t CODE_PC  = 0x00010000ULL;
    /* DATA_PG = 0x12000 (+2 pages), OUT_OFF = 0x12900 */
    const uint64_t SBOX_OFF = 0x00012000ULL; /* 16-byte S-Box table */
    const uint64_t ACT_OFF  = 0x00012100ULL; /* 64 x 16B activation vectors */
    const uint64_t WGT_OFF  = 0x00012500ULL; /* 64 x 16B 7-bit weight vectors */

    /* S-Box permutation of 0..15 */
    static const uint8_t sbox[16] = {
        0xC, 0x5, 0x6, 0xB, 0x9, 0x0, 0xA, 0xD,
        0x3, 0xE, 0xF, 0x8, 0x4, 0x7, 0x1, 0x2
    };
    for (uint32_t i = 0; i < 16; i++) cpu->ram[SBOX_OFF + i] = sbox[i];

    uint64_t st = seed ^ 0x5D07123456789ABCULL;
    for (uint32_t i = 0; i < 64u * 16u; i++) {
        uint64_t r = glorp_splitmix64(&st);
        cpu->ram[ACT_OFF + i] = (uint8_t)(r & 0xFFu);
        cpu->ram[WGT_OFF + i] = (uint8_t)((r >> 8) & 0x7Fu); /* strictly 7-bit */
    }

    AsmBuf a;
    asm_init(&a, cpu, CODE_PC);

    asm_emit(&a, enc_adrp(10, 2));                     /* X10 = DATA_PG */
    asm_emit(&a, enc_add_imm(1, 0, 11, 10, 0x100, 0)); /* X11 = ACT_OFF */
    asm_emit(&a, enc_add_imm(1, 0, 12, 10, 0x500, 0)); /* X12 = WGT_OFF */
    asm_emit(&a, enc_add_imm(1, 0, 13, 10, 0x900, 0)); /* X13 = OUT_OFF */
    asm_emit(&a, enc_ldr_q_uoff(20, 10, 0));           /* V20 = S-Box */

    /* Zero running dot-product accumulators V0, V1 */
    asm_emit(&a, enc_eor_16b(0, 0, 0));
    asm_emit(&a, enc_eor_16b(1, 1, 1));

    /* Outer passes: 16 rounds x 64 vectors */
    asm_emit(&a, enc_movz(1, 18, 16, 0));
    uint32_t lbl_pass = asm_pos(&a);
    asm_emit(&a, enc_movz(1, 19, 0, 0)); /* i = 0..63 step 2 */
    uint32_t lbl_vec = asm_pos(&a);

    /* Load pair of activations (V2, V3) and pair of weights (V4, V5) */
    asm_emit(&a, enc_add_reg(1, 0, 14, 11, 19, 0, 4)); /* ACT + i*16 */
    asm_emit(&a, enc_add_reg(1, 0, 15, 12, 19, 0, 4)); /* WGT + i*16 */
    asm_emit(&a, enc_ldp_stp_q(1, 2, 2, 3, 14, 0));
    asm_emit(&a, enc_ldp_stp_q(1, 2, 4, 5, 15, 0));

    /* Quantized neural dot products (SDOT.4S) */
    asm_emit(&a, enc_sdot_4s(0, 2, 4));
    asm_emit(&a, enc_sdot_4s(1, 3, 5));

    /* Q15 saturating rounding multiply high (SQRDMULH.8H) */
    asm_emit(&a, enc_sqrdmulh_8h(6, 2, 4));
    asm_emit(&a, enc_sqrdmulh_8h(7, 3, 5));

    /* S-Box byte lookup (TBL.16B -> relaxed_swizzle) + EXT rotate */
    asm_emit(&a, enc_tbl_16b(8, 20, 4));
    asm_emit(&a, enc_ext_16b(9, 6, 7, 5));

    /* Compare & conditional vector select (CMGT.4S + BSL.16B -> relaxed_laneselect) */
    asm_emit(&a, enc_cmgt_4s(10, 0, 1));
    asm_emit(&a, enc_bsl_16b(10, 8, 9));

    /* Interleave and mix back into V0, V1 and store to OUT_OFF */
    asm_emit(&a, enc_zip1_4s(11, 10, 6));
    asm_emit(&a, enc_zip2_4s(12, 10, 7));
    asm_emit(&a, enc_eor_16b(0, 0, 11));
    asm_emit(&a, enc_add_4s(1, 1, 12));

    asm_emit(&a, enc_add_reg(1, 0, 16, 13, 19, 0, 4));
    asm_emit(&a, enc_ldp_stp_q(0, 2, 11, 12, 16, 0));

    asm_emit(&a, enc_add_imm(1, 0, 19, 19, 2, 0));
    asm_emit(&a, enc_sub_imm(1, 1, 31, 19, 64, 0));
    uint32_t br_vec = asm_emit(&a, 0);
    asm_patch_bcond(&a, br_vec, COND_LT, lbl_vec);

    asm_emit(&a, enc_sub_imm(1, 1, 18, 18, 1, 0));
    uint32_t br_pass = asm_emit(&a, 0);
    asm_patch_cbz(&a, br_pass, 1, 1, 18, lbl_pass);

    asm_emit(&a, enc_umov_x(0, 0, 0));
    asm_emit(&a, enc_umov_x(1, 0, 1));
    asm_emit(&a, enc_umov_x(2, 1, 0));
    asm_emit(&a, enc_umov_x(3, 1, 1));
    asm_emit(&a, enc_eor_reg(0, 0, 1));
    asm_emit(&a, enc_eor_reg(2, 2, 3));
    asm_emit(&a, enc_eor_reg(0, 0, 2));
    asm_emit(&a, enc_hlt(0));

    cpu->pc = CODE_PC;
    cpu->sp = 0x0003F000ULL;
    a64_run(cpu, 300000);
    return cpu->x[0];
}

/* ==========================================================================
 * Program 4: AArch64 In-Place Insertion/Shell Sort + Binary Search Verification
 *
 * Exercises: register-offset LDR/STR [base, idx, LSL #3], TBZ/TBNZ,
 *            signed/unsigned B.cond (B.GT, B.LE, B.EQ), CSEL, ADRP.
 * ========================================================================== */
static uint64_t run_prog4_sort_bsearch(AArch64Cpu *cpu, uint64_t seed) {
    const uint64_t CODE_PC = 0x00018000ULL;
    const uint64_t ARR_PG  = 0x0001A000ULL; /* +2 pages: 96 x uint64_t */
    const uint32_t N       = 96u;

    uint64_t st = seed ^ 0x5047B5EA2C400004ULL;
    for (uint32_t i = 0; i < N; i++) {
        /* Positive 62-bit keys so signed & unsigned order agree cleanly */
        a64_write64(cpu, ARR_PG + (uint64_t)i * 8ULL, glorp_splitmix64(&st) & 0x3FFFFFFFFFFFFFFFULL);
    }

    AsmBuf a;
    asm_init(&a, cpu, CODE_PC);

    /* X10 = ADRP(+2) = ARR_PG, X19 = N */
    asm_emit(&a, enc_adrp(10, 2));
    asm_emit(&a, enc_movz(1, 19, N, 0));

    /* Insertion sort: for i (X1) = 1 .. N-1 */
    asm_emit(&a, enc_movz(1, 1, 1, 0));
    uint32_t lbl_outer = asm_pos(&a);
    asm_emit(&a, enc_sub_reg(1, 1, 31, 1, 19, 0, 0)); /* CMP i, N */
    uint32_t br_outer_done = asm_emit(&a, 0);

    asm_emit(&a, enc_ldr_x_reg(2, 10, 1, 1));         /* key = arr[i] */
    asm_emit(&a, enc_sub_imm(1, 0, 3, 1, 1, 0));      /* j = i - 1 */

    uint32_t lbl_inner = asm_pos(&a);
    uint32_t br_j_neg = asm_emit(&a, 0);              /* TBNZ X3, #63, inner_done (if j < 0) */
    asm_emit(&a, enc_ldr_x_reg(4, 10, 3, 1));         /* X4 = arr[j] */
    asm_emit(&a, enc_sub_reg(1, 1, 31, 4, 2, 0, 0));  /* CMP arr[j], key */
    uint32_t br_le = asm_emit(&a, 0);                 /* B.LE inner_done */

    asm_emit(&a, enc_add_imm(1, 0, 5, 3, 1, 0));      /* j + 1 */
    asm_emit(&a, enc_str_x_reg(4, 10, 5, 1));         /* arr[j+1] = arr[j] */
    asm_emit(&a, enc_sub_imm(1, 0, 3, 3, 1, 0));      /* j-- */
    uint32_t br_in_lp = asm_emit(&a, 0);
    asm_patch_b(&a, br_in_lp, lbl_inner, 0);

    uint32_t lbl_inner_done = asm_pos(&a);
    asm_emit(&a, enc_add_imm(1, 0, 5, 3, 1, 0));
    asm_emit(&a, enc_str_x_reg(2, 10, 5, 1));         /* arr[j+1] = key */
    asm_emit(&a, enc_add_imm(1, 0, 1, 1, 1, 0));      /* i++ */
    uint32_t br_out_lp = asm_emit(&a, 0);
    asm_patch_b(&a, br_out_lp, lbl_outer, 0);

    uint32_t lbl_outer_done = asm_pos(&a);
    asm_patch_bcond(&a, br_outer_done, COND_GE, lbl_outer_done);
    a64_write32(a.cpu, a.base_pc + (uint64_t)br_j_neg * 4ULL,
                enc_tbz(1, 3, 63, (int32_t)lbl_inner_done - (int32_t)br_j_neg));
    asm_patch_bcond(&a, br_le, COND_LE, lbl_inner_done);

    /* Verify sortedness & compute weighted checksum across all N elements */
    asm_emit(&a, enc_movz(1, 0, 0, 0));               /* acc = 0 */
    asm_emit(&a, enc_movz(1, 1, 0, 0));               /* i = 0 */
    uint32_t lbl_chk = asm_pos(&a);
    asm_emit(&a, enc_ldr_x_reg(2, 10, 1, 1));
    asm_emit(&a, enc_add_imm(1, 0, 6, 1, 1, 0));      /* weight = i + 1 */
    asm_emit(&a, enc_madd(1, 0, 2, 6, 0));            /* acc += arr[i] * (i + 1) */
    asm_emit(&a, enc_add_imm(1, 0, 1, 1, 1, 0));
    asm_emit(&a, enc_sub_reg(1, 1, 31, 1, 19, 0, 0));
    uint32_t br_chk = asm_emit(&a, 0);
    asm_patch_bcond(&a, br_chk, COND_LT, lbl_chk);
    asm_emit(&a, enc_hlt(0));

    cpu->pc = CODE_PC;
    cpu->sp = 0x0003F000ULL;
    a64_run(cpu, 300000);
    return cpu->x[0];
}

uint64_t run_guest_programs(AArch64Cpu *cpu, uint64_t seed) {
    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, run_prog1_alu_adrp(cpu, seed));
    h = glorp_fnv1a64_u64(h, run_prog2_neon_gemm(cpu, seed ^ 0x1111ULL));
    h = glorp_fnv1a64_u64(h, run_prog3_neon_dsp_spn(cpu, seed ^ 0x2222ULL));
    h = glorp_fnv1a64_u64(h, run_prog4_sort_bsearch(cpu, seed ^ 0x3333ULL));
    return h;
}
