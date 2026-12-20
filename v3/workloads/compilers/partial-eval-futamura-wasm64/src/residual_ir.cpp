#include "residual_ir.hpp"
#include "glorp_shim.h"

void ResProgram::init() {
    instrs = static_cast<ResInstr*>(glorp_malloc(sizeof(ResInstr) * MAX_RES_INSTRS));
    blocks = static_cast<ResBlock*>(glorp_malloc(sizeof(ResBlock) * MAX_RES_BLOCKS));
    instr_count = 0;
    block_count = 0;
    entry_block = 0;
    static_folded_ops = 0;
    algebraic_simplified = 0;
}

uint32_t ResProgram::new_block() {
    if (block_count >= MAX_RES_BLOCKS) return block_count - 1;
    uint32_t id = block_count++;
    blocks[id] = ResBlock{instr_count, instr_count, 0};
    return id;
}

uint32_t ResProgram::emit(const ResInstr& ins) {
    if (instr_count >= MAX_RES_INSTRS) return instr_count - 1;
    uint32_t id = instr_count++;
    instrs[id] = ins;
    return id;
}

uint32_t ResProgram::emit_const_i(int64_t v) {
    // Simple local CSE for small constant pool
    for (uint32_t i = 0; i < instr_count && i < 32; ++i) {
        if (instrs[i].op == ResOp::CONST_I && instrs[i].imm_i == v) return i;
    }
    ResInstr ins{};
    ins.op = ResOp::CONST_I;
    ins.imm_i = v;
    return emit(ins);
}

uint32_t ResProgram::emit_const_f(double v) {
    ResInstr ins{};
    ins.op = ResOp::CONST_F;
    ins.is_float = 1;
    ins.imm_f = v;
    return emit(ins);
}

uint32_t ResProgram::emit_arg(uint16_t arg_idx) {
    ResInstr ins{};
    ins.op = ResOp::ARG;
    ins.slot = arg_idx;
    return emit(ins);
}

uint32_t ResProgram::emit_bin(ResOp op, uint32_t a, uint32_t b) {
    const ResInstr& ia = instrs[a];
    const ResInstr& ib = instrs[b];
    bool ca = (ia.op == ResOp::CONST_I);
    bool cb = (ib.op == ResOp::CONST_I);

    // Online algebraic identities & partial constant folding
    if (op == ResOp::ADD) {
        if (cb && ib.imm_i == 0) { algebraic_simplified++; return a; }
        if (ca && ia.imm_i == 0) { algebraic_simplified++; return b; }
    } else if (op == ResOp::SUB) {
        if (cb && ib.imm_i == 0) { algebraic_simplified++; return a; }
        if (a == b) { algebraic_simplified++; return emit_const_i(0); }
    } else if (op == ResOp::MUL) {
        if ((cb && ib.imm_i == 0) || (ca && ia.imm_i == 0)) {
            algebraic_simplified++;
            return emit_const_i(0);
        }
        if (cb && ib.imm_i == 1) { algebraic_simplified++; return a; }
        if (ca && ia.imm_i == 1) { algebraic_simplified++; return b; }
    } else if (op == ResOp::BXOR) {
        if (cb && ib.imm_i == 0) { algebraic_simplified++; return a; }
        if (ca && ia.imm_i == 0) { algebraic_simplified++; return b; }
        if (a == b) { algebraic_simplified++; return emit_const_i(0); }
    } else if (op == ResOp::BAND) {
        if ((cb && ib.imm_i == 0) || (ca && ia.imm_i == 0)) {
            algebraic_simplified++;
            return emit_const_i(0);
        }
    } else if (op == ResOp::SHL || op == ResOp::SHR) {
        if (cb && ib.imm_i == 0) { algebraic_simplified++; return a; }
    }

    ResInstr ins{};
    ins.op = op;
    ins.is_float = (op == ResOp::FADD || op == ResOp::FMUL || op == ResOp::I2F) ? 1 : 0;
    ins.lhs = a;
    ins.rhs = b;
    return emit(ins);
}

