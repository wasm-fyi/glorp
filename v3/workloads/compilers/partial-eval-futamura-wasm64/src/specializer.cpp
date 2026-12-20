#include "specializer.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

int64_t exec_guest(const GuestProgram* prog, const int64_t* args) {
    ExecValue stack[MAX_STACK]{};
    ExecValue locals[MAX_LOCALS]{};
    uint32_t sp = 0;
    uint32_t pc = 0;
    uint32_t steps = 0;

    while (pc < prog->code_len && steps < 16384) {
        ++steps;
        const GuestInstr& ins = prog->code[pc++];
        switch (ins.op) {
            case GuestOp::PUSH_I:
                stack[sp++] = ExecValue{false, ins.imm_i64, 0.0};
                break;
            case GuestOp::PUSH_F:
                stack[sp++] = ExecValue{true, 0, ins.imm_f64};
                break;
            case GuestOp::LOAD_ARG:
                stack[sp++] = ExecValue{false, args[ins.imm_i16], 0.0};
                break;
            case GuestOp::LOAD_LOCAL:
                stack[sp++] = locals[ins.imm_i16];
                break;
            case GuestOp::STORE_LOCAL:
                locals[ins.imm_i16] = stack[--sp];
                break;
            case GuestOp::ADD: {
                auto b = stack[--sp]; auto a = stack[--sp];
                stack[sp++] = ExecValue{false, a.i + b.i, 0.0};
                break;
            }
            case GuestOp::SUB: {
                auto b = stack[--sp]; auto a = stack[--sp];
                stack[sp++] = ExecValue{false, a.i - b.i, 0.0};
                break;
            }
            case GuestOp::MUL: {
                auto b = stack[--sp]; auto a = stack[--sp];
                stack[sp++] = ExecValue{false, a.i * b.i, 0.0};
                break;
            }
            case GuestOp::DIV: {
                auto b = stack[--sp]; auto a = stack[--sp];
                stack[sp++] = ExecValue{false, b.i != 0 ? (a.i / b.i) : 0, 0.0};
                break;
            }
            case GuestOp::MOD: {
                auto b = stack[--sp]; auto a = stack[--sp];
                stack[sp++] = ExecValue{false, b.i != 0 ? (a.i % b.i) : 0, 0.0};
                break;
            }
            case GuestOp::BAND: {
                auto b = stack[--sp]; auto a = stack[--sp];
                stack[sp++] = ExecValue{false, a.i & b.i, 0.0};
                break;
            }
            case GuestOp::BXOR: {
                auto b = stack[--sp]; auto a = stack[--sp];
                stack[sp++] = ExecValue{false, a.i ^ b.i, 0.0};
                break;
            }
            case GuestOp::SHL: {
                auto b = stack[--sp]; auto a = stack[--sp];
                stack[sp++] = ExecValue{false, a.i << (b.i & 63), 0.0};
                break;
            }
            case GuestOp::SHR: {
                auto b = stack[--sp]; auto a = stack[--sp];
                stack[sp++] = ExecValue{false, static_cast<int64_t>(static_cast<uint64_t>(a.i) >> (b.i & 63)), 0.0};
                break;
            }
            case GuestOp::FADD: {
                auto b = stack[--sp]; auto a = stack[--sp];
                stack[sp++] = ExecValue{true, 0, a.f + b.f};
                break;
            }
            case GuestOp::FMUL: {
                auto b = stack[--sp]; auto a = stack[--sp];
                stack[sp++] = ExecValue{true, 0, a.f * b.f};
                break;
            }
            case GuestOp::I2F: {
                auto a = stack[--sp];
                stack[sp++] = ExecValue{true, 0, static_cast<double>(a.i)};
                break;
            }
            case GuestOp::F2I_SAT: {
                auto a = stack[--sp];
                stack[sp++] = ExecValue{false, static_cast<int64_t>(trunc_sat_f64_s(a.f)), 0.0};
                break;
            }
            case GuestOp::CMP_LT: {
                auto b = stack[--sp]; auto a = stack[--sp];
                stack[sp++] = ExecValue{false, (a.i < b.i) ? 1 : 0, 0.0};
                break;
            }
            case GuestOp::CMP_EQ: {
                auto b = stack[--sp]; auto a = stack[--sp];
                stack[sp++] = ExecValue{false, (a.i == b.i) ? 1 : 0, 0.0};
                break;
            }
            case GuestOp::JZ: {
                auto c = stack[--sp];
                if (c.i == 0) pc = static_cast<uint32_t>(ins.imm_i16);
                break;
            }
            case GuestOp::JMP:
                pc = static_cast<uint32_t>(ins.imm_i16);
                break;
            case GuestOp::HALT:
                return sp > 0 ? stack[sp - 1].i : 0;
        }
    }
    return 0;
}

