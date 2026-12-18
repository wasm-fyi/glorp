#include "ssa_construct.hpp"

namespace ssa {

namespace {

/* Backward dataflow liveness over original variables for pruned SSA phi insertion */
Vec<BitSet> compute_live_in(const Function &fn, const DomInfo &dom, uint32_t orig_vars) {
    uint32_t nb = fn.blocks.size();
    Vec<BitSet> use_s, def_s, live_in, live_out;
    use_s.resize(nb);
    def_s.resize(nb);
    live_in.resize(nb);
    live_out.resize(nb);
    for (uint32_t b = 0; b < nb; b++) {
        use_s[b].init(orig_vars);
        def_s[b].init(orig_vars);
        live_in[b].init(orig_vars);
        live_out[b].init(orig_vars);
        if (!dom.reachable[b]) continue;
        for (uint32_t iid : fn.blocks[b].insts) {
            const Inst &in = fn.insts[iid];
            if (in.dead) continue;
            if (in.lhs >= 0 && static_cast<uint32_t>(in.lhs) < orig_vars && !def_s[b].test(in.lhs)) {
                use_s[b].set(in.lhs);
            }
            if (in.rhs >= 0 && static_cast<uint32_t>(in.rhs) < orig_vars && !def_s[b].test(in.rhs)) {
                use_s[b].set(in.rhs);
            }
            if (in.dst >= 0 && static_cast<uint32_t>(in.dst) < orig_vars) {
                def_s[b].set(in.dst);
            }
        }
    }

    BitSet tmp_out, tmp_in;
    tmp_out.init(orig_vars);
    tmp_in.init(orig_vars);

    bool changed = true;
    while (changed) {
        changed = false;
        for (uint32_t ri = dom.rpo.size(); ri > 0; ri--) {
            uint32_t b = dom.rpo[ri - 1];
            tmp_out.clear();
            for (uint32_t s : fn.blocks[b].succs) {
                if (dom.reachable[s]) tmp_out.union_with(live_in[s]);
            }
            if (!(tmp_out == live_out[b])) {
                live_out[b] = tmp_out;
                changed = true;
            }
            tmp_in = live_out[b];
            for (uint32_t w = 0; w < tmp_in.words.size(); w++) {
                tmp_in.words[w] = (tmp_in.words[w] & ~def_s[b].words[w]) | use_s[b].words[w];
            }
            if (!(tmp_in == live_in[b])) {
                live_in[b] = tmp_in;
                changed = true;
            }
        }
    }
    return live_in;
}

struct Renamer {
    Function &fn;
    const DomInfo &dom;
    uint32_t orig_vars;
    uint32_t next_ssa = 0;
    Vec<Vec<int32_t>> stacks;
    int32_t undef_zero_var = -1;

    Renamer(Function &f, const DomInfo &d, uint32_t ov)
        : fn(f), dom(d), orig_vars(ov) {
        stacks.resize(ov);
    }

    int32_t new_version(uint32_t orig_v) {
        int32_t id = static_cast<int32_t>(next_ssa++);
        stacks[orig_v].push(id);
        return id;
    }

    int32_t current_version(int32_t orig_v) {
        if (orig_v < 0) return -1;
        uint32_t uv = static_cast<uint32_t>(orig_v);
        if (uv < orig_vars && !stacks[uv].empty()) {
            return stacks[uv].back();
        }
        /* Lazily materialize a zero constant in entry block if an uninitialized var is read */
        if (undef_zero_var < 0) {
            undef_zero_var = static_cast<int32_t>(next_ssa++);
            Inst z;
            z.op = Op::Const;
            z.dst = undef_zero_var;
            z.imm = 0;
            fn.emit_front(0, z);
        }
        return undef_zero_var;
    }

