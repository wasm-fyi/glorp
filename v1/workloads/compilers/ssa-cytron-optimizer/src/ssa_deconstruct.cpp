#include "ssa_deconstruct.hpp"

namespace ssa {

namespace {

struct CopyPair {
    int32_t dst;
    int32_t src;
};

bool block_has_phis(const Function &fn, uint32_t b) {
    if (!fn.blocks[b].reachable) return false;
    for (uint32_t iid : fn.blocks[b].insts) {
        if (!fn.insts[iid].dead && fn.insts[iid].op == Op::Phi) return true;
    }
    return false;
}

void sequentialize_parallel_copies(Function &fn, uint32_t target_bb,
                                   Vec<CopyPair> &copies, DeconstructStats &stats) {
    /* Strip self-copies (x <- x) */
    uint32_t w = 0;
    for (uint32_t i = 0; i < copies.size(); i++) {
        if (copies[i].dst != copies[i].src) copies[w++] = copies[i];
    }
    copies.resize(w);

    while (!copies.empty()) {
        /* Find a copy whose dst is not used as a src by any remaining copy */
        int32_t ready = -1;
        for (uint32_t i = 0; i < copies.size(); i++) {
            int32_t d = copies[i].dst;
            bool blocked = false;
            for (uint32_t j = 0; j < copies.size(); j++) {
                if (copies[j].src == d) { blocked = true; break; }
            }
            if (!blocked) { ready = static_cast<int32_t>(i); break; }
        }

        if (ready >= 0) {
            CopyPair cp = copies[ready];
            copies[ready] = copies.back();
            copies.pop();

            Inst c;
            c.op = Op::Copy;
            c.dst = cp.dst;
            c.lhs = cp.src;
            fn.emit_before_term(target_bb, c);
            stats.phi_copies_emitted++;
        } else {
            /* Pure cycle detected (e.g. a <- b, b <- a): break using a fresh temp! */
            int32_t d0 = copies[0].dst;
            int32_t tmp = static_cast<int32_t>(fn.num_vars++);

            Inst save;
            save.op = Op::Copy;
            save.dst = tmp;
            save.lhs = d0;
            fn.emit_before_term(target_bb, save);
            stats.phi_copies_emitted++;
            stats.cycle_breaks++;

            for (uint32_t j = 0; j < copies.size(); j++) {
                if (copies[j].src == d0) copies[j].src = tmp;
            }
        }
    }
}

} // namespace

DeconstructStats deconstruct_ssa(Function &fn) {
    DeconstructStats stats;

    /* 1. Split any critical edge (P with >= 2 distinct successors -> S with phis) */
    uint32_t orig_nb = fn.blocks.size();
    for (uint32_t s = 0; s < orig_nb; s++) {
        if (!block_has_phis(fn, s)) continue;

        /* Snapshot preds of s since splitting mutates preds */
        Vec<uint32_t> preds = fn.blocks[s].preds;
        for (uint32_t p : preds) {
            if (!fn.blocks[p].reachable) continue;
            if (fn.blocks[p].insts.empty()) continue;
            Inst &term = fn.insts[fn.blocks[p].insts.back()];
            if (term.op == Op::Branch && term.target_t != term.target_f) {
                /* Split edge p -> s by inserting trampoline block T */
                uint32_t t_bb = fn.add_block();
                Inst jmp;
                jmp.op = Op::Jump;
                jmp.target_t = s;
                fn.emit(t_bb, jmp);

                /* Redirect branch target in p from s to t_bb */
                Inst &p_term = fn.insts[fn.blocks[p].insts.back()];
                if (p_term.target_t == s) p_term.target_t = t_bb;
                if (p_term.target_f == s) p_term.target_f = t_bb;

                /* Update phi incoming pred_bb in s from p to t_bb */
                for (uint32_t iid : fn.blocks[s].insts) {
                    Inst &in = fn.insts[iid];
                    if (in.dead || in.op != Op::Phi) continue;
                    for (auto &pa : in.phi_args) {
                        if (pa.pred_bb == p) pa.pred_bb = t_bb;
                    }
                }
                stats.critical_edges_split++;
            }
        }
    }

    fn.rebuild_cfg_edges();

    /* 2. For every phi-bearing block S and each predecessor P, collect & emit parallel copies */
    uint32_t nb = fn.blocks.size();
    for (uint32_t s = 0; s < nb; s++) {
        if (!block_has_phis(fn, s)) continue;

        for (uint32_t p : fn.blocks[s].preds) {
            if (!fn.blocks[p].reachable) continue;
            Vec<CopyPair> copies;
            for (uint32_t iid : fn.blocks[s].insts) {
                const Inst &in = fn.insts[iid];
                if (in.dead || in.op != Op::Phi) continue;
                for (const auto &pa : in.phi_args) {
                    if (pa.pred_bb == p) {
                        copies.push({ in.dst, pa.val });
                        break;
                    }
                }
            }
            if (!copies.empty()) {
                sequentialize_parallel_copies(fn, p, copies, stats);
            }
        }

        /* 3. Remove all Phi instructions in S */
        for (uint32_t iid : fn.blocks[s].insts) {
            if (fn.insts[iid].op == Op::Phi) {
                fn.insts[iid].dead = true;
            }
        }
    }

    fn.compact_dead_insts();
    fn.rebuild_cfg_edges();
    return stats;
}

} // namespace ssa
