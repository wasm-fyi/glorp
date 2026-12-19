#pragma once

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

enum : uint8_t {
    DEST_X = 8,
    DEST_Y = 4,
    DEST_Z = 2,
    DEST_W = 1,
    DEST_XYZ = 14,
    DEST_XYZW = 15
};

enum : uint8_t {
    BC_X = 0,
    BC_Y = 1,
    BC_Z = 2,
    BC_W = 3
};

enum UpperOp : uint8_t {
    UP_NOP = 0,
    UP_ADD,
    UP_ADDbc,
    UP_ADDi,
    UP_ADDq,
    UP_SUB,
    UP_SUBbc,
    UP_MUL,
    UP_MULbc,
    UP_MULi,
    UP_MULq,
    UP_MADD,
    UP_MADDbc,
    UP_MSUB,
    UP_MSUBbc,
    UP_ADDA,
    UP_ADDAbc,
    UP_MULA,
    UP_MULAbc,
    UP_MADDA,
    UP_MADDAbc,
    UP_MSUBAbc,
    UP_MAX,
    UP_MINI,
    UP_OPMULA,
    UP_OPMSUB,
    UP_FTOI0,
    UP_FTOI4,
    UP_ITOF0,
    UP_ITOF4,
    UP_CLIP
};

enum LowerOp : uint8_t {
    LO_NOP = 0,
    LO_LOI,
    LO_LQ,
    LO_SQ,
    LO_LQI,
    LO_SQI,
    LO_LQD,
    LO_SQD,
    LO_IADD,
    LO_IADDI,
    LO_ISUB,
    LO_IAND,
    LO_IOR,
    LO_MOVE,
    LO_MR32,
    LO_MFIR,
    LO_MTIR,
    LO_DIV,
    LO_SQRT,
    LO_RSQRT,
    LO_B,
    LO_BAL,
    LO_JR,
    LO_JALR,
    LO_IBEQ,
    LO_IBNE,
    LO_IBLTZ,
    LO_IBGTZ,
    LO_FCAND,
    LO_FCEQ,
    LO_FCGET,
    LO_HALT
};

/*
 * 64-bit VLIW encoding:
 *   Upper (32b): [31:26] op (6b) | [25:22] dest (4b) | [21:20] bc (2b) | [19:15] fd (5b) | [14:10] fs (5b) | [9:5] ft (5b) | [4:0] rsv
 *   Lower (32b): [31:26] op (6b) | [25:21] dest/id (5b) | [20:16] is (5b) | [15:11] it (5b) | [10:0] imm11 (signed)
 *   (For LO_LOI: lower 32 bits are raw IEEE-754 float32? No, LOI sets I directly from a side immediate or [25:0] scaled;
 *    instead we store LOI payload in aux_imm[pc] when op == LO_LOI, matching how VU0 decodes 32-bit LOI lower word!)
 */
static constexpr uint32_t enc_upper(uint8_t op, uint8_t dest, uint8_t bc, uint8_t fd, uint8_t fs, uint8_t ft) {
    return ((uint32_t)(op & 63) << 26) |
           ((uint32_t)(dest & 15) << 22) |
           ((uint32_t)(bc & 3) << 20) |
           ((uint32_t)(fd & 31) << 15) |
           ((uint32_t)(fs & 31) << 10) |
           ((uint32_t)(ft & 31) << 5);
}

static constexpr uint32_t enc_lower(uint8_t op, uint8_t id, uint8_t is, uint8_t it, int16_t imm11) {
    return ((uint32_t)(op & 63) << 26) |
           ((uint32_t)(id & 31) << 21) |
           ((uint32_t)(is & 31) << 16) |
           ((uint32_t)(it & 31) << 11) |
           ((uint32_t)(imm11 & 0x7FF));
}

struct VU0State {
    alignas(16) v128_t vf[32];
    alignas(16) v128_t acc;
    uint16_t vi[16];

    float q_reg;
    float i_reg;
    uint32_t r_lfsr;
    uint32_t mac_flags;
    uint32_t status_flags;
    uint32_t clip_flags;

    uint16_t pc;
    bool halted;
    bool branch_pending;
    uint16_t branch_target;

    alignas(16) uint8_t vu_mem[16384]; /* 1024 quadwords */
    uint32_t upper_prog[512];
    uint32_t lower_prog[512];
    float loi_imm[512];

    /* Telemetry */
    uint64_t cycles;
    uint64_t upper_ops;
    uint64_t lower_ops;
    uint64_t fmac_ops;
    uint64_t clip_ops;
    uint64_t branches_taken;
    uint64_t mem_qwords_rw;
};

void vu0_reset(VU0State *vu);
void vu0_exec_upper(VU0State *vu, uint32_t inst, const v128_t *vf_snap, v128_t acc_snap, float q_snap, float i_snap);
void vu0_exec_lower(VU0State *vu, uint32_t inst, uint32_t pc_cur, const v128_t *vf_snap, const uint16_t *vi_snap);
void vu0_load_vertex_program(VU0State *vu);
void vu0_load_particle_program(VU0State *vu);
uint64_t vu0_run(VU0State *vu, uint32_t max_cycles);
