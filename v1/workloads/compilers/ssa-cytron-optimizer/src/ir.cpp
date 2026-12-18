#include "ir.hpp"

namespace ssa {

uint32_t Function::add_block() {
    BasicBlock b;
    b.id = blocks.size();
    blocks.push(static_cast<BasicBlock &&>(b));
    return b.id;
}

void Function::add_edge(uint32_t from, uint32_t to) {
    blocks[from].succs.push_unique(to);
    blocks[to].preds.push_unique(from);
}

void Function::remove_edge(uint32_t from, uint32_t to) {
    auto &s = blocks[from].succs;
    for (uint32_t i = 0; i < s.size(); i++) {
        if (s[i] == to) {
            s[i] = s[s.size() - 1];
            s.pop();
            break;
        }
    }
    auto &p = blocks[to].preds;
    for (uint32_t i = 0; i < p.size(); i++) {
        if (p[i] == from) {
            p[i] = p[p.size() - 1];
            p.pop();
            break;
        }
    }
}

uint32_t Function::emit(uint32_t bb, const Inst &in) {
    Inst c = in;
    c.id = insts.size();
    c.block = bb;
    insts.push(static_cast<Inst &&>(c));
    blocks[bb].insts.push(c.id);
    return c.id;
}

uint32_t Function::emit_front(uint32_t bb, const Inst &in) {
    Inst c = in;
    c.id = insts.size();
    c.block = bb;
    insts.push(static_cast<Inst &&>(c));
    auto &v = blocks[bb].insts;
    v.push(0);
    for (uint32_t i = v.size() - 1; i > 0; i--) v[i] = v[i - 1];
    v[0] = c.id;
    return c.id;
}

uint32_t Function::emit_before_term(uint32_t bb, const Inst &in) {
    Inst c = in;
    c.id = insts.size();
    c.block = bb;
    insts.push(static_cast<Inst &&>(c));
    auto &v = blocks[bb].insts;
    if (!v.empty() && is_terminator(insts[v.back()].op)) {
        uint32_t term = v.back();
        v.back() = c.id;
        v.push(term);
    } else {
        v.push(c.id);
    }
    return c.id;
}

void Function::rebuild_cfg_edges() {
    for (uint32_t b = 0; b < blocks.size(); b++) {
        blocks[b].preds.clear();
        blocks[b].succs.clear();
    }
    for (uint32_t b = 0; b < blocks.size(); b++) {
        if (!blocks[b].reachable) continue;
        auto &v = blocks[b].insts;
        if (v.empty()) continue;
        const Inst &term = insts[v.back()];
        if (term.op == Op::Jump) {
            add_edge(b, term.target_t);
        } else if (term.op == Op::Branch) {
            add_edge(b, term.target_t);
            add_edge(b, term.target_f);
        }
    }
}

void Function::rebuild_def_use() {
    def_inst.assign(num_vars, -1);
    def_block.assign(num_vars, -1);
    uses.clear();
    uses.resize(num_vars);

    for (uint32_t b = 0; b < blocks.size(); b++) {
        if (!blocks[b].reachable) continue;
        for (uint32_t iid : blocks[b].insts) {
            const Inst &in = insts[iid];
            if (in.dead) continue;
            if (in.dst >= 0 && static_cast<uint32_t>(in.dst) < num_vars) {
                def_inst[in.dst] = static_cast<int32_t>(iid);
                def_block[in.dst] = static_cast<int32_t>(b);
            }
            if (in.op == Op::Phi) {
                for (const auto &pa : in.phi_args) {
                    if (pa.val >= 0 && static_cast<uint32_t>(pa.val) < num_vars) {
                        uses[pa.val].push(iid);
                    }
                }
            } else {
                if (in.lhs >= 0 && static_cast<uint32_t>(in.lhs) < num_vars) uses[in.lhs].push(iid);
                if (in.rhs >= 0 && static_cast<uint32_t>(in.rhs) < num_vars && in.rhs != in.lhs) {
                    uses[in.rhs].push(iid);
                }
            }
        }
    }
}

void Function::compact_dead_insts() {
    for (uint32_t b = 0; b < blocks.size(); b++) {
        auto &v = blocks[b].insts;
        uint32_t w = 0;
        for (uint32_t i = 0; i < v.size(); i++) {
            if (!insts[v[i]].dead) v[w++] = v[i];
        }
        v.resize(w);
    }
}

bool eval_binary_op(Op op, int64_t a, int64_t b, int64_t &out) {
    uint64_t ua = static_cast<uint64_t>(a);
    uint64_t ub = static_cast<uint64_t>(b);
    switch (op) {
        case Op::Add:   out = static_cast<int64_t>(ua + ub); return true;
        case Op::Sub:   out = static_cast<int64_t>(ua - ub); return true;
        case Op::Mul:   out = static_cast<int64_t>(ua * ub); return true;
        case Op::Div:
            if (b == 0 || (a == INT64_MIN && b == -1)) return false;
            out = a / b;
            return true;
        case Op::Mod:
            if (b == 0) return false;
            out = (a == INT64_MIN && b == -1) ? 0 : (a % b);
            return true;
        case Op::And:   out = a & b; return true;
        case Op::Or:    out = a | b; return true;
        case Op::Xor:   out = a ^ b; return true;
        case Op::Shl:   out = static_cast<int64_t>(ua << (ub & 63u)); return true;
        case Op::Shr:   out = a >> (ub & 63u); return true;
        case Op::CmpEq: out = (a == b) ? 1 : 0; return true;
        case Op::CmpNe: out = (a != b) ? 1 : 0; return true;
        case Op::CmpLt: out = (a < b) ? 1 : 0; return true;
        case Op::CmpLe: out = (a <= b) ? 1 : 0; return true;
        default: return false;
    }
}

ExecResult interpret_function(const Function &fn, const int64_t *params, uint32_t nparams) {
    ExecResult res;
    Vec<int64_t> regs;
    regs.assign(fn.num_vars + 4, 0);
    int64_t mem[256];
    for (int i = 0; i < 256; i++) mem[i] = static_cast<int64_t>(i * 7 + 3);

    uint32_t cur_bb = 0;
    uint32_t steps = 0;
    constexpr uint32_t MAX_STEPS = 200000u;

    while (steps < MAX_STEPS) {
        if (cur_bb >= fn.blocks.size()) return res;
        const BasicBlock &bb = fn.blocks[cur_bb];
        bool jumped = false;

        for (uint32_t iid : bb.insts) {
            const Inst &in = fn.insts[iid];
            if (in.dead) continue;
            if (++steps >= MAX_STEPS) return res;

            switch (in.op) {
                case Op::Param: {
                    uint32_t pi = static_cast<uint32_t>(in.imm);
                    regs[in.dst] = (pi < nparams) ? params[pi] : 0;
                    break;
                }
                case Op::Const:
                    regs[in.dst] = in.imm;
                    break;
                case Op::Copy:
                    regs[in.dst] = regs[in.lhs];
                    break;
                case Op::Load: {
                    uint32_t idx = static_cast<uint32_t>(regs[in.lhs]) & 255u;
                    regs[in.dst] = mem[idx];
                    break;
                }
                case Op::Store: {
                    uint32_t idx = static_cast<uint32_t>(regs[in.lhs]) & 255u;
                    mem[idx] = regs[in.rhs];
                    break;
                }
                case Op::Jump:
                    cur_bb = in.target_t;
                    jumped = true;
                    break;
                case Op::Branch:
                    cur_bb = (regs[in.lhs] != 0) ? in.target_t : in.target_f;
                    jumped = true;
                    break;
                case Op::Ret: {
                    res.ok = true;
                    res.ret_val = (in.lhs >= 0) ? regs[in.lhs] : 0;
                    res.mem_hash = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), mem, sizeof(mem));
                    res.steps = steps;
                    return res;
                }
                case Op::Phi:
                    return res; /* Phis must be deconstructed before interpretation */
                default: {
                    int64_t val = 0;
                    if (!eval_binary_op(in.op, regs[in.lhs], regs[in.rhs], val)) return res;
                    regs[in.dst] = val;
                    break;
                }
            }
            if (jumped) break;
        }
        if (!jumped) return res;
    }
    return res;
}

