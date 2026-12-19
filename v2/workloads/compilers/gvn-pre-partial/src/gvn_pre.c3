module gvn_pre;

import ir;

const uint MAX_VNS = 128;

struct ExprDesc {
    ir::Op op;
    short vn0;
    short vn1;
    int imm;
    float f_imm;
    bool is_hoistable;
}

struct PreStats {
    uint num_vns;
    uint hoisted_exprs;
    uint phis_inserted;
    uint crit_edges_split;
    uint eliminated_exprs;
}

struct PreState {
    ExprDesc[MAX_VNS] exprs;
    uint num_vns;
    short[ir::MAX_VALS] val_vn;

    // Bitsets up to 128 value numbers (ulong[2]) per block
    ulong[2][ir::MAX_BLKS] exp_gen;
    ulong[2][ir::MAX_BLKS] antic_in;
    ulong[2][ir::MAX_BLKS] antic_out;
    ulong[2][ir::MAX_BLKS] defined_in;

    // Concrete leader value ID per (block, vn) or -1
    short[MAX_VNS][ir::MAX_BLKS] leader;
}

fn short intersect_dom(ir::Function* f, short b1, short b2) {
    short f1 = b1;
    short f2 = b2;
    uint guard = 0;
    while (f1 != f2 && guard < 64) {
        guard++;
        while (f1 > f2) {
            short id = f.blks[f1].idom;
            if (id < 0 || id == f1) break;
            f1 = id;
        }
        while (f2 > f1) {
            short id = f.blks[f2].idom;
            if (id < 0 || id == f2) break;
            f2 = id;
        }
    }
    return f1;
}

fn bool dominates(ir::Function* f, short dom, short node) {
    short cur = node;
    uint guard = 0;
    while (cur >= 0 && guard < 64) {
        if (cur == dom) return true;
        if (cur == 0) break;
        cur = f.blks[cur].idom;
        guard++;
    }
    return false;
}

fn void compute_dominators(ir::Function* f) {
    for (uint b = 0; b < f.num_blks; b++) {
        f.blks[b].idom = -1;
    }
    f.blks[0].idom = 0;

    bool changed = true;
    uint iter = 0;
    while (changed && iter < 32) {
        changed = false;
        iter++;
        for (uint b = 1; b < f.num_blks; b++) {
            ir::Block* blk = &f.blks[b];
            short new_idom = -1;
            for (char k = 0; k < blk.num_preds; k++) {
                short p = blk.preds[k];
                if (p >= 0 && f.blks[p].idom >= 0) {
                    if (new_idom < 0) {
                        new_idom = p;
                    } else {
                        new_idom = intersect_dom(f, p, new_idom);
                    }
                }
            }
            if (new_idom >= 0 && new_idom != blk.idom) {
                blk.idom = new_idom;
                changed = true;
            }
        }
    }
}

fn bool is_commutative(ir::Op op) {
    return op == ir::Op.ADD || op == ir::Op.MUL || op == ir::Op.XOR || op == ir::Op.FADD || op == ir::Op.FMUL;
}

fn bool is_hoistable_op(ir::Op op) {
    return op == ir::Op.ADD || op == ir::Op.SUB || op == ir::Op.MUL || op == ir::Op.XOR ||
           op == ir::Op.FADD || op == ir::Op.FMUL || op == ir::Op.FPTOSI_SAT || op == ir::Op.CMP_LT;
}

fn short intern_expr(PreState* ps, ir::Op op, short vn0, short vn1, int imm, float f_imm) {
    if (is_commutative(op) && vn1 >= 0 && (vn0 < 0 || vn1 < vn0)) {
        short tmp = vn0;
        vn0 = vn1;
        vn1 = tmp;
    }

    for (uint i = 0; i < ps.num_vns; i++) {
        ExprDesc* e = &ps.exprs[i];
        if (e.op == op && e.vn0 == vn0 && e.vn1 == vn1 && e.imm == imm) {
            if (op == ir::Op.CONST_F) {
                uint b0 = *(uint*)&e.f_imm;
                uint b1 = *(uint*)&f_imm;
                if (b0 != b1) continue;
            }
            return (short)i;
        }
    }

    if (ps.num_vns >= MAX_VNS) return 0;
    short id = (short)ps.num_vns;
    ps.num_vns++;
    ps.exprs[id].op = op;
    ps.exprs[id].vn0 = vn0;
    ps.exprs[id].vn1 = vn1;
    ps.exprs[id].imm = imm;
    ps.exprs[id].f_imm = f_imm;
    ps.exprs[id].is_hoistable = is_hoistable_op(op);
    return id;
}

