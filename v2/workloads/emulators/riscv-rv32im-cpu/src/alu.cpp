#include "alu.hpp"

namespace rv32 {

uint32_t alu_op_imm(uint32_t funct3, uint32_t funct7, uint32_t a, uint32_t imm) {
    uint32_t shamt = imm & 0x1Fu;
    switch (funct3) {
        case 0: return a + imm;                                                      // ADDI
        case 1: return a << shamt;                                                   // SLLI
        case 2: return static_cast<int32_t>(a) < static_cast<int32_t>(imm) ? 1u : 0u;// SLTI
        case 3: return a < imm ? 1u : 0u;                                            // SLTIU
        case 4: return a ^ imm;                                                      // XORI
        case 5:                                                                      // SRLI / SRAI
            if ((funct7 & 0x20u) != 0u) {
                return static_cast<uint32_t>(static_cast<int32_t>(a) >> shamt);
            }
            return a >> shamt;
        case 6: return a | imm;                                                      // ORI
        case 7: return a & imm;                                                      // ANDI
        default: return 0;
    }
}

uint32_t alu_op_reg(uint32_t funct3, uint32_t funct7, uint32_t a, uint32_t b) {
    if (funct7 == 1u) {
        return alu_m_ext(funct3, a, b);
    }
    uint32_t shamt = b & 0x1Fu;
    switch (funct3) {
        case 0: return (funct7 & 0x20u) != 0u ? (a - b) : (a + b);                  // ADD / SUB
        case 1: return a << shamt;                                                   // SLL
        case 2: return static_cast<int32_t>(a) < static_cast<int32_t>(b) ? 1u : 0u;  // SLT
        case 3: return a < b ? 1u : 0u;                                              // SLTU
        case 4: return a ^ b;                                                        // XOR
        case 5:
            if ((funct7 & 0x20u) != 0u) {
                return static_cast<uint32_t>(static_cast<int32_t>(a) >> shamt);
            }
            return a >> shamt;
        case 6: return a | b;                                                        // OR
        case 7: return a & b;                                                        // AND
        default: return 0;
    }
}

uint32_t alu_m_ext(uint32_t funct3, uint32_t a, uint32_t b) {
    int32_t sa = static_cast<int32_t>(a);
    int32_t sb = static_cast<int32_t>(b);
    switch (funct3) {
        case 0: // MUL
            return static_cast<uint32_t>(static_cast<int64_t>(sa) * static_cast<int64_t>(sb));
        case 1: // MULH (signed x signed high 32)
            return static_cast<uint32_t>(
                (static_cast<int64_t>(sa) * static_cast<int64_t>(sb)) >> 32
            );
        case 2: // MULHSU (signed x unsigned high 32)
            return static_cast<uint32_t>(
                (static_cast<int64_t>(sa) * static_cast<int64_t>(static_cast<uint64_t>(b))) >> 32
            );
        case 3: // MULHU (unsigned x unsigned high 32)
            return static_cast<uint32_t>(
                (static_cast<uint64_t>(a) * static_cast<uint64_t>(b)) >> 32
            );
        case 4: // DIV (signed)
            if (sb == 0) return 0xFFFFFFFFu;
            if (a == 0x80000000u && sb == -1) return 0x80000000u;
            return static_cast<uint32_t>(sa / sb);
        case 5: // DIVU (unsigned)
            if (b == 0) return 0xFFFFFFFFu;
            return a / b;
        case 6: // REM (signed)
            if (sb == 0) return a;
            if (a == 0x80000000u && sb == -1) return 0u;
            return static_cast<uint32_t>(sa % sb);
        case 7: // REMU (unsigned)
            if (b == 0) return a;
            return a % b;
        default:
            return 0;
    }
}

bool eval_branch(uint32_t funct3, uint32_t a, uint32_t b) {
    int32_t sa = static_cast<int32_t>(a);
    int32_t sb = static_cast<int32_t>(b);
    switch (funct3) {
        case 0: return a == b;  // BEQ
        case 1: return a != b;  // BNE
        case 4: return sa < sb; // BLT
        case 5: return sa >= sb;// BGE
        case 6: return a < b;   // BLTU
        case 7: return a >= b;  // BGEU
        default: return false;
    }
}

} // namespace rv32
