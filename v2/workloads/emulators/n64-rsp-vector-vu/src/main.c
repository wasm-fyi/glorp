#include "rsp.h"
#include "glorp_shim.h"
#include "xxhash.h"

static rsp_state_t g_rsp;

/* Instruction encoders for RSP IMEM */
static inline uint32_t enc_rtype(uint32_t rs, uint32_t rt, uint32_t rd, uint32_t sh, uint32_t fn) {
    return (rs << 21) | (rt << 16) | (rd << 11) | (sh << 6) | fn;
}
static inline uint32_t enc_itype(uint32_t op, uint32_t rs, uint32_t rt, int16_t imm) {
    return (op << 26) | (rs << 21) | (rt << 16) | ((uint16_t)imm);
}
static inline uint32_t enc_vu(uint32_t e, uint32_t vt, uint32_t vs, uint32_t vd, uint32_t fn) {
    return (0x12u << 26) | (1u << 25) | (e << 21) | (vt << 16) | (vs << 11) | (vd << 6) | fn;
}
static inline uint32_t enc_vmem(uint32_t op, uint32_t base, uint32_t vt, uint32_t sub, uint32_t e, int32_t off) {
    return (op << 26) | (base << 21) | (vt << 16) | (sub << 11) | (e << 7) | ((uint32_t)off & 0x7Fu);
}

static void imem_emit(rsp_state_t *r, uint32_t *pc, uint32_t w) {
    uint32_t a = *pc & 0xFFCu;
    r->imem[a]     = (uint8_t)(w >> 24);
    r->imem[a + 1] = (uint8_t)((w >> 16) & 0xFFu);
    r->imem[a + 2] = (uint8_t)((w >> 8) & 0xFFu);
    r->imem[a + 3] = (uint8_t)(w & 0xFFu);
    *pc += 4u;
}

static uint64_t verify_kat(void) {
    rsp_reset(&g_rsp);

    /* 1) Test clamped 16-bit MAC (VMULF + VMACF) saturation */
    for (int i = 0; i < 8; i++) {
        g_rsp.vpr[1].s16[i] = (int16_t)(20000 + i * 1000);
        g_rsp.vpr[2].s16[i] = 24000;
    }
    rsp_vu_exec(&g_rsp, enc_vu(0, 2, 1, 3, 0x00)); /* VMULF v3, v1, v2 */
    rsp_vu_exec(&g_rsp, enc_vu(0, 2, 1, 4, 0x08)); /* VMACF v4, v1, v2 -> saturates positive lanes to 32767 */
    if (g_rsp.vpr[4].s16[7] != 32767) return 0xDEAD0001ULL;

    /* 2) Test 32-bit reciprocal VRCPH + VRCPL */
    g_rsp.vpr[5].s16[0] = 0x0002;
    g_rsp.vpr[5].s16[1] = 0x0000; /* 0x00020000 = 131072 -> reciprocal ~ 0x00004000 */
    rsp_vu_exec(&g_rsp, enc_vu(0, 5, 0, 6, 0x32)); /* VRCPH v6[0], v5[0] */
    rsp_vu_exec(&g_rsp, enc_vu(1, 5, 1, 6, 0x31)); /* VRCPL v6[1], v5[1] */
    rsp_vu_exec(&g_rsp, enc_vu(0, 5, 0, 6, 0x32)); /* VRCPH reads previous hi */
    if (g_rsp.vpr[6].u16[1] == 0) return 0xDEAD0002ULL;

    /* 3) Test LTV / STV 8x8 matrix transpose round-trip in DMEM */
    for (uint32_t row = 0; row < 8; row++) {
        for (uint32_t col = 0; col < 8; col++) {
            rsp_dmem_w16(&g_rsp, 0x100u + (row * 8u + col) * 2u, (uint16_t)(row * 100u + col + 1u));
        }
    }
    g_rsp.gpr[1] = 0x100u;
    g_rsp.gpr[2] = 0x200u;
    for (uint32_t r = 0; r < 8; r++) {
        rsp_lwc2(&g_rsp, enc_vmem(0x32, 1, 8, 0x0B, r * 2u, (int32_t)r)); /* LTV */
    }
    for (uint32_t c = 0; c < 8; c++) {
        rsp_swc2(&g_rsp, enc_vmem(0x3A, 2, 8 + c, 0x04, 0, (int32_t)c)); /* SQV */
    }
    /* Verify DMEM[0x200..] is transposed (row,col) -> (col,row) */
    if (rsp_dmem_r16(&g_rsp, 0x200u + (2u * 8u + 5u) * 2u) != (uint16_t)(5u * 100u + 2u + 1u)) {
        return 0xDEAD0003ULL;
    }

    return 0;
}

