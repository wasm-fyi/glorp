#include "sccp.hpp"

namespace ssa {

namespace {

enum class LatKind : uint8_t {
    Top = 0,     /* Undetermined */
    Constant,    /* Known constant int64_t */
    Bottom       /* Overdefined (non-constant) */
};

struct LatVal {
    LatKind kind = LatKind::Top;
    int64_t val = 0;

    static LatVal top() { return { LatKind::Top, 0 }; }
    static LatVal constant(int64_t v) { return { LatKind::Constant, v }; }
    static LatVal bottom() { return { LatKind::Bottom, 0 }; }

    bool operator!=(const LatVal &o) const {
        if (kind != o.kind) return true;
        return kind == LatKind::Constant && val != o.val;
    }
};

LatVal meet(LatVal a, LatVal b) {
    if (a.kind == LatKind::Top) return b;
    if (b.kind == LatKind::Top) return a;
    if (a.kind == LatKind::Bottom || b.kind == LatKind::Bottom) return LatVal::bottom();
    if (a.val == b.val) return a;
    return LatVal::bottom();
}

struct Edge {
    uint32_t from;
    uint32_t to;
};

struct SccpSolver {
    Function &fn;
    Vec<LatVal> lat;
    Vec<bool> block_exec;
    Vec<Vec<uint32_t>> exec_preds; /* exec_preds[to] = list of executable pred blocks */
    Vec<Edge> cfg_wl;
    Vec<uint32_t> ssa_wl;

    SccpSolver(Function &f) : fn(f) {
        lat.assign(fn.num_vars, LatVal::top());
        block_exec.assign(fn.blocks.size(), false);
        exec_preds.resize(fn.blocks.size());
    }

    bool is_edge_exec(uint32_t from, uint32_t to) const {
        return exec_preds[to].contains(from);
    }

    void mark_edge(uint32_t from, uint32_t to) {
        if (!exec_preds[to].contains(from)) {
            exec_preds[to].push(from);
            cfg_wl.push({ from, to });
        }
    }

    void update_lat(int32_t var, LatVal nv) {
        if (var < 0) return;
        uint32_t uv = static_cast<uint32_t>(var);
        LatVal merged = meet(lat[uv], nv);
        if (merged != lat[uv]) {
            lat[uv] = merged;
            for (uint32_t user_iid : fn.uses[uv]) {
                ssa_wl.push(user_iid);
            }
        }
    }

    void visit_phi(const Inst &in) {
        LatVal acc = LatVal::top();
        for (const auto &pa : in.phi_args) {
            if (is_edge_exec(pa.pred_bb, in.block)) {
                acc = meet(acc, lat[pa.val]);
            }
        }
        update_lat(in.dst, acc);
    }

    void visit_inst(const Inst &in) {
        if (in.dead) return;
        if (in.op == Op::Phi) {
            visit_phi(in);
            return;
        }
        switch (in.op) {
            case Op::Param:
            case Op::Load:
                update_lat(in.dst, LatVal::bottom());
                return;
            case Op::Const:
                update_lat(in.dst, LatVal::constant(in.imm));
                return;
            case Op::Copy:
                update_lat(in.dst, lat[in.lhs]);
                return;
            case Op::Store:
            case Op::Ret:
                return;
            case Op::Jump:
                mark_edge(in.block, in.target_t);
                return;
            case Op::Branch: {
                LatVal c = lat[in.lhs];
                if (c.kind == LatKind::Constant) {
                    mark_edge(in.block, (c.val != 0) ? in.target_t : in.target_f);
                } else if (c.kind == LatKind::Bottom) {
                    mark_edge(in.block, in.target_t);
                    mark_edge(in.block, in.target_f);
                }
                return;
            }
            default:
                break;
        }

        if (!is_binary_alu(in.op)) return;

        /* Algebraic identities even when one operand is Bottom */
        if (in.lhs == in.rhs && lat[in.lhs].kind != LatKind::Top) {
            if (in.op == Op::Sub || in.op == Op::Xor || in.op == Op::CmpNe || in.op == Op::CmpLt) {
                update_lat(in.dst, LatVal::constant(0));
                return;
            }
            if (in.op == Op::CmpEq || in.op == Op::CmpLe) {
                update_lat(in.dst, LatVal::constant(1));
                return;
            }
        }

        LatVal a = lat[in.lhs];
        LatVal b = lat[in.rhs];

        if ((in.op == Op::Mul || in.op == Op::And) &&
            ((a.kind == LatKind::Constant && a.val == 0) ||
             (b.kind == LatKind::Constant && b.val == 0))) {
            update_lat(in.dst, LatVal::constant(0));
            return;
        }

        if (a.kind == LatKind::Constant && b.kind == LatKind::Constant) {
            int64_t out = 0;
            if (eval_binary_op(in.op, a.val, b.val, out)) {
                update_lat(in.dst, LatVal::constant(out));
            } else {
                update_lat(in.dst, LatVal::bottom());
            }
        } else if (a.kind == LatKind::Bottom || b.kind == LatKind::Bottom) {
            update_lat(in.dst, LatVal::bottom());
        }
    }

