#pragma once

#include "cpu.hpp"

namespace x64 {

enum InsnGroup : uint8_t {
    GRP_INVALID = 0,
    GRP_ALU_RM_R,     // op r/m, r (01/09/11/19/21/29/31/39)
    GRP_ALU_R_RM,     // op r, r/m (03/0B/13/1B/23/2B/33/3B)
    GRP_ALU_RM_IMM,   // 81/83 /subop r/m, imm
    GRP_TEST_RM_R,    // 85 r/m, r
    GRP_MOV_RM_R,     // 89 / 88
    GRP_MOV_R_RM,     // 8B / 8A
    GRP_MOV_R_IMM,    // B8+rd
    GRP_MOV_RM_IMM,   // C7 /0
    GRP_MOVZX,        // 0F B6 / B7
    GRP_MOVSX,        // 0F BE / BF
    GRP_MOVSXD,       // 63
    GRP_LEA,          // 8D
    GRP_CMOVCC,       // 0F 40..4F
    GRP_SETCC,        // 0F 90..9F
    GRP_SHIFT,        // C1 / D1 / D3
    GRP_MULDIV,       // F7 (/2 NOT, /3 NEG, /4 MUL, /5 IMUL, /6 DIV, /7 IDIV), 0F AF, 69/6B
    GRP_BITOP,        // 0F BC BSF, 0F BD BSR, 0F C8..CF BSWAP
    GRP_STACK,        // 50..57 PUSH, 58..5F POP
    GRP_BRANCH,       // 70..7F, 0F 80..8F, E8 CALL, E9/EB JMP, C3 RET, FF (/0 INC, /1 DEC, /2 CALL, /4 JMP)
    GRP_STRING,       // A4/A5 MOVS, AA/AB STOS (with REP)
    GRP_MISC          // 90 NOP, 99 CQO/CDQ, F4 HLT, 0F 1F NOP
};

struct DecodedInsn {
    InsnGroup group;
    uint8_t   op;          // primary opcode or sub-operation code
    uint8_t   subop;       // ModR/M reg field (group extension) or condition code
    uint8_t   len;         // total decoded instruction length in bytes
    uint8_t   op_size;     // 1, 2, 4, or 8 bytes
    uint8_t   reg;         // decoded reg operand (0..15)
    uint8_t   rm;          // decoded rm register if !is_mem (0..15)
    bool      is_mem;      // true if ModR/M refers to memory
    bool      has_rep;     // 0xF3 REP prefix
    bool      is_rip_rel;  // RIP-relative addressing used
    bool      has_sib;     // SIB scaled addressing used
    uint8_t   sib_scale;   // 1, 2, 4, or 8
    int8_t    base_reg;    // -1 if no base register
    int8_t    index_reg;   // -1 if no index register
    int32_t   disp;        // signed displacement
    int64_t   imm;         // signed/64-bit immediate
};

bool decode_insn(Cpu& cpu, uint64_t rip, DecodedInsn& out);
uint64_t compute_ea(Cpu& cpu, const DecodedInsn& insn, uint64_t next_rip);

} // namespace x64