/*
 * Microcode Kernel:
 * 1) Loads 4x4 16.16 fixed-point projection matrix into v0..v7 (hi/lo halves)
 * 2) Loops over 64 vertices in DMEM[0x000..0x3FF], performs 32-bit fixed-point MAC
 *    using VMUDL/VMADM/VMADN/VMADH + VRCPH/VRCPL perspective divide, stores to DMEM[0x400..0x7FF]
 * 3) Runs an 8x8 LTV/STV transpose + VMACF audio filter pass in DMEM[0x800..0xBFF]
 */
static void load_rsp_microcode(rsp_state_t *r) {
    rsp_reset(r);

    /* Populate 4x4 fixed-point matrix at DMEM[0xC00..0xC3F] (hi/lo 16-bit halves) */
    for (int row = 0; row < 4; row++) {
        for (int col = 0; col < 4; col++) {
            int32_t val = (row == col) ? 0x00014000 : ((row + col) * 0x00001234 - 0x00002000);
            rsp_dmem_w16(r, 0xC00u + (uint32_t)(row * 4 + col) * 2u, (uint16_t)(val >> 16));
            rsp_dmem_w16(r, 0xC20u + (uint32_t)(row * 4 + col) * 2u, (uint16_t)(val & 0xFFFF));
        }
    }

    /* Populate 64 input vertices (x,y,z,w in 16.16 fixed-point) at DMEM[0x000..0x3FF] */
    uint32_t rng = 0x9E3779B9u;
    for (uint32_t v = 0; v < 64; v++) {
        for (int c = 0; c < 4; c++) {
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;
            int32_t coord = (c == 3) ? (0x00010000 + (int32_t)(rng & 0xFFFFu))
                                     : (int32_t)(int16_t)(rng >> 16) * 256;
            rsp_dmem_w16(r, v * 16u + (uint32_t)c * 2u, (uint16_t)(coord >> 16));
            rsp_dmem_w16(r, v * 16u + (uint32_t)c * 2u + 8u, (uint16_t)(coord & 0xFFFF));
        }
    }

    /* Populate 8x8 matrix + audio filter taps at DMEM[0x800..0x8FF] */
    for (uint32_t i = 0; i < 64; i++) {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        rsp_dmem_w16(r, 0x800u + i * 2u, (uint16_t)(rng >> 16));
    }

    uint32_t pc = 0;
    /* r1 = 0xC00 (matrix), load v0 (row0_hi..row3_hi) & v1 (lo) */
    imem_emit(r, &pc, enc_itype(0x09, 0, 1, 0x0C00)); /* ADDIU r1, r0, 0xC00 */
    imem_emit(r, &pc, enc_vmem(0x32, 1, 0, 0x04, 0, 0)); /* LQV v0, 0(r1) */
    imem_emit(r, &pc, enc_vmem(0x32, 1, 1, 0x04, 0, 1)); /* LQV v1, 16(r1) */
    imem_emit(r, &pc, enc_vmem(0x32, 1, 2, 0x04, 0, 2)); /* LQV v2, 32(r1) */
    imem_emit(r, &pc, enc_vmem(0x32, 1, 3, 0x04, 0, 3)); /* LQV v3, 48(r1) */

    /* Loop 64 vertices: r2=in(0), r3=out(0x400), r4=count(64) */
    imem_emit(r, &pc, enc_itype(0x09, 0, 2, 0x0000));
    imem_emit(r, &pc, enc_itype(0x09, 0, 3, 0x0400));
    imem_emit(r, &pc, enc_itype(0x09, 0, 4, 64));

    uint32_t loop_pc = pc;
    imem_emit(r, &pc, enc_vmem(0x32, 2, 4, 0x04, 0, 0)); /* LQV v4, 0(r2) */
    /* 32-bit partial-product matrix transform step + clamped MAC */
    imem_emit(r, &pc, enc_vu(8, 4, 2, 5, 0x04));  /* VMUDL v5, v2, v4[0] */
    imem_emit(r, &pc, enc_vu(9, 4, 0, 5, 0x0D));  /* VMADM v5, v0, v4[1] */
    imem_emit(r, &pc, enc_vu(10, 4, 2, 5, 0x0E)); /* VMADN v5, v2, v4[2] */
    imem_emit(r, &pc, enc_vu(11, 4, 0, 5, 0x0F)); /* VMADH v5, v0, v4[3] */
    imem_emit(r, &pc, enc_vu(0, 1, 5, 6, 0x08));  /* VMACF v6, v5, v1 */
    imem_emit(r, &pc, enc_vu(0, 4, 6, 7, 0x25));  /* VCH v7, v6, v4 */
    imem_emit(r, &pc, enc_vu(0, 4, 7, 7, 0x24));  /* VCL v7, v7, v4 */
    imem_emit(r, &pc, enc_vu(0, 3, 7, 7, 0x10));  /* VADD v7, v7, v3 */
    /* Compute reciprocal of lane 3 and store in lane 7 of v7 */
    imem_emit(r, &pc, enc_vu(3, 4, 7, 7, 0x32));  /* VRCPH v7[7], v4[3] */
    imem_emit(r, &pc, enc_vu(7, 4, 7, 7, 0x31));  /* VRCPL v7[7], v4[7] */
    imem_emit(r, &pc, enc_vu(3, 4, 7, 7, 0x32));  /* VRCPH */
    imem_emit(r, &pc, enc_vmem(0x3A, 3, 7, 0x04, 0, 0)); /* SQV v7, 0(r3) */

    imem_emit(r, &pc, enc_itype(0x09, 2, 2, 16)); /* ADDIU r2, r2, 16 */
    imem_emit(r, &pc, enc_itype(0x09, 3, 3, 16)); /* ADDIU r3, r3, 16 */
    imem_emit(r, &pc, enc_itype(0x09, 4, 4, -1)); /* ADDIU r4, r4, -1 */
    int32_t rel = (int32_t)((loop_pc - (pc + 4u)) >> 2);
    imem_emit(r, &pc, enc_itype(0x05, 4, 0, (int16_t)rel)); /* BNE r4, r0, loop */
    imem_emit(r, &pc, 0); /* delay slot NOP */

    /* 8x8 LTV/STV transpose pass from DMEM[0x800] -> DMEM[0x900] with VABS+VMULF */
    imem_emit(r, &pc, enc_itype(0x09, 0, 5, 0x0800));
    imem_emit(r, &pc, enc_itype(0x09, 0, 6, 0x0900));
    for (uint32_t k = 0; k < 8; k++) {
        imem_emit(r, &pc, enc_vmem(0x32, 5, 16, 0x0B, k * 2u, (int32_t)k)); /* LTV v16..v23 */
    }
    for (uint32_t k = 0; k < 8; k++) {
        imem_emit(r, &pc, enc_vu(0, 16 + k, 16 + k, 16 + k, 0x13)); /* VABS */
        imem_emit(r, &pc, enc_vu(0, 0, 16 + k, 16 + k, 0x00));      /* VMULF */
    }
    for (uint32_t k = 0; k < 8; k++) {
        imem_emit(r, &pc, enc_vmem(0x3A, 6, 16, 0x0B, k * 2u, (int32_t)k)); /* STV v16..v23 */
    }

    imem_emit(r, &pc, enc_rtype(0, 0, 0, 0, 0x0D)); /* BREAK */
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t err = verify_kat();
    if (err != 0) return err;

    load_rsp_microcode(&g_rsp);
    rsp_run(&g_rsp, 10000);
    if (!g_rsp.halted) return 0xDEAD0010ULL;

    uint64_t h = XXH64(g_rsp.dmem, RSP_DMEM_SIZE, 0x9E3779B97F4A7C15ULL);
    h = XXH64(g_rsp.vpr, sizeof(g_rsp.vpr), h);
    h = XXH64(g_rsp.acc_hi, sizeof(g_rsp.acc_hi), h);
    h = XXH64(g_rsp.acc_md, sizeof(g_rsp.acc_md), h);
    h = XXH64(g_rsp.acc_lo, sizeof(g_rsp.acc_lo), h);
    h ^= (g_rsp.su_cycles * 1099511628211ULL) ^ g_rsp.vu_ops ^ g_rsp.vmem_ops;
    return h;
}