static uint32_t materialize(ResProgram* res, const BTVal& v) {
    if (v.bt == BT::Dynamic) return v.res_node;
    if (v.is_float) return res->emit_const_f(v.s_f);
    return res->emit_const_i(v.s_i);
}

static ResOp guest_to_res_op(GuestOp op) {
    switch (op) {
        case GuestOp::ADD: return ResOp::ADD;
        case GuestOp::SUB: return ResOp::SUB;
        case GuestOp::MUL: return ResOp::MUL;
        case GuestOp::DIV: return ResOp::DIV;
        case GuestOp::MOD: return ResOp::MOD;
        case GuestOp::BAND: return ResOp::BAND;
        case GuestOp::BXOR: return ResOp::BXOR;
        case GuestOp::SHL: return ResOp::SHL;
        case GuestOp::SHR: return ResOp::SHR;
        case GuestOp::FADD: return ResOp::FADD;
        case GuestOp::FMUL: return ResOp::FMUL;
        case GuestOp::CMP_LT: return ResOp::CMP_LT;
        case GuestOp::CMP_EQ: return ResOp::CMP_EQ;
        default: return ResOp::ADD;
    }
}

uint64_t Specializer::hash_static_state(const PEState& st) const {
    uint64_t buf[MAX_LOCALS + MAX_STACK + 2];
    size_t n = 0;
    buf[n++] = st.pc;
    buf[n++] = st.sp;
    for (uint32_t i = 0; i < st.num_locals; ++i) {
        if (st.locals[i].bt == BT::Static) {
            buf[n++] = st.locals[i].is_float ? 1ULL : 0ULL;
            buf[n++] = static_cast<uint64_t>(st.locals[i].s_i);
        } else {
            buf[n++] = 0xDEAD000100000000ULL | i;
        }
    }
    for (uint32_t i = 0; i < st.sp; ++i) {
        buf[n++] = st.stack[i].bt == BT::Static ? static_cast<uint64_t>(st.stack[i].s_i) : (0xDEAD000200000000ULL | i);
    }
    return XXH64(buf, n * sizeof(uint64_t), 0x9E3779B97F4A7C15ULL);
}