static void push_u32(Vec<uint8_t> &out, uint32_t v) {
    out.push(static_cast<uint8_t>(v & 0xff));
    out.push(static_cast<uint8_t>((v >> 8) & 0xff));
    out.push(static_cast<uint8_t>((v >> 16) & 0xff));
    out.push(static_cast<uint8_t>((v >> 24) & 0xff));
}

static void push_u64(Vec<uint8_t> &out, uint64_t v) {
    push_u32(out, static_cast<uint32_t>(v & 0xffffffffu));
    push_u32(out, static_cast<uint32_t>(v >> 32));
}

void serialize_function(const Function &fn, Vec<uint8_t> &out) {
    push_u32(out, fn.id);
    push_u32(out, fn.num_vars);
    for (uint32_t b = 0; b < fn.blocks.size(); b++) {
        if (!fn.blocks[b].reachable) continue;
        push_u32(out, b);
        push_u32(out, fn.blocks[b].insts.size());
        for (uint32_t iid : fn.blocks[b].insts) {
            const Inst &in = fn.insts[iid];
            if (in.dead) continue;
            out.push(static_cast<uint8_t>(in.op));
            push_u32(out, static_cast<uint32_t>(in.dst));
            push_u32(out, static_cast<uint32_t>(in.lhs));
            push_u32(out, static_cast<uint32_t>(in.rhs));
            if (in.op == Op::Const || in.op == Op::Param) {
                push_u64(out, static_cast<uint64_t>(in.imm));
            } else if (in.op == Op::Jump) {
                push_u32(out, in.target_t);
            } else if (in.op == Op::Branch) {
                push_u32(out, in.target_t);
                push_u32(out, in.target_f);
            }
        }
    }
}

} // namespace ssa
