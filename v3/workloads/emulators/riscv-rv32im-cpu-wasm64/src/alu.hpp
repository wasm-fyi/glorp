#pragma once
#include <stdint.h>

namespace rv32 {

// RV32I + RV32M ALU helpers
uint32_t alu_op_imm(uint32_t funct3, uint32_t funct7, uint32_t a, uint32_t imm);
uint32_t alu_op_reg(uint32_t funct3, uint32_t funct7, uint32_t a, uint32_t b);
uint32_t alu_m_ext(uint32_t funct3, uint32_t a, uint32_t b);
bool eval_branch(uint32_t funct3, uint32_t a, uint32_t b);

} // namespace rv32