uint32_t Specializer::specialize_block(PEState state, uint32_t depth) {
    uint64_t h = hash_static_state(state);
    for (uint32_t i = 0; i < memo_count; ++i) {
        if (memo[i].guest_pc == state.pc && memo[i].state_hash == h) {
            return memo[i].res_block;
        }
    }

    uint32_t blk_id = res->new_block();
    if (memo_count < MAX_RES_BLOCKS) {
        memo[memo_count++] = SpecPoint{state.pc, h, blk_id};
    }

    while (state.pc < prog->code_len && guest_steps < 4096 && depth < 64) {
        ++guest_steps;
        const GuestInstr& ins = prog->code[state.pc++];

        switch (ins.op) {
            case GuestOp::PUSH_I:
                res->static_folded_ops++;
                state.stack[state.sp++] = BTVal{BT::Static, false, ins.imm_i64, 0.0, 0};
                break;
            case GuestOp::PUSH_F:
                res->static_folded_ops++;
                state.stack[state.sp++] = BTVal{BT::Static, true, 0, ins.imm_f64, 0};
                break;
            case GuestOp::LOAD_ARG: {
                uint16_t idx = static_cast<uint16_t>(ins.imm_i16);
                if (arg_specs[idx].bt == BT::Static) {
                    res->static_folded_ops++;
                    state.stack[state.sp++] = BTVal{BT::Static, false, arg_specs[idx].static_val, 0.0, 0};
                } else {
                    uint32_t n = res->emit_arg(idx);
                    state.stack[state.sp++] = BTVal{BT::Dynamic, false, 0, 0.0, n};
                }
                break;
            }
            case GuestOp::LOAD_LOCAL: {
                uint16_t idx = static_cast<uint16_t>(ins.imm_i16);
                if (state.locals[idx].bt == BT::Static) {
                    res->static_folded_ops++;
                    state.stack[state.sp++] = state.locals[idx];
                } else {
                    ResInstr ld{};
                    ld.op = ResOp::LOAD_SLOT;
                    ld.slot = idx;
                    uint32_t n = res->emit(ld);
                    state.stack[state.sp++] = BTVal{BT::Dynamic, state.locals[idx].is_float, 0, 0.0, n};
                }
                break;
            }
            case GuestOp::STORE_LOCAL: {
                uint16_t idx = static_cast<uint16_t>(ins.imm_i16);
                BTVal v = state.stack[--state.sp];
                if (v.bt == BT::Static) {
                    res->static_folded_ops++;
                    state.locals[idx] = v;
                } else {
                    ResInstr st{};
                    st.op = ResOp::STORE_SLOT;
                    st.slot = idx;
                    st.lhs = v.res_node;
                    res->emit(st);
                    state.locals[idx] = BTVal{BT::Dynamic, v.is_float, 0, 0.0, 0};
                }
                break;
            }
            case GuestOp::I2F: {
                BTVal a = state.stack[--state.sp];
                if (a.bt == BT::Static) {
                    res->static_folded_ops++;
                    state.stack[state.sp++] = BTVal{BT::Static, true, 0, static_cast<double>(a.s_i), 0};
                } else {
                    uint32_t n = res->emit_unary(ResOp::I2F, a.res_node);
                    state.stack[state.sp++] = BTVal{BT::Dynamic, true, 0, 0.0, n};
                }
                break;
            }
            case GuestOp::F2I_SAT: {
                BTVal a = state.stack[--state.sp];
                if (a.bt == BT::Static) {
                    res->static_folded_ops++;
                    int64_t iv = static_cast<int64_t>(trunc_sat_f64_s(a.s_f));
                    state.stack[state.sp++] = BTVal{BT::Static, false, iv, 0.0, 0};
                } else {
                    uint32_t n = res->emit_unary(ResOp::F2I_SAT, a.res_node);
                    state.stack[state.sp++] = BTVal{BT::Dynamic, false, 0, 0.0, n};
                }
                break;
            }
            case GuestOp::ADD:
            case GuestOp::SUB:
            case GuestOp::MUL:
            case GuestOp::DIV:
            case GuestOp::MOD:
            case GuestOp::BAND:
            case GuestOp::BXOR:
            case GuestOp::SHL:
            case GuestOp::SHR:
            case GuestOp::FADD:
            case GuestOp::FMUL:
            case GuestOp::CMP_LT:
            case GuestOp::CMP_EQ: {
                BTVal b = state.stack[--state.sp];
                BTVal a = state.stack[--state.sp];
                if (a.bt == BT::Static && b.bt == BT::Static) {
                    res->static_folded_ops++;
                    BTVal out{};
                    out.bt = BT::Static;
                    switch (ins.op) {
                        case GuestOp::ADD: out.s_i = a.s_i + b.s_i; break;
                        case GuestOp::SUB: out.s_i = a.s_i - b.s_i; break;
                        case GuestOp::MUL: out.s_i = a.s_i * b.s_i; break;
                        case GuestOp::DIV: out.s_i = b.s_i != 0 ? (a.s_i / b.s_i) : 0; break;
                        case GuestOp::MOD: out.s_i = b.s_i != 0 ? (a.s_i % b.s_i) : 0; break;
                        case GuestOp::BAND: out.s_i = a.s_i & b.s_i; break;
                        case GuestOp::BXOR: out.s_i = a.s_i ^ b.s_i; break;
                        case GuestOp::SHL: out.s_i = a.s_i << (b.s_i & 63); break;
                        case GuestOp::SHR: out.s_i = static_cast<int64_t>(static_cast<uint64_t>(a.s_i) >> (b.s_i & 63)); break;
                        case GuestOp::FADD: out.is_float = true; out.s_f = a.s_f + b.s_f; break;
                        case GuestOp::FMUL: out.is_float = true; out.s_f = a.s_f * b.s_f; break;
                        case GuestOp::CMP_LT: out.s_i = (a.s_i < b.s_i) ? 1 : 0; break;
                        case GuestOp::CMP_EQ: out.s_i = (a.s_i == b.s_i) ? 1 : 0; break;
                        default: break;
                    }
                    state.stack[state.sp++] = out;
                } else {
                    uint32_t na = materialize(res, a);
                    uint32_t nb = materialize(res, b);
                    uint32_t nr = res->emit_bin(guest_to_res_op(ins.op), na, nb);
                    bool flt = (ins.op == GuestOp::FADD || ins.op == GuestOp::FMUL);
                    state.stack[state.sp++] = BTVal{BT::Dynamic, flt, 0, 0.0, nr};
                }
                break;
            }
            case GuestOp::JZ: {
                BTVal cond = state.stack[--state.sp];
                if (cond.bt == BT::Static) {
                    res->static_folded_ops++;
                    if (cond.s_i == 0) {
                        state.pc = static_cast<uint32_t>(ins.imm_i16);
                    }
                    // Continue straight-line specialization in current block!
                } else {
                    // Emit placeholder BR_JZ, then specialize both branches
                    ResInstr br{};
                    br.op = ResOp::BR_JZ;
                    br.lhs = cond.res_node;
                    uint32_t br_idx = res->emit(br);
                    res->blocks[blk_id].end_instr = res->instr_count;
                    res->blocks[blk_id].term_op_idx = br_idx;

                    PEState true_st = state;
                    true_st.pc = static_cast<uint32_t>(ins.imm_i16);
                    PEState false_st = state;

                    uint32_t t_blk = specialize_block(true_st, depth + 1);
                    uint32_t f_blk = specialize_block(false_st, depth + 1);
                    res->instrs[br_idx].imm_i = static_cast<int64_t>(t_blk);
                    res->instrs[br_idx].rhs = f_blk;
                    return blk_id;
                }
                break;
            }
            case GuestOp::JMP: {
                // If target has dynamic locals, check memo for loop backedge; otherwise keep folding!
                uint32_t target_pc = static_cast<uint32_t>(ins.imm_i16);
                PEState next_st = state;
                next_st.pc = target_pc;
                uint64_t nh = hash_static_state(next_st);
                int32_t hit = -1;
                for (uint32_t i = 0; i < memo_count; ++i) {
                    if (memo[i].guest_pc == target_pc && memo[i].state_hash == nh) {
                        hit = static_cast<int32_t>(memo[i].res_block);
                        break;
                    }
                }
                if (hit >= 0) {
                    ResInstr jmp{};
                    jmp.op = ResOp::JMP;
                    jmp.imm_i = hit;
                    uint32_t ji = res->emit(jmp);
                    res->blocks[blk_id].end_instr = res->instr_count;
                    res->blocks[blk_id].term_op_idx = ji;
                    return blk_id;
                }
                res->static_folded_ops++;
                state.pc = target_pc;
                break;
            }
            case GuestOp::HALT: {
                BTVal rv = state.sp > 0 ? state.stack[state.sp - 1] : BTVal{BT::Static, false, 0, 0.0, 0};
                uint32_t rn = materialize(res, rv);
                ResInstr ret{};
                ret.op = ResOp::RET;
                ret.lhs = rn;
                uint32_t ri = res->emit(ret);
                res->blocks[blk_id].end_instr = res->instr_count;
                res->blocks[blk_id].term_op_idx = ri;
                return blk_id;
            }
        }
    }

    ResInstr ret{};
    ret.op = ResOp::RET;
    ret.lhs = res->emit_const_i(0);
    uint32_t ri = res->emit(ret);
    res->blocks[blk_id].end_instr = res->instr_count;
    res->blocks[blk_id].term_op_idx = ri;
    return blk_id;
}

void Specializer::specialize(const GuestProgram* p, const ArgSpec* args, ResProgram* out_res) {
    prog = p;
    arg_specs = args;
    res = out_res;
    res->init();
    memo = static_cast<SpecPoint*>(glorp_malloc(sizeof(SpecPoint) * MAX_RES_BLOCKS));
    memo_count = 0;
    guest_steps = 0;

    PEState init_st{};
    init_st.pc = 0;
    init_st.sp = 0;
    init_st.num_locals = p->num_locals;
    res->entry_block = specialize_block(init_st, 0);
    glorp_free(memo);
}
