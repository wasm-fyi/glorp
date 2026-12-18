#include "dce.hpp"

namespace ssa {

namespace {

int32_t resolve_repl(Vec<int32_t> &repl, int32_t v) {
    if (v < 0) return -1;
    int32_t root = v;
    while (repl[root] != root) root = repl[root];
    int32_t cur = v;
    while (repl[cur] != root) {
        int32_t nxt = repl[cur];
        repl[cur] = root;
        cur = nxt;
    }
    return root;
}

} // namespace

DceStats run_simplify_and_dce(Function &fn) {
    DceStats stats;

    /* Phase 1: Iterative Copy Propagation & Trivial Phi Simplification */
    Vec<int32_t> repl;
    repl.resize(fn.num_vars);
    for (uint32_t i = 0; i < fn.num_vars; i++) repl[i] = static_cast<int32_t>(i);

    bool changed = true;
    while (changed) {
        changed = false;
        for (uint32_t b = 0; b < fn.blocks.size(); b++) {
            if (!fn.blocks[b].reachable) continue;
            for (uint32_t iid : fn.blocks[b].insts) {
                Inst &in = fn.insts[iid];
                if (in.dead) continue;

                if (in.op == Op::Copy) {
                    int32_t src = resolve_repl(repl, in.lhs);
                    if (src != in.dst) {
                        repl[in.dst] = src;
                        in.dead = true;
                        stats.copies_propagated++;
                        changed = true;
                    }
                } else if (in.op == Op::Phi) {
                    int32_t unique = -1;
                    bool trivial = true;
                    for (auto &pa : in.phi_args) {
                        pa.val = resolve_repl(repl, pa.val);
                        if (pa.val == in.dst) continue; /* self-reference */
                        if (unique == -1) unique = pa.val;
                        else if (unique != pa.val) { trivial = false; break; }
                    }
                    if (trivial && unique != -1) {
                        repl[in.dst] = unique;
                        in.dead = true;
                        stats.phis_simplified++;
                        changed = true;
                    }
                }
            }
        }
    }

    /* Apply replacement map across all live operands */
    for (uint32_t b = 0; b < fn.blocks.size(); b++) {
        if (!fn.blocks[b].reachable) continue;
        for (uint32_t iid : fn.blocks[b].insts) {
            Inst &in = fn.insts[iid];
            if (in.dead) continue;
            if (in.op == Op::Phi) {
                for (auto &pa : in.phi_args) pa.val = resolve_repl(repl, pa.val);
            } else {
                if (in.lhs >= 0) in.lhs = resolve_repl(repl, in.lhs);
                if (in.rhs >= 0) in.rhs = resolve_repl(repl, in.rhs);
            }
        }
    }

    fn.compact_dead_insts();
    fn.rebuild_def_use();

    /* Phase 2: Mark-Sweep Dead Code Elimination over SSA def-use chains */
    Vec<bool> live;
    live.assign(fn.insts.size(), false);
    Vec<uint32_t> worklist;

    for (uint32_t b = 0; b < fn.blocks.size(); b++) {
        if (!fn.blocks[b].reachable) continue;
        for (uint32_t iid : fn.blocks[b].insts) {
            const Inst &in = fn.insts[iid];
            if (!in.dead && has_side_effect(in.op)) {
                live[iid] = true;
                worklist.push(iid);
            }
        }
    }

    auto mark_var_def = [&](int32_t v) {
        if (v < 0 || static_cast<uint32_t>(v) >= fn.num_vars) return;
        int32_t di = fn.def_inst[v];
        if (di >= 0 && !live[di] && !fn.insts[di].dead) {
            live[di] = true;
            worklist.push(static_cast<uint32_t>(di));
        }
    };

    while (!worklist.empty()) {
        uint32_t iid = worklist.pop();
        const Inst &in = fn.insts[iid];
        if (in.op == Op::Phi) {
            for (const auto &pa : in.phi_args) mark_var_def(pa.val);
        } else {
            mark_var_def(in.lhs);
            mark_var_def(in.rhs);
        }
    }

    for (uint32_t b = 0; b < fn.blocks.size(); b++) {
        if (!fn.blocks[b].reachable) continue;
        for (uint32_t iid : fn.blocks[b].insts) {
            Inst &in = fn.insts[iid];
            if (!in.dead && !live[iid]) {
                in.dead = true;
                stats.dead_insts_removed++;
            }
        }
    }

    fn.compact_dead_insts();
    fn.rebuild_def_use();
    return stats;
}

} // namespace ssa