    void solve() {
        /* Seed entry block 0 */
        block_exec[0] = true;
        for (uint32_t iid : fn.blocks[0].insts) {
            visit_inst(fn.insts[iid]);
        }

        while (!cfg_wl.empty() || !ssa_wl.empty()) {
            while (!cfg_wl.empty()) {
                Edge e = cfg_wl.pop();
                bool first_visit = !block_exec[e.to];
                block_exec[e.to] = true;
                for (uint32_t iid : fn.blocks[e.to].insts) {
                    const Inst &in = fn.insts[iid];
                    if (in.dead) continue;
                    if (in.op == Op::Phi) {
                        visit_phi(in);
                    } else if (first_visit) {
                        visit_inst(in);
                    }
                }
            }
            while (!ssa_wl.empty()) {
                uint32_t iid = ssa_wl.pop();
                const Inst &in = fn.insts[iid];
                if (!in.dead && block_exec[in.block]) {
                    visit_inst(in);
                }
            }
        }
    }
};

} // namespace

SccpStats run_sccp(Function &fn) {
    SccpStats stats;
    fn.rebuild_def_use();

    SccpSolver solver(fn);
    solver.solve();

    /* Rewrite instructions & fold constant branches across executable blocks */
    for (uint32_t b = 0; b < fn.blocks.size(); b++) {
        if (!solver.block_exec[b]) {
            if (fn.blocks[b].reachable) {
                fn.blocks[b].reachable = false;
                stats.blocks_pruned++;
                for (uint32_t iid : fn.blocks[b].insts) fn.insts[iid].dead = true;
                fn.blocks[b].insts.clear();
            }
            continue;
        }

        for (uint32_t iid : fn.blocks[b].insts) {
            Inst &in = fn.insts[iid];
            if (in.dead) continue;

            if (in.op == Op::Branch) {
                LatVal c = solver.lat[in.lhs];
                if (c.kind == LatKind::Constant) {
                    uint32_t taken = (c.val != 0) ? in.target_t : in.target_f;
                    in.op = Op::Jump;
                    in.lhs = -1;
                    in.rhs = -1;
                    in.target_t = taken;
                    in.target_f = 0;
                    stats.branches_folded++;
                }
                continue;
            }

            if (in.op == Op::Phi) {
                /* Prune non-executable incoming edges from Phi */
                uint32_t w = 0;
                for (uint32_t i = 0; i < in.phi_args.size(); i++) {
                    if (solver.is_edge_exec(in.phi_args[i].pred_bb, b)) {
                        in.phi_args[w++] = in.phi_args[i];
                    }
                }
                in.phi_args.resize(w);
            }

            if (in.dst >= 0 && in.op != Op::Const && in.op != Op::Param && !has_side_effect(in.op)) {
                LatVal v = solver.lat[in.dst];
                if (v.kind == LatKind::Constant) {
                    in.op = Op::Const;
                    in.lhs = -1;
                    in.rhs = -1;
                    in.imm = v.val;
                    in.phi_args.clear();
                    stats.constants_folded++;
                }
            }
        }
    }

    fn.rebuild_cfg_edges();
    fn.compact_dead_insts();
    fn.rebuild_def_use();
    return stats;
}

} // namespace ssa