fn short alloc_opaque_vn(PreState* ps, ir::Op op, short tag) {
    if (ps.num_vns >= MAX_VNS) return 0;
    short id = (short)ps.num_vns;
    ps.num_vns++;
    ps.exprs[id].op = op;
    ps.exprs[id].vn0 = -1;
    ps.exprs[id].vn1 = -1;
    ps.exprs[id].imm = (int)tag;
    ps.exprs[id].f_imm = 0.0f;
    ps.exprs[id].is_hoistable = false;
    return id;
}

fn void set_bit(ulong* bs, short vn) {
    if (vn < 0 || (uint)vn >= MAX_VNS) return;
    uint w = (uint)vn >> 6;
    uint b = (uint)vn & 63;
    bs[w] |= (1UL << b);
}

fn bool has_bit(ulong* bs, short vn) {
    if (vn < 0 || (uint)vn >= MAX_VNS) return false;
    uint w = (uint)vn >> 6;
    uint b = (uint)vn & 63;
    return (bs[w] & (1UL << b)) != 0UL;
}

/// Translates a value number `vn` from successor block `succ` back across edge `pred -> succ`
fn short phi_translate_vn(ir::Function* f, PreState* ps, short vn, short pred, short succ, uint depth) {
    if (vn < 0 || depth > 8) return vn;
    ExprDesc* e = &ps.exprs[vn];

    // If `vn` is a PHI defined in `succ`, translate to incoming value's VN from `pred`
    if (e.op == ir::Op.PHI) {
        short phi_val = (short)e.imm;
        if (f.val_def_blk[phi_val] == succ) {
            ir::Inst* pins = &f.insts[f.val_def_inst[phi_val]];
            for (char m = 0; m < pins.phi_cnt; m++) {
                if (pins.phi_blk[m] == pred) {
                    return ps.val_vn[pins.phi_val[m]];
                }
            }
        }
        return vn;
    }

    if (!e.is_hoistable) return vn;

    short t0 = (e.vn0 >= 0) ? phi_translate_vn(f, ps, e.vn0, pred, succ, depth + 1) : -1;
    short t1 = (e.vn1 >= 0) ? phi_translate_vn(f, ps, e.vn1, pred, succ, depth + 1) : -1;
    if (t0 == e.vn0 && t1 == e.vn1) return vn;
    return intern_expr(ps, e.op, t0, t1, e.imm, e.f_imm);
}

fn void phi_translate_set(ir::Function* f, PreState* ps, ulong* src_set, short pred, short succ, ulong* out_set) {
    out_set[0] = 0UL;
    out_set[1] = 0UL;
    for (uint vn = 0; vn < ps.num_vns; vn++) {
        if (!has_bit(src_set, (short)vn)) continue;
        if (!ps.exprs[vn].is_hoistable) continue;
        short tvn = phi_translate_vn(f, ps, (short)vn, pred, succ, 0);
        if (tvn >= 0) {
            set_bit(out_set, tvn);
        }
    }
}

fn void propagate_avail_dom(ir::Function* f, PreState* ps, short b) {
    ir::Block* blk = &f.blks[b];
    if (blk.idom >= 0 && blk.idom != b) {
        for (uint vn = 0; vn < ps.num_vns; vn++) {
            if (ps.leader[b][vn] < 0) {
                ps.leader[b][vn] = ps.leader[blk.idom][vn];
            }
        }
    }
    for (uint k = 0; k < blk.num_insts; k++) {
        ir::Inst* ins = &f.insts[blk.insts[k]];
        if (ins.dead || ins.dst < 0) continue;
        short vn = ps.val_vn[ins.dst];
        if (vn >= 0 && ps.leader[b][vn] < 0) {
            ps.leader[b][vn] = ins.dst;
        }
    }
    for (uint c = 0; c < f.num_blks; c++) {
        if ((short)c != b && f.blks[c].idom == b) {
            propagate_avail_dom(f, ps, (short)c);
        }
    }
}