    void rename_block(uint32_t b) {
        Vec<uint32_t> pushed_vars;

        /* 1. Rename defs of Phi nodes in block b */
        for (uint32_t iid : fn.blocks[b].insts) {
            Inst &in = fn.insts[iid];
            if (in.dead) continue;
            if (in.op == Op::Phi) {
                uint32_t ov = static_cast<uint32_t>(in.phi_orig_var);
                in.dst = new_version(ov);
                pushed_vars.push(ov);
            }
        }

        /* 2. Rename uses then defs of normal instructions in block b */
        for (uint32_t iid : fn.blocks[b].insts) {
            Inst &in = fn.insts[iid];
            if (in.dead || in.op == Op::Phi) continue;
            if (in.lhs >= 0) in.lhs = current_version(in.lhs);
            if (in.rhs >= 0) in.rhs = current_version(in.rhs);
            if (in.dst >= 0) {
                uint32_t ov = static_cast<uint32_t>(in.dst);
                in.dst = new_version(ov);
                pushed_vars.push(ov);
            }
        }

        /* 3. Fill Phi incoming operands for all CFG successors of b */
        for (uint32_t s : fn.blocks[b].succs) {
            if (!dom.reachable[s]) continue;
            for (uint32_t iid : fn.blocks[s].insts) {
                Inst &in = fn.insts[iid];
                if (in.dead || in.op != Op::Phi) continue;
                PhiArg pa;
                pa.pred_bb = b;
                pa.val = current_version(in.phi_orig_var);
                in.phi_args.push(pa);
            }
        }

        /* 4. Recurse on dominator-tree children */
        for (uint32_t child : dom.dom_tree[b]) {
            rename_block(child);
        }

        /* 5. Pop version stacks */
        for (uint32_t ov : pushed_vars) {
            stacks[ov].pop();
        }
    }
};

} // namespace

SsaConstructStats construct_pruned_ssa(Function &fn, const DomInfo &dom) {
    SsaConstructStats stats;
    uint32_t orig_vars = fn.num_vars;
    uint32_t nb = fn.blocks.size();

    /* Mark unreachable blocks explicitly */
    for (uint32_t b = 0; b < nb; b++) {
        fn.blocks[b].reachable = dom.reachable[b];
    }

    /* Step 1: Collect defining blocks per original variable & liveness for pruning */
    Vec<Vec<uint32_t>> def_sites;
    def_sites.resize(orig_vars);
    for (uint32_t b : dom.rpo) {
        for (uint32_t iid : fn.blocks[b].insts) {
            const Inst &in = fn.insts[iid];
            if (in.dead) continue;
            if (in.dst >= 0 && static_cast<uint32_t>(in.dst) < orig_vars) {
                def_sites[in.dst].push_unique(b);
            }
        }
    }

    Vec<BitSet> live_in = compute_live_in(fn, dom, orig_vars);

    /* Step 2: Cytron iterated dominance frontier (DF+) phi insertion with liveness pruning */
    Vec<uint32_t> has_already, in_work;
    has_already.assign(nb, 0);
    in_work.assign(nb, 0);
    uint32_t iter_stamp = 0;
    Vec<uint32_t> worklist;

    for (uint32_t v = 0; v < orig_vars; v++) {
        if (def_sites[v].empty()) continue;
        iter_stamp++;
        worklist.clear();
        for (uint32_t db : def_sites[v]) {
            in_work[db] = iter_stamp;
            worklist.push(db);
        }

        while (!worklist.empty()) {
            uint32_t x = worklist.pop();
            for (uint32_t y : dom.df[x]) {
                if (has_already[y] < iter_stamp) {
                    /* Pruned SSA: only insert Phi if variable v is live on entry to y */
                    if (live_in[y].test(v)) {
                        Inst phi;
                        phi.op = Op::Phi;
                        phi.dst = static_cast<int32_t>(v);
                        phi.phi_orig_var = static_cast<int32_t>(v);
                        fn.emit_front(y, phi);
                        stats.phis_inserted++;
                    }
                    has_already[y] = iter_stamp;
                    if (in_work[y] < iter_stamp) {
                        in_work[y] = iter_stamp;
                        worklist.push(y);
                    }
                }
            }
        }
    }

    /* Step 3: Dominator-tree DFS renaming */
    Renamer ren(fn, dom, orig_vars);
    ren.rename_block(0);
    fn.num_vars = ren.next_ssa;
    stats.ssa_versions = ren.next_ssa;

    fn.rebuild_def_use();
    return stats;
}

bool verify_ssa(const Function &fn, const DomInfo &dom) {
    Vec<int32_t> seen_def;
    seen_def.assign(fn.num_vars, -1);

    /* Check single-definition invariant across all reachable blocks */
    for (uint32_t b : dom.rpo) {
        for (uint32_t iid : fn.blocks[b].insts) {
            const Inst &in = fn.insts[iid];
            if (in.dead) continue;
            if (in.dst >= 0) {
                uint32_t d = static_cast<uint32_t>(in.dst);
                if (d >= fn.num_vars || seen_def[d] != -1) return false;
                seen_def[d] = static_cast<int32_t>(b);
            }
        }
    }

    /* Check dominance invariant for every use (normal and phi incoming edges) */
    for (uint32_t b : dom.rpo) {
        for (uint32_t iid : fn.blocks[b].insts) {
            const Inst &in = fn.insts[iid];
            if (in.dead) continue;
            if (in.op == Op::Phi) {
                for (const auto &pa : in.phi_args) {
                    if (!dom.reachable[pa.pred_bb]) continue;
                    if (pa.val < 0 || static_cast<uint32_t>(pa.val) >= fn.num_vars) return false;
                    int32_t db = seen_def[pa.val];
                    if (db < 0 || !dom.dominates(static_cast<uint32_t>(db), pa.pred_bb)) {
                        return false;
                    }
                }
            } else {
                if (in.lhs >= 0) {
                    int32_t db = seen_def[in.lhs];
                    if (db < 0 || !dom.dominates(static_cast<uint32_t>(db), b)) return false;
                }
                if (in.rhs >= 0) {
                    int32_t db = seen_def[in.rhs];
                    if (db < 0 || !dom.dominates(static_cast<uint32_t>(db), b)) return false;
                }
            }
        }
    }
    return true;
}

} // namespace ssa
