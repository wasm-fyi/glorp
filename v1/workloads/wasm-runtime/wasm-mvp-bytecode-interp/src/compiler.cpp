#include "module.hpp"
#include "leb128.hpp"

namespace glorp_wasm {

namespace {

enum class CtrlKind : uint8_t {
    Func  = 0,
    Block = 1,
    Loop  = 2,
    If    = 3,
};

struct CtrlFrame {
    CtrlKind kind = CtrlKind::Block;
    uint32_t frame_id = 0;
    uint32_t entry_height = 0;
    uint32_t start_pc = 0;
    uint32_t if_instr_pc = 0xFFFFFFFFu;
    uint32_t else_instr_pc = 0xFFFFFFFFu;
    uint8_t label_arity = 0;
    uint8_t result_arity = 0;
    bool unreachable = false;
};

struct BranchPatch {
    uint32_t frame_id = 0;
    uint32_t branch_idx = 0;
};

static inline Status pop_n(uint32_t& height, const CtrlFrame& cf, uint32_t n) {
    if (cf.unreachable) return Status::Ok;
    if (height < cf.entry_height + n) return Status::ErrValidation;
    height -= n;
    return Status::Ok;
}

static Status add_branch_target(
    const Vec<CtrlFrame>& ctrls,
    uint32_t rel_depth,
    CompiledFunc& cf,
    Vec<BranchPatch>& patches,
    uint32_t& out_bidx
) {
    if (rel_depth >= ctrls.size()) return Status::ErrValidation;
    const CtrlFrame& target = ctrls[ctrls.size() - 1u - rel_depth];

    BranchTarget bt;
    bt.stack_height = target.entry_height;
    bt.arity = target.label_arity;
    bt.target_pc = (target.kind == CtrlKind::Loop) ? target.start_pc : 0u;

    out_bidx = cf.branches.size();
    if (!cf.branches.push_back(bt)) return Status::ErrOutOfMemory;

    if (target.kind != CtrlKind::Loop) {
        BranchPatch p;
        p.frame_id = target.frame_id;
        p.branch_idx = out_bidx;
        if (!patches.push_back(p)) return Status::ErrOutOfMemory;
    }
    return Status::Ok;
}

static void resolve_patches(Vec<BranchPatch>& patches, CompiledFunc& cf, uint32_t frame_id, uint32_t target_pc) {
    uint32_t write = 0;
    for (uint32_t i = 0; i < patches.size(); i++) {
        if (patches[i].frame_id == frame_id) {
            cf.branches[patches[i].branch_idx].target_pc = target_pc;
        } else {
            if (write != i) patches[write] = patches[i];
            write++;
        }
    }
    patches.resize(write);
}

static Status compile_function(const Module& mod, uint32_t func_idx, CompiledFunc& cf) {
    const uint32_t type_idx = mod.func_type_indices[func_idx];
    const FuncType& ft = mod.types[type_idx];
    const CodeBody& body = mod.codes[func_idx];

    cf.type_idx = type_idx;
    cf.num_params = ft.params.size();
    cf.num_locals = cf.num_params + body.locals.size();
    cf.result_type = ft.result;
    cf.result_arity = (ft.result == ValType::Void) ? 0u : 1u;

    Vec<CtrlFrame> ctrls;
    Vec<BranchPatch> patches;
    uint32_t next_frame_id = 1u;

    CtrlFrame root;
    root.kind = CtrlKind::Func;
    root.frame_id = next_frame_id++;
    root.entry_height = 0;
    root.start_pc = 0;
    root.label_arity = cf.result_arity;
    root.result_arity = cf.result_arity;
    if (!ctrls.push_back(root)) return Status::ErrOutOfMemory;

    uint32_t height = 0;
    ByteReader r(body.code, body.code_len);

    while (!ctrls.empty()) {
        uint8_t op = 0;
        Status st = r.read_u8(op);
        if (st != Status::Ok) return st;

        switch (op) {
            case Op::Unreachable: {
                DecodedInstr ins;
                ins.op = op;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                ctrls.back().unreachable = true;
                break;
            }
            case Op::Nop:
                break;

            case Op::Block:
            case Op::Loop:
            case Op::If: {
                uint8_t bt = 0;
                st = r.read_u8(bt);
                if (st != Status::Ok) return st;
                if (!is_valid_block_type(bt)) return Status::ErrValidation;
                uint8_t arity = (bt == static_cast<uint8_t>(ValType::Void)) ? 0u : 1u;

                if (op == Op::If) {
                    st = pop_n(height, ctrls.back(), 1u);
                    if (st != Status::Ok) return st;
                }

                CtrlFrame nf;
                nf.frame_id = next_frame_id++;
                nf.entry_height = height;
                nf.result_arity = arity;
                nf.unreachable = false;

                if (op == Op::Block) {
                    nf.kind = CtrlKind::Block;
                    nf.label_arity = arity;
                    nf.start_pc = cf.instrs.size();
                } else if (op == Op::Loop) {
                    nf.kind = CtrlKind::Loop;
                    nf.label_arity = 0;
                    nf.start_pc = cf.instrs.size();
                } else {
                    nf.kind = CtrlKind::If;
                    nf.label_arity = arity;
                    nf.if_instr_pc = cf.instrs.size();
                    DecodedInstr ins;
                    ins.op = Op::If;
                    if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                    nf.start_pc = cf.instrs.size();
                }
                if (!ctrls.push_back(nf)) return Status::ErrOutOfMemory;
                break;
            }

            case Op::Else: {
                CtrlFrame& top = ctrls.back();
                if (top.kind != CtrlKind::If || top.else_instr_pc != 0xFFFFFFFFu) {
                    return Status::ErrValidation;
                }
                top.else_instr_pc = cf.instrs.size();
                DecodedInstr ins;
                ins.op = Op::Else;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                // False branch of `if` jumps right after `else` jump instruction
                cf.instrs[top.if_instr_pc].imm_a = cf.instrs.size();
                height = top.entry_height;
                top.unreachable = false;
                break;
            }

            case Op::End: {
                CtrlFrame top = ctrls.back();
                ctrls.pop_back();
                uint32_t end_pc = cf.instrs.size();

                if (top.kind == CtrlKind::If) {
                    if (top.else_instr_pc != 0xFFFFFFFFu) {
                        cf.instrs[top.else_instr_pc].imm_a = end_pc;
                    } else {
                        if (top.result_arity != 0) return Status::ErrValidation;
                        cf.instrs[top.if_instr_pc].imm_a = end_pc;
                    }
                }

                resolve_patches(patches, cf, top.frame_id, end_pc);
                height = top.entry_height + top.result_arity;

                if (top.kind == CtrlKind::Func) {
                    DecodedInstr fin;
                    fin.op = Op::FuncEnd;
                    fin.aux = cf.result_arity;
                    if (!cf.instrs.push_back(fin)) return Status::ErrOutOfMemory;
                }
                break;
            }

            case Op::Br: {
                uint32_t depth = 0;
                st = r.read_u32_leb(depth);
                if (st != Status::Ok) return st;
                uint32_t bidx = 0;
                st = add_branch_target(ctrls, depth, cf, patches, bidx);
                if (st != Status::Ok) return st;
                DecodedInstr ins;
                ins.op = Op::Br;
                ins.imm_a = bidx;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                ctrls.back().unreachable = true;
                break;
            }

            case Op::BrIf: {
                uint32_t depth = 0;
                st = r.read_u32_leb(depth);
                if (st != Status::Ok) return st;
                st = pop_n(height, ctrls.back(), 1u);
                if (st != Status::Ok) return st;
                uint32_t bidx = 0;
                st = add_branch_target(ctrls, depth, cf, patches, bidx);
                if (st != Status::Ok) return st;
                DecodedInstr ins;
                ins.op = Op::BrIf;
                ins.imm_a = bidx;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }

            case Op::BrTable: {
                uint32_t count = 0;
                st = r.read_u32_leb(count);
                if (st != Status::Ok) return st;
                st = pop_n(height, ctrls.back(), 1u);
                if (st != Status::Ok) return st;

                uint32_t start_bidx = cf.branches.size();
                for (uint32_t i = 0; i < count; i++) {
                    uint32_t d = 0;
                    st = r.read_u32_leb(d);
                    if (st != Status::Ok) return st;
                    uint32_t bidx = 0;
                    st = add_branch_target(ctrls, d, cf, patches, bidx);
                    if (st != Status::Ok) return st;
                }
                uint32_t def_d = 0;
                st = r.read_u32_leb(def_d);
                if (st != Status::Ok) return st;
                uint32_t def_bidx = 0;
                st = add_branch_target(ctrls, def_d, cf, patches, def_bidx);
                if (st != Status::Ok) return st;

                DecodedInstr ins;
                ins.op = Op::BrTable;
                ins.imm_a = start_bidx;
                ins.imm_b = count;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                ctrls.back().unreachable = true;
                break;
            }

            case Op::Return: {
                uint32_t root_depth = ctrls.size() - 1u;
                uint32_t bidx = 0;
                st = add_branch_target(ctrls, root_depth, cf, patches, bidx);
                if (st != Status::Ok) return st;
                DecodedInstr ins;
                ins.op = Op::Br;
                ins.imm_a = bidx;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                ctrls.back().unreachable = true;
                break;
            }

            case Op::Call: {
                uint32_t target_fn = 0;
                st = r.read_u32_leb(target_fn);
                if (st != Status::Ok) return st;
                if (target_fn >= mod.func_type_indices.size()) return Status::ErrValidation;
                const FuncType& callee_ty = mod.types[mod.func_type_indices[target_fn]];
                st = pop_n(height, ctrls.back(), callee_ty.params.size());
                if (st != Status::Ok) return st;
                if (!ctrls.back().unreachable && callee_ty.result != ValType::Void) height++;
                DecodedInstr ins;
                ins.op = Op::Call;
                ins.imm_a = target_fn;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }

            case Op::CallIndirect: {
                uint32_t tidx = 0;
                uint8_t tbl_idx = 0;
                st = r.read_u32_leb(tidx);
                if (st != Status::Ok) return st;
                st = r.read_u8(tbl_idx);
                if (st != Status::Ok) return st;
                if (tbl_idx != 0 || !mod.has_table || tidx >= mod.types.size()) {
                    return Status::ErrValidation;
                }
                const FuncType& callee_ty = mod.types[tidx];
                st = pop_n(height, ctrls.back(), callee_ty.params.size() + 1u);
                if (st != Status::Ok) return st;
                if (!ctrls.back().unreachable && callee_ty.result != ValType::Void) height++;
                DecodedInstr ins;
                ins.op = Op::CallIndirect;
                ins.imm_a = tidx;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }

            case Op::Drop: {
                st = pop_n(height, ctrls.back(), 1u);
                if (st != Status::Ok) return st;
                DecodedInstr ins;
                ins.op = op;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }

            case Op::Select: {
                st = pop_n(height, ctrls.back(), 3u);
                if (st != Status::Ok) return st;
                if (!ctrls.back().unreachable) height++;
                DecodedInstr ins;
                ins.op = op;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }

            case Op::LocalGet:
            case Op::LocalSet:
            case Op::LocalTee: {
                uint32_t lidx = 0;
                st = r.read_u32_leb(lidx);
                if (st != Status::Ok) return st;
                if (lidx >= cf.num_locals) return Status::ErrValidation;
                if (op == Op::LocalGet) {
                    if (!ctrls.back().unreachable) height++;
                } else if (op == Op::LocalSet) {
                    st = pop_n(height, ctrls.back(), 1u);
                    if (st != Status::Ok) return st;
                } else {
                    st = pop_n(height, ctrls.back(), 1u);
                    if (st != Status::Ok) return st;
                    if (!ctrls.back().unreachable) height++;
                }
                DecodedInstr ins;
                ins.op = op;
                ins.imm_a = lidx;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }

            case Op::GlobalGet:
            case Op::GlobalSet: {
                uint32_t gidx = 0;
                st = r.read_u32_leb(gidx);
                if (st != Status::Ok) return st;
                if (gidx >= mod.globals.size()) return Status::ErrValidation;
                if (op == Op::GlobalSet && !mod.globals[gidx].is_mutable) return Status::ErrValidation;
                if (op == Op::GlobalGet) {
                    if (!ctrls.back().unreachable) height++;
                } else {
                    st = pop_n(height, ctrls.back(), 1u);
                    if (st != Status::Ok) return st;
                }
                DecodedInstr ins;
                ins.op = op;
                ins.imm_a = gidx;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }

            // Memory loads (pop addr, push val -> delta 0)
            case Op::I32Load:    case Op::I64Load:
            case Op::F32Load:    case Op::F64Load:
            case Op::I32Load8S:  case Op::I32Load8U:
            case Op::I32Load16S: case Op::I32Load16U:
            case Op::I64Load8S:  case Op::I64Load8U:
            case Op::I64Load16S: case Op::I64Load16U:
            case Op::I64Load32S: case Op::I64Load32U: {
                if (!mod.has_memory) return Status::ErrValidation;
                uint32_t align = 0, offset = 0;
                st = r.read_u32_leb(align);
                if (st != Status::Ok) return st;
                st = r.read_u32_leb(offset);
                if (st != Status::Ok) return st;
                st = pop_n(height, ctrls.back(), 1u);
                if (st != Status::Ok) return st;
                if (!ctrls.back().unreachable) height++;
                DecodedInstr ins;
                ins.op = op;
                ins.aux = static_cast<uint8_t>(align);
                ins.imm_a = offset;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }

            // Memory stores (pop addr + val -> delta -2)
            case Op::I32Store:   case Op::I64Store:
            case Op::F32Store:   case Op::F64Store:
            case Op::I32Store8:  case Op::I32Store16:
            case Op::I64Store8:  case Op::I64Store16:
            case Op::I64Store32: {
                if (!mod.has_memory) return Status::ErrValidation;
                uint32_t align = 0, offset = 0;
                st = r.read_u32_leb(align);
                if (st != Status::Ok) return st;
                st = r.read_u32_leb(offset);
                if (st != Status::Ok) return st;
                st = pop_n(height, ctrls.back(), 2u);
                if (st != Status::Ok) return st;
                DecodedInstr ins;
                ins.op = op;
                ins.aux = static_cast<uint8_t>(align);
                ins.imm_a = offset;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }

            case Op::MemorySize:
            case Op::MemoryGrow: {
                if (!mod.has_memory) return Status::ErrValidation;
                uint8_t mem_zero = 0;
                st = r.read_u8(mem_zero);
                if (st != Status::Ok) return st;
                if (mem_zero != 0) return Status::ErrValidation;
                if (op == Op::MemorySize) {
                    if (!ctrls.back().unreachable) height++;
                } else {
                    st = pop_n(height, ctrls.back(), 1u);
                    if (st != Status::Ok) return st;
                    if (!ctrls.back().unreachable) height++;
                }
                DecodedInstr ins;
                ins.op = op;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }

            case Op::I32Const: {
                int32_t v = 0;
                st = r.read_i32_leb(v);
                if (st != Status::Ok) return st;
                if (!ctrls.back().unreachable) height++;
                DecodedInstr ins;
                ins.op = op;
                ins.imm64 = static_cast<uint64_t>(static_cast<uint32_t>(v));
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }
            case Op::I64Const: {
                int64_t v = 0;
                st = r.read_i64_leb(v);
                if (st != Status::Ok) return st;
                if (!ctrls.back().unreachable) height++;
                DecodedInstr ins;
                ins.op = op;
                ins.imm64 = static_cast<uint64_t>(v);
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }
            case Op::F32Const: {
                uint32_t bits = 0;
                st = r.read_u32_le(bits);
                if (st != Status::Ok) return st;
                if (!ctrls.back().unreachable) height++;
                DecodedInstr ins;
                ins.op = op;
                ins.imm64 = static_cast<uint64_t>(bits);
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }
            case Op::F64Const: {
                uint64_t bits = 0;
                st = r.read_u64_le(bits);
                if (st != Status::Ok) return st;
                if (!ctrls.back().unreachable) height++;
                DecodedInstr ins;
                ins.op = op;
                ins.imm64 = bits;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }

            // Unary operators & conversions (pop 1, push 1 -> delta 0)
            case Op::I32Eqz:            case Op::I64Eqz:
            case Op::I32Clz:            case Op::I32Ctz:            case Op::I32Popcnt:
            case Op::I64Clz:            case Op::I64Ctz:            case Op::I64Popcnt:
            case Op::F32Abs:            case Op::F32Neg:            case Op::F32Ceil:
            case Op::F32Floor:          case Op::F32Trunc:          case Op::F32Nearest:
            case Op::F32Sqrt:
            case Op::F64Abs:            case Op::F64Neg:            case Op::F64Ceil:
            case Op::F64Floor:          case Op::F64Trunc:          case Op::F64Nearest:
            case Op::F64Sqrt:
            case Op::I32WrapI64:
            case Op::I32TruncF32S:      case Op::I32TruncF32U:
            case Op::I32TruncF64S:      case Op::I32TruncF64U:
            case Op::I64ExtendI32S:     case Op::I64ExtendI32U:
            case Op::I64TruncF32S:      case Op::I64TruncF32U:
            case Op::I64TruncF64S:      case Op::I64TruncF64U:
            case Op::F32ConvertI32S:    case Op::F32ConvertI32U:
            case Op::F32ConvertI64S:    case Op::F32ConvertI64U:
            case Op::F32DemoteF64:
            case Op::F64ConvertI32S:    case Op::F64ConvertI32U:
            case Op::F64ConvertI64S:    case Op::F64ConvertI64U:
            case Op::F64PromoteF32:
            case Op::I32ReinterpretF32: case Op::I64ReinterpretF64:
            case Op::F32ReinterpretI32: case Op::F64ReinterpretI64: {
                st = pop_n(height, ctrls.back(), 1u);
                if (st != Status::Ok) return st;
                if (!ctrls.back().unreachable) height++;
                DecodedInstr ins;
                ins.op = op;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }

            // Binary operators & comparisons (pop 2, push 1 -> delta -1)
            case Op::I32Eq:  case Op::I32Ne:  case Op::I32LtS: case Op::I32LtU:
            case Op::I32GtS: case Op::I32GtU: case Op::I32LeS: case Op::I32LeU:
            case Op::I32GeS: case Op::I32GeU:
            case Op::I64Eq:  case Op::I64Ne:  case Op::I64LtS: case Op::I64LtU:
            case Op::I64GtS: case Op::I64GtU: case Op::I64LeS: case Op::I64LeU:
            case Op::I64GeS: case Op::I64GeU:
            case Op::F32Eq:  case Op::F32Ne:  case Op::F32Lt:  case Op::F32Gt:
            case Op::F32Le:  case Op::F32Ge:
            case Op::F64Eq:  case Op::F64Ne:  case Op::F64Lt:  case Op::F64Gt:
            case Op::F64Le:  case Op::F64Ge:
            case Op::I32Add: case Op::I32Sub: case Op::I32Mul:
            case Op::I32DivS: case Op::I32DivU: case Op::I32RemS: case Op::I32RemU:
            case Op::I32And: case Op::I32Or:  case Op::I32Xor:
            case Op::I32Shl: case Op::I32ShrS: case Op::I32ShrU:
            case Op::I32Rotl: case Op::I32Rotr:
            case Op::I64Add: case Op::I64Sub: case Op::I64Mul:
            case Op::I64DivS: case Op::I64DivU: case Op::I64RemS: case Op::I64RemU:
            case Op::I64And: case Op::I64Or:  case Op::I64Xor:
            case Op::I64Shl: case Op::I64ShrS: case Op::I64ShrU:
            case Op::I64Rotl: case Op::I64Rotr:
            case Op::F32Add: case Op::F32Sub: case Op::F32Mul: case Op::F32Div:
            case Op::F32Min: case Op::F32Max: case Op::F32Copysign:
            case Op::F64Add: case Op::F64Sub: case Op::F64Mul: case Op::F64Div:
            case Op::F64Min: case Op::F64Max: case Op::F64Copysign: {
                st = pop_n(height, ctrls.back(), 2u);
                if (st != Status::Ok) return st;
                if (!ctrls.back().unreachable) height++;
                DecodedInstr ins;
                ins.op = op;
                if (!cf.instrs.push_back(ins)) return Status::ErrOutOfMemory;
                break;
            }

            default:
                return Status::ErrValidation;
        }
    }

    if (!r.eof()) return Status::ErrValidation;
    if (!patches.empty()) return Status::ErrValidation;
    return Status::Ok;
}

} // namespace

Status compile_module(Module& mod) {
    const uint32_t nfuncs = mod.func_type_indices.size();
    if (!mod.compiled.reserve(nfuncs)) return Status::ErrOutOfMemory;
    for (uint32_t i = 0; i < nfuncs; i++) {
        CompiledFunc cf;
        Status st = compile_function(mod, i, cf);
        if (st != Status::Ok) return st;
        if (!mod.compiled.push_back(static_cast<CompiledFunc&&>(cf))) return Status::ErrOutOfMemory;
    }
    return Status::Ok;
}

} // namespace glorp_wasm