/// Splits critical edge `pred -> succ` by allocating a fresh landing-pad block `s_new`
fn short split_critical_edge(ir::Function* f, PreState* ps, short pred, short succ) {
    short s_new = ir::new_block(f);
    ir::emit_jmp(f, s_new, succ);

    // Redirect terminator of pred from `succ` to `s_new`
    ir::Block* pb = &f.blks[pred];
    ir::Inst* term = &f.insts[pb.insts[pb.num_insts - 1]];
    if (term.op == ir::Op.JMP && term.t0 == succ) {
        term.t0 = s_new;
    } else if (term.op == ir::Op.BR) {
        if (term.t0 == succ) term.t0 = s_new;
        if (term.t1 == succ) term.t1 = s_new;
    }

    // Update existing PHIs in `succ` referencing `pred` -> `s_new`
    ir::Block* sb = &f.blks[succ];
    for (uint k = 0; k < sb.num_insts; k++) {
        ir::Inst* ins = &f.insts[sb.insts[k]];
        if (ins.op != ir::Op.PHI) continue;
        for (char m = 0; m < ins.phi_cnt; m++) {
            if (ins.phi_blk[m] == pred) {
                ins.phi_blk[m] = s_new;
            }
        }
    }

    // Inherit leaders from pred into s_new
    for (uint vn = 0; vn < MAX_VNS; vn++) {
        ps.leader[s_new][vn] = ps.leader[pred][vn];
    }
    ir::rebuild_cfg_edges(f);
    compute_dominators(f);
    return s_new;
}

/// Emits hoisted instruction for `vn` right before terminator of `blk`
fn short emit_hoisted_in_block(ir::Function* f, PreState* ps, short blk, short vn) {
    ExprDesc* e = &ps.exprs[vn];
    short v0 = (e.vn0 >= 0) ? ps.leader[blk][e.vn0] : -1;
    short v1 = (e.vn1 >= 0) ? ps.leader[blk][e.vn1] : -1;

    short idx = (short)f.num_insts;
    f.num_insts++;
    ir::Inst* ins = &f.insts[idx];
    ins.op = e.op;
    ins.a0 = v0;
    ins.a1 = v1;
    ins.imm = e.imm;
    ins.f_imm = e.f_imm;
    ins.t0 = -1;
    ins.t1 = -1;
    ins.phi_cnt = 0;
    ins.dead = false;
    ins.dst = ir::alloc_val(f, blk, idx);
    ps.val_vn[ins.dst] = vn;
    ps.leader[blk][vn] = ins.dst;

    // Insert before terminator (last instruction in blk)
    ir::Block* b = &f.blks[blk];
    ushort n = b.num_insts;
    if (n > 0) {
        b.insts[n] = b.insts[n - 1];
        b.insts[n - 1] = idx;
    } else {
        b.insts[0] = idx;
    }
    b.num_insts++;
    return ins.dst;
}

