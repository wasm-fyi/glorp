#include "decoder.hpp"
#include "mmu.hpp"
#include <string.h>

namespace x64 {

static inline bool fetch8(Cpu& cpu, uint64_t& cur, uint8_t& out) {
    if (!vmem_read8(cpu, cur, out, ACCESS_EXEC)) return false;
    cur += 1;
    return true;
}

static inline bool fetch32s(Cpu& cpu, uint64_t& cur, int32_t& out) {
    uint8_t b[4];
    for (int i = 0; i < 4; i++) {
        if (!fetch8(cpu, cur, b[i])) return false;
    }
    memcpy(&out, b, 4);
    return true;
}

static inline bool fetch64(Cpu& cpu, uint64_t& cur, int64_t& out) {
    uint8_t b[8];
    for (int i = 0; i < 8; i++) {
        if (!fetch8(cpu, cur, b[i])) return false;
    }
    memcpy(&out, b, 8);
    return true;
}

static bool decode_modrm(
    Cpu& cpu, uint64_t& cur,
    bool rex_r, bool rex_x, bool rex_b,
    DecodedInsn& out
) {
    uint8_t modrm = 0;
    if (!fetch8(cpu, cur, modrm)) return false;

    uint8_t mod = (modrm >> 6) & 3u;
    uint8_t reg_raw = (modrm >> 3) & 7u;
    uint8_t rm_raw = modrm & 7u;

    out.reg = (uint8_t)((rex_r ? 8u : 0u) | reg_raw);
    out.subop = reg_raw;

    if (mod == 3u) {
        out.is_mem = false;
        out.rm = (uint8_t)((rex_b ? 8u : 0u) | rm_raw);
        return true;
    }

    out.is_mem = true;
    out.base_reg = -1;
    out.index_reg = -1;
    out.sib_scale = 1;
    out.disp = 0;

    if (rm_raw == 4u) {
        // SIB byte follows
        uint8_t sib = 0;
        if (!fetch8(cpu, cur, sib)) return false;
        out.has_sib = true;
        out.sib_scale = (uint8_t)(1u << ((sib >> 6) & 3u));
        uint8_t idx = (uint8_t)((rex_x ? 8u : 0u) | ((sib >> 3) & 7u));
        uint8_t base_raw = sib & 7u;
        out.index_reg = (idx == 4u) ? -1 : (int8_t)idx;
        if (mod == 0u && base_raw == 5u) {
            out.base_reg = -1;
            if (!fetch32s(cpu, cur, out.disp)) return false;
            return true;
        }
        out.base_reg = (int8_t)((rex_b ? 8u : 0u) | base_raw);
    } else if (mod == 0u && rm_raw == 5u) {
        // 64-bit RIP-relative addressing: [RIP + disp32]
        out.is_rip_rel = true;
        if (!fetch32s(cpu, cur, out.disp)) return false;
        return true;
    } else {
        out.base_reg = (int8_t)((rex_b ? 8u : 0u) | rm_raw);
    }

    if (mod == 1u) {
        uint8_t d8 = 0;
        if (!fetch8(cpu, cur, d8)) return false;
        out.disp = (int32_t)(int8_t)d8;
    } else if (mod == 2u) {
        if (!fetch32s(cpu, cur, out.disp)) return false;
    }
    return true;
}

uint64_t compute_ea(Cpu& cpu, const DecodedInsn& insn, uint64_t next_rip) {
    if (insn.is_rip_rel) {
        cpu.rip_rel_eas++;
        return next_rip + (uint64_t)(int64_t)insn.disp;
    }
    if (insn.has_sib) {
        cpu.sib_eas++;
    }
    uint64_t ea = (uint64_t)(int64_t)insn.disp;
    if (insn.base_reg >= 0) {
        ea += cpu.gpr[(uint8_t)insn.base_reg];
    }
    if (insn.index_reg >= 0) {
        ea += cpu.gpr[(uint8_t)insn.index_reg] * (uint64_t)insn.sib_scale;
    }
    return ea;
}

bool decode_insn(Cpu& cpu, uint64_t rip, DecodedInsn& out) {
    memset(&out, 0, sizeof(DecodedInsn));
    out.base_reg = -1;
    out.index_reg = -1;

    uint64_t cur = rip;
    bool prefix_66 = false;
    bool rex_w = false, rex_r = false, rex_x = false, rex_b = false;

    uint8_t b = 0;
    // Decode legacy prefixes + REX prefix (0x40..0x4F)
    for (int p = 0; p < 8; p++) {
        if (!fetch8(cpu, cur, b)) return false;
        if (b == 0x66u) {
            prefix_66 = true;
        } else if (b == 0xF3u) {
            out.has_rep = true;
        } else if (b == 0xF2u) {
            // REPNE ignored for scalar integer subset
        } else if ((b & 0xF0u) == 0x40u) {
            rex_w = (b & 0x08u) != 0;
            rex_r = (b & 0x04u) != 0;
            rex_x = (b & 0x02u) != 0;
            rex_b = (b & 0x01u) != 0;
            if (!fetch8(cpu, cur, b)) return false;
            break;
        } else {
            break;
        }
    }

    out.op_size = rex_w ? 8u : (prefix_66 ? 2u : 4u);

    // Two-byte 0x0F opcode map
    if (b == 0x0Fu) {
        uint8_t b2 = 0;
        if (!fetch8(cpu, cur, b2)) return false;

        if ((b2 & 0xF0u) == 0x40u) {
            // 0F 40..4F: CMOVcc r, r/m
            out.group = GRP_CMOVCC;
            out.op = b2 & 0x0Fu;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
        } else if ((b2 & 0xF0u) == 0x80u) {
            // 0F 80..8F: Jcc rel32
            out.group = GRP_BRANCH;
            out.op = 0x80u;
            out.subop = b2 & 0x0Fu;
            int32_t rel = 0;
            if (!fetch32s(cpu, cur, rel)) return false;
            out.imm = (int64_t)rel;
        } else if ((b2 & 0xF0u) == 0x90u) {
            // 0F 90..9F: SETcc r/m8
            out.group = GRP_SETCC;
            out.op = b2 & 0x0Fu;
            out.op_size = 1u;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
        } else if (b2 == 0xAFu) {
            // 0F AF: IMUL r, r/m
            out.group = GRP_MULDIV;
            out.op = 0xAFu;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
        } else if (b2 == 0xB6u || b2 == 0xB7u) {
            // 0F B6/B7: MOVZX r, r/m8 or r/m16
            out.group = GRP_MOVZX;
            out.op = (b2 == 0xB6u) ? 1u : 2u;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
        } else if (b2 == 0xBEu || b2 == 0xBFu) {
            // 0F BE/BF: MOVSX r, r/m8 or r/m16
            out.group = GRP_MOVSX;
            out.op = (b2 == 0xBEu) ? 1u : 2u;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
        } else if (b2 == 0xBCu || b2 == 0xBDu) {
            // 0F BC BSF / 0F BD BSR
            out.group = GRP_BITOP;
            out.op = b2;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
        } else if (b2 >= 0xC8u && b2 <= 0xCFu) {
            // 0F C8..CF: BSWAP r32/r64
            out.group = GRP_BITOP;
            out.op = 0xC8u;
            out.reg = (uint8_t)((rex_b ? 8u : 0u) | (b2 & 7u));
        } else if (b2 == 0x1Fu) {
            // 0F 1F: Multi-byte NOP
            out.group = GRP_MISC;
            out.op = 0x90u;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
        } else {
            out.group = GRP_INVALID;
            return false;
        }
        out.len = (uint8_t)(cur - rip);
        return true;
    }

    // One-byte opcode map
    switch (b) {
        // ALU r/m, r (ADD, OR, ADC, SBB, AND, SUB, XOR, CMP)
        case 0x01u: case 0x09u: case 0x11u: case 0x19u:
        case 0x21u: case 0x29u: case 0x31u: case 0x39u:
            out.group = GRP_ALU_RM_R;
            out.op = (b >> 3) & 7u;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
            break;

        // ALU r, r/m
        case 0x03u: case 0x0Bu: case 0x13u: case 0x1Bu:
        case 0x23u: case 0x2Bu: case 0x33u: case 0x3Bu:
            out.group = GRP_ALU_R_RM;
            out.op = (b >> 3) & 7u;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
            break;

        // PUSH r64 (50..57) / POP r64 (58..5F)
        case 0x50u: case 0x51u: case 0x52u: case 0x53u:
        case 0x54u: case 0x55u: case 0x56u: case 0x57u:
            out.group = GRP_STACK;
            out.op = 0u; // PUSH
            out.reg = (uint8_t)((rex_b ? 8u : 0u) | (b & 7u));
            out.op_size = 8u;
            break;
        case 0x58u: case 0x59u: case 0x5Au: case 0x5Bu:
        case 0x5Cu: case 0x5Du: case 0x5Eu: case 0x5Fu:
            out.group = GRP_STACK;
            out.op = 1u; // POP
            out.reg = (uint8_t)((rex_b ? 8u : 0u) | (b & 7u));
            out.op_size = 8u;
            break;

        // MOVSXD r64, r/m32
        case 0x63u:
            out.group = GRP_MOVSXD;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
            break;

        // IMUL r, r/m, imm32 (0x69) / imm8 (0x6B)
        case 0x69u:
        case 0x6Bu: {
            out.group = GRP_MULDIV;
            out.op = b;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
            if (b == 0x69u) {
                int32_t imm32 = 0;
                if (!fetch32s(cpu, cur, imm32)) return false;
                out.imm = (int64_t)imm32;
            } else {
                uint8_t imm8 = 0;
                if (!fetch8(cpu, cur, imm8)) return false;
                out.imm = (int64_t)(int8_t)imm8;
            }
            break;
        }

        // Jcc rel8 (70..7F)
        case 0x70u: case 0x71u: case 0x72u: case 0x73u:
        case 0x74u: case 0x75u: case 0x76u: case 0x77u:
        case 0x78u: case 0x79u: case 0x7Au: case 0x7Bu:
        case 0x7Cu: case 0x7Du: case 0x7Eu: case 0x7Fu: {
            out.group = GRP_BRANCH;
            out.op = 0x70u;
            out.subop = b & 0x0Fu;
            uint8_t rel8 = 0;
            if (!fetch8(cpu, cur, rel8)) return false;
            out.imm = (int64_t)(int8_t)rel8;
            break;
        }

        // Group 1 ALU r/m, imm32 (0x81) / imm8 (0x83)
        case 0x81u:
        case 0x83u: {
            out.group = GRP_ALU_RM_IMM;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
            out.op = out.subop;
            if (b == 0x81u) {
                int32_t imm32 = 0;
                if (!fetch32s(cpu, cur, imm32)) return false;
                out.imm = (int64_t)imm32;
            } else {
                uint8_t imm8 = 0;
                if (!fetch8(cpu, cur, imm8)) return false;
                out.imm = (int64_t)(int8_t)imm8;
            }
            break;
        }

        // TEST r/m, r
        case 0x85u:
            out.group = GRP_TEST_RM_R;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
            break;

        // MOV r/m, r (8-bit 0x88, 32/64-bit 0x89)
        case 0x88u:
        case 0x89u:
            out.group = GRP_MOV_RM_R;
            if (b == 0x88u) out.op_size = 1u;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
            break;

        // MOV r, r/m (8-bit 0x8A, 32/64-bit 0x8B)
        case 0x8Au:
        case 0x8Bu:
            out.group = GRP_MOV_R_RM;
            if (b == 0x8Au) out.op_size = 1u;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
            break;

        // LEA r, m
        case 0x8Du:
            out.group = GRP_LEA;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
            break;

        // NOP / CQO / HLT
        case 0x90u:
        case 0x99u:
        case 0xF4u:
            out.group = GRP_MISC;
            out.op = b;
            break;

        // String ops: MOVSB/MOVSQ (A4/A5), STOSB/STOSQ (AA/AB)
        case 0xA4u: case 0xA5u: case 0xAAu: case 0xABu:
            out.group = GRP_STRING;
            out.op = b;
            if (b == 0xA4u || b == 0xAAu) out.op_size = 1u;
            break;

        // MOV r32/r64, imm32/imm64 (B8..BF)
        case 0xB8u: case 0xB9u: case 0xBAu: case 0xBBu:
        case 0xBCu: case 0xBDu: case 0xBEu: case 0xBFu: {
            out.group = GRP_MOV_R_IMM;
            out.reg = (uint8_t)((rex_b ? 8u : 0u) | (b & 7u));
            if (rex_w) {
                if (!fetch64(cpu, cur, out.imm)) return false;
            } else {
                int32_t imm32 = 0;
                if (!fetch32s(cpu, cur, imm32)) return false;
                out.imm = (int64_t)(uint64_t)(uint32_t)imm32;
            }
            break;
        }

        // Shifts/Rotates: C1 (imm8), D1 (1), D3 (CL)
        case 0xC1u:
        case 0xD1u:
        case 0xD3u: {
            out.group = GRP_SHIFT;
            out.op = b;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
            if (b == 0xC1u) {
                uint8_t imm8 = 0;
                if (!fetch8(cpu, cur, imm8)) return false;
                out.imm = (int64_t)imm8;
            }
            break;
        }

        // RET
        case 0xC3u:
            out.group = GRP_BRANCH;
            out.op = 0xC3u;
            break;

        // MOV r/m, imm32
        case 0xC7u: {
            out.group = GRP_MOV_RM_IMM;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
            int32_t imm32 = 0;
            if (!fetch32s(cpu, cur, imm32)) return false;
            out.imm = (int64_t)imm32;
            break;
        }

        // CALL rel32 (E8) / JMP rel32 (E9) / JMP rel8 (EB)
        case 0xE8u:
        case 0xE9u: {
            out.group = GRP_BRANCH;
            out.op = b;
            int32_t rel = 0;
            if (!fetch32s(cpu, cur, rel)) return false;
            out.imm = (int64_t)rel;
            break;
        }
        case 0xEBu: {
            out.group = GRP_BRANCH;
            out.op = 0xEBu;
            uint8_t rel8 = 0;
            if (!fetch8(cpu, cur, rel8)) return false;
            out.imm = (int64_t)(int8_t)rel8;
            break;
        }

        // Group 3: NOT/NEG/MUL/IMUL/DIV/IDIV
        case 0xF7u:
            out.group = GRP_MULDIV;
            out.op = 0xF7u;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
            break;

        // Group 5: INC/DEC/CALL/JMP/PUSH r/m
        case 0xFFu:
            out.group = GRP_BRANCH;
            out.op = 0xFFu;
            if (!decode_modrm(cpu, cur, rex_r, rex_x, rex_b, out)) return false;
            break;

        default:
            out.group = GRP_INVALID;
            return false;
    }

    out.len = (uint8_t)(cur - rip);
    return true;
}

} // namespace x64