uint32_t ResProgram::emit_unary(ResOp op, uint32_t a) {
    ResInstr ins{};
    ins.op = op;
    ins.is_float = (op == ResOp::I2F) ? 1 : 0;
    ins.lhs = a;
    return emit(ins);
}

int64_t exec_residual(const ResProgram* res, const int64_t* args) {
    ExecValue* vals = static_cast<ExecValue*>(glorp_malloc(sizeof(ExecValue) * res->instr_count));
    int64_t slots[MAX_LOCALS]{};

    uint32_t blk = res->entry_block;
    uint32_t steps = 0;
    while (blk < res->block_count && steps < 4096) {
        ++steps;
        const ResBlock& b = res->blocks[blk];
        uint32_t next_blk = blk + 1;
        bool returned = false;
        int64_t ret_val = 0;

        for (uint32_t i = b.start_instr; i < b.end_instr; ++i) {
            const ResInstr& ins = res->instrs[i];
            ExecValue v{};
            switch (ins.op) {
                case ResOp::CONST_I: v.i = ins.imm_i; break;
                case ResOp::CONST_F: v.is_float = true; v.f = ins.imm_f; break;
                case ResOp::ARG: v.i = args[ins.slot]; break;
                case ResOp::LOAD_SLOT: v.i = slots[ins.slot]; break;
                case ResOp::STORE_SLOT:
                    slots[ins.slot] = vals[ins.lhs].i;
                    v.i = slots[ins.slot];
                    break;
                case ResOp::ADD: v.i = vals[ins.lhs].i + vals[ins.rhs].i; break;
                case ResOp::SUB: v.i = vals[ins.lhs].i - vals[ins.rhs].i; break;
                case ResOp::MUL: v.i = vals[ins.lhs].i * vals[ins.rhs].i; break;
                case ResOp::DIV: {
                    int64_t d = vals[ins.rhs].i;
                    v.i = d != 0 ? (vals[ins.lhs].i / d) : 0;
                    break;
                }
                case ResOp::MOD: {
                    int64_t d = vals[ins.rhs].i;
                    v.i = d != 0 ? (vals[ins.lhs].i % d) : 0;
                    break;
                }
                case ResOp::BAND: v.i = vals[ins.lhs].i & vals[ins.rhs].i; break;
                case ResOp::BXOR: v.i = vals[ins.lhs].i ^ vals[ins.rhs].i; break;
                case ResOp::SHL: v.i = vals[ins.lhs].i << (vals[ins.rhs].i & 63); break;
                case ResOp::SHR: v.i = static_cast<int64_t>(static_cast<uint64_t>(vals[ins.lhs].i) >> (vals[ins.rhs].i & 63)); break;
                case ResOp::FADD: v.is_float = true; v.f = vals[ins.lhs].f + vals[ins.rhs].f; break;
                case ResOp::FMUL: v.is_float = true; v.f = vals[ins.lhs].f * vals[ins.rhs].f; break;
                case ResOp::I2F: v.is_float = true; v.f = static_cast<double>(vals[ins.lhs].i); break;
                case ResOp::F2I_SAT: v.i = static_cast<int64_t>(trunc_sat_f64_s(vals[ins.lhs].f)); break;
                case ResOp::CMP_LT: v.i = (vals[ins.lhs].i < vals[ins.rhs].i) ? 1 : 0; break;
                case ResOp::CMP_EQ: v.i = (vals[ins.lhs].i == vals[ins.rhs].i) ? 1 : 0; break;
                case ResOp::BR_JZ:
                    next_blk = (vals[ins.lhs].i == 0) ? static_cast<uint32_t>(ins.imm_i) : ins.rhs;
                    break;
                case ResOp::JMP:
                    next_blk = static_cast<uint32_t>(ins.imm_i);
                    break;
                case ResOp::RET:
                    ret_val = vals[ins.lhs].i;
                    returned = true;
                    break;
            }
            vals[i] = v;
        }
        if (returned) {
            glorp_free(vals);
            return ret_val;
        }
        blk = next_blk;
    }
    glorp_free(vals);
    return 0;
}