fn PreStats run_gvn_pre(ir::Function* f, PreState* ps) {
    PreStats stats;
    stats.num_vns = 0;
    stats.hoisted_exprs = 0;
    stats.phis_inserted = 0;
    stats.crit_edges_split = 0;
    stats.eliminated_exprs = 0;

    ir::rebuild_cfg_edges(f);
    compute_dominators(f);

    ps.num_vns = 0;
    for (uint v = 0; v < ir::MAX_VALS; v++) ps.val_vn[v] = -1;
    for (uint b = 0; b < ir::MAX_BLKS; b++) {
        ps.exp_gen[b][0] = 0UL;
        ps.exp_gen[b][1] = 0UL;
        ps.antic_in[b][0] = 0UL;
        ps.antic_in[b][1] = 0UL;
        ps.antic_out[b][0] = 0UL;
        ps.antic_out[b][1] = 0UL;
        ps.defined_in[b][0] = 0UL;
        ps.defined_in[b][1] = 0UL;
        for (uint vn = 0; vn < MAX_VNS; vn++) ps.leader[b][vn] = -1;
    }

    // 1. Value-number entry args & all instructions
    for (uint i = 0; i < 2; i++) {
        if (f.entry_args[i] >= 0) {
            short vn = alloc_opaque_vn(ps, ir::Op.NOP, f.entry_args[i]);
            ps.val_vn[f.entry_args[i]] = vn;
            ps.leader[0][vn] = f.entry_args[i];
        }
    }

    for (uint b = 0; b < f.num_blks; b++) {
        ir::Block* blk = &f.blks[b];
        for (uint k = 0; k < blk.num_insts; k++) {
            ir::Inst* ins = &f.insts[blk.insts[k]];
            if (ins.dead || ins.dst < 0) continue;

            short vn = -1;
            if (ins.op == ir::Op.CONST_I) {
                vn = intern_expr(ps, ir::Op.CONST_I, -1, -1, ins.imm, 0.0f);
            } else if (ins.op == ir::Op.CONST_F) {
                vn = intern_expr(ps, ir::Op.CONST_F, -1, -1, 0, ins.f_imm);
            } else if (ins.op == ir::Op.PHI) {
                vn = alloc_opaque_vn(ps, ir::Op.PHI, ins.dst);
            } else if (ins.op == ir::Op.COPY) {
                vn = ps.val_vn[ins.a0];
            } else if (is_hoistable_op(ins.op)) {
                short vn0 = (ins.a0 >= 0) ? ps.val_vn[ins.a0] : -1;
                short vn1 = (ins.a1 >= 0) ? ps.val_vn[ins.a1] : -1;
                vn = intern_expr(ps, ins.op, vn0, vn1, ins.imm, ins.f_imm);
                set_bit(&ps.exp_gen[b][0], vn);
            }
            ps.val_vn[ins.dst] = vn;
            set_bit(&ps.defined_in[b][0], vn);
        }
    }

    // 2. Build AVAIL_OUT leaders top-down along dominator tree
    propagate_avail_dom(f, ps, 0);

    // 3. Backward ANTIC fixpoint with phi-translation
    bool changed = true;
    uint iter = 0;
    while (changed && iter < 24) {
        changed = false;
        iter++;
        for (int b = (int)f.num_blks - 1; b >= 0; b--) {
            ir::Block* blk = &f.blks[b];
            ulong[2] new_out = { 0UL, 0UL };
            if (blk.succ0 >= 0 && blk.succ1 < 0) {
                phi_translate_set(f, ps, &ps.antic_in[blk.succ0][0], (short)b, blk.succ0, &new_out[0]);
            } else if (blk.succ0 >= 0 && blk.succ1 >= 0) {
                ulong[2] t0;
                ulong[2] t1;
                phi_translate_set(f, ps, &ps.antic_in[blk.succ0][0], (short)b, blk.succ0, &t0[0]);
                phi_translate_set(f, ps, &ps.antic_in[blk.succ1][0], (short)b, blk.succ1, &t1[0]);
                new_out[0] = t0[0] & t1[0];
                new_out[1] = t0[1] & t1[1];
            }
            ps.antic_out[b][0] = new_out[0];
            ps.antic_out[b][1] = new_out[1];

            ulong[2] new_in;
            new_in[0] = ps.exp_gen[b][0] | (new_out[0] & ~ps.defined_in[b][0]);
            new_in[1] = ps.exp_gen[b][1] | (new_out[1] & ~ps.defined_in[b][1]);
            // Clean: only keep expressions whose operand VNs are valid leaders at entry of b or in exp_gen[b]
            for (uint vn = 0; vn < ps.num_vns; vn++) {
                if (!has_bit(&new_in[0], (short)vn)) continue;
                ExprDesc* e = &ps.exprs[vn];
                if (!e.is_hoistable) continue;
                if (has_bit(&ps.exp_gen[b][0], (short)vn)) continue;
                short dom = (blk.idom >= 0) ? blk.idom : 0;
                bool ok0 = (e.vn0 < 0) || (ps.leader[dom][e.vn0] >= 0) || has_bit(&ps.defined_in[b][0], e.vn0);
                bool ok1 = (e.vn1 < 0) || (ps.leader[dom][e.vn1] >= 0) || has_bit(&ps.defined_in[b][0], e.vn1);
                if (!ok0 || !ok1) {
                    uint w = vn >> 6;
                    uint bit = vn & 63;
                    new_in[w] &= ~(1UL << bit);
                }
            }

            if (new_in[0] != ps.antic_in[b][0] || new_in[1] != ps.antic_in[b][1]) {
                ps.antic_in[b][0] = new_in[0];
                ps.antic_in[b][1] = new_in[1];
                changed = true;
            }
        }
    }

    // 4. Insert hoisted expressions on non-redundant predecessor edges (splitting critical edges)
    ushort orig_blks = f.num_blks;
    for (ushort b = 0; b < orig_blks; b++) {
        ir::Block* blk = &f.blks[b];
        if (blk.num_preds < 2) continue;

        for (uint vn = 0; vn < ps.num_vns; vn++) {
            if (!has_bit(&ps.antic_in[b][0], (short)vn)) continue;
            if (!ps.exprs[vn].is_hoistable) continue;
            if (ps.leader[b][vn] >= 0 && dominates(f, f.val_def_blk[ps.leader[b][vn]], blk.idom >= 0 ? blk.idom : 0)) {
                continue; // Already available before merge!
            }

            // Snapshot original predecessors (since critical-edge split mutates blk.preds)
            char np = blk.num_preds;
            short[4] preds;
            short[4] tvns;
            bool some_avail = false;
            bool all_avail = true;
            bool can_hoist_all = true;

            for (char m = 0; m < np; m++) {
                preds[m] = blk.preds[m];
                tvns[m] = phi_translate_vn(f, ps, (short)vn, preds[m], (short)b, 0);
                if (tvns[m] < 0) {
                    can_hoist_all = false;
                    break;
                }
                if (ps.leader[preds[m]][tvns[m]] >= 0) {
                    some_avail = true;
                } else {
                    all_avail = false;
                    ExprDesc* te = &ps.exprs[tvns[m]];
                    if ((te.vn0 >= 0 && ps.leader[preds[m]][te.vn0] < 0) ||
                        (te.vn1 >= 0 && ps.leader[preds[m]][te.vn1] < 0)) {
                        can_hoist_all = false;
                        break;
                    }
                }
            }

            if (!can_hoist_all || !some_avail || all_avail) continue;

            short[4] eff_preds;
            short[4] eff_vals;
            for (char m = 0; m < np; m++) {
                short p = preds[m];
                if (ps.leader[p][tvns[m]] >= 0) {
                    eff_preds[m] = p;
                    eff_vals[m] = ps.leader[p][tvns[m]];
                } else {
                    // Critical edge check: does predecessor p have >= 2 distinct successors?
                    short target_blk = p;
                    if (f.blks[p].succ0 >= 0 && f.blks[p].succ1 >= 0 && f.blks[p].succ0 != f.blks[p].succ1) {
                        target_blk = split_critical_edge(f, ps, p, (short)b);
                        stats.crit_edges_split++;
                    }
                    eff_preds[m] = target_blk;
                    eff_vals[m] = emit_hoisted_in_block(f, ps, target_blk, tvns[m]);
                    stats.hoisted_exprs++;
                }
            }

            // Insert PHI in merge block b (currently supports 2-pred merge cleanly)
            if (np == 2) {
                short phi_v = ir::add_phi(f, (short)b, eff_preds[0], eff_vals[0], eff_preds[1], eff_vals[1]);
                ps.val_vn[phi_v] = (short)vn;
                ps.leader[b][vn] = phi_v;
                stats.phis_inserted++;
            }
        }
    }

    // Re-propagate leaders after hoisting + phi insertion
    propagate_avail_dom(f, ps, 0);

    // 5. Eliminate now-fully-redundant expressions
    for (uint b = 0; b < f.num_blks; b++) {
        ir::Block* blk = &f.blks[b];
        for (uint k = 0; k < blk.num_insts; k++) {
            ir::Inst* ins = &f.insts[blk.insts[k]];
            if (ins.dead || ins.dst < 0 || !is_hoistable_op(ins.op)) continue;
            short vn = ps.val_vn[ins.dst];
            short lead = (vn >= 0) ? ps.leader[b][vn] : -1;
            if (lead >= 0 && lead != ins.dst) {
                ins.op = ir::Op.COPY;
                ins.a0 = lead;
                ins.a1 = -1;
                stats.eliminated_exprs++;
            }
        }
    }

    stats.num_vns = ps.num_vns;
    return stats;
}
