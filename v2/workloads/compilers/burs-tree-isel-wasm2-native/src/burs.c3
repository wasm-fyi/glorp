module burs;

import ir;
import rules;
import machine;

struct DPState {
    uint[rules::NUM_NTS] cost;
    RuleId[rules::NUM_NTS] rule;
    int materialized_reg; // >= 0 if DAG shared node already materialized into a vreg
}

struct BursCtx {
    DPState[ir::MAX_IR_NODES] dp;
    bool[ir::MAX_IR_NODES] visited;
}

fn void consider(DPState* st, Nt nt, uint c, RuleId r) @inline {
    if (c < st.cost[(usz)nt]) {
        st.cost[(usz)nt] = c;
        st.rule[(usz)nt] = r;
    }
}

fn uint cost_of(BursCtx* ctx, int node_id, Nt nt) @inline {
    if (node_id < 0) return rules::INF_COST;
    return ctx.dp[node_id].cost[(usz)nt];
}

fn void close_chains(DPState* st, bool is_shared_cse) {
    bool changed = true;
    while (changed) {
        changed = false;
        for (usz i = 0; i < rules::CHAIN_RULES.len; i++) {
            ChainRule cr = rules::CHAIN_RULES[i];
            // Shared DAG nodes (ref_count > 1) must not fold across non-REG addressing/mem chains
            if (is_shared_cse && (cr.target == Nt.ADDR || cr.target == Nt.BASE_IDX || cr.target == Nt.MEM)) {
                continue;
            }
            uint sc = st.cost[(usz)cr.source];
            if (sc < rules::INF_COST) {
                uint nc = sc + cr.cost;
                if (nc < st.cost[(usz)cr.target]) {
                    st.cost[(usz)cr.target] = nc;
                    st.rule[(usz)cr.target] = cr.rule;
                    changed = true;
                }
            }
        }
    }
}

fn void label_node(BursCtx* ctx, IRModule* m, int id) {
    if (id < 0 || ctx.visited[id]) return;
    ctx.visited[id] = true;

    IRNode* n = &m.nodes[id];
    label_node(ctx, m, n.left);
    label_node(ctx, m, n.right);
    label_node(ctx, m, n.third);

    DPState* st = &ctx.dp[id];
    for (usz k = 0; k < rules::NUM_NTS; k++) {
        st.cost[k] = rules::INF_COST;
        st.rule[k] = RuleId.NONE;
    }
    st.materialized_reg = -1;

    bool is_shared = (n.ref_count > 1);
    int l = n.left;
    int r = n.right;
    int t = n.third;

    switch (n.op) {
        case IROp.CONST: {
            consider(st, Nt.IMM, 0, RuleId.R_IMM_CONST);
            consider(st, Nt.DISP, 0, RuleId.R_DISP_CONST);
            if (n.imm >= 1 && n.imm <= 3) {
                consider(st, Nt.SHIFT_IMM, 0, RuleId.R_SHIFT_CONST);
            }
        }
        case IROp.ARG:
            consider(st, Nt.REG, 0, RuleId.R_REG_ARG);
        case IROp.LOCAL_ADDR:
            consider(st, Nt.ADDR, 0, RuleId.R_ADDR_LOCAL);
        case IROp.ADD: {
            uint c_lr = cost_of(ctx, l, Nt.REG);
            uint c_rr = cost_of(ctx, r, Nt.REG);
            uint c_li = cost_of(ctx, l, Nt.IMM);
            uint c_ri = cost_of(ctx, r, Nt.IMM);
            uint c_ld = cost_of(ctx, l, Nt.DISP);
            uint c_rd = cost_of(ctx, r, Nt.DISP);
            uint c_lm = cost_of(ctx, l, Nt.MEM);
            uint c_rm = cost_of(ctx, r, Nt.MEM);
            uint c_lb = cost_of(ctx, l, Nt.BASE_IDX);
            uint c_rb = cost_of(ctx, r, Nt.BASE_IDX);

            // Standard ALU ADD forms
            if (c_lr < rules::INF_COST && c_rr < rules::INF_COST) {
                consider(st, Nt.REG, c_lr + c_rr + 1, RuleId.R_REG_ADD_RR);
            }
            if (c_lr < rules::INF_COST && c_ri < rules::INF_COST) {
                consider(st, Nt.REG, c_lr + c_ri + 1, RuleId.R_REG_ADD_RI);
            }
            if (c_li < rules::INF_COST && c_rr < rules::INF_COST) {
                consider(st, Nt.REG, c_li + c_rr + 1, RuleId.R_REG_ADD_IR);
            }
            if (c_lr < rules::INF_COST && c_rm < rules::INF_COST && m.nodes[r].ref_count == 1) {
                consider(st, Nt.REG, c_lr + c_rm + 3, RuleId.R_REG_ADD_RM);
            }
            if (c_lm < rules::INF_COST && c_rr < rules::INF_COST && m.nodes[l].ref_count == 1) {
                consider(st, Nt.REG, c_lm + c_rr + 3, RuleId.R_REG_ADD_MR);
            }

            // Addressing mode & LEA tree patterns (only fold interior nodes if single-use or non-shared)
            if (!is_shared) {
                if (c_lr < rules::INF_COST && c_rd < rules::INF_COST) {
                    consider(st, Nt.ADDR, c_lr + c_rd, RuleId.R_ADDR_REG_DISP);
                }
                if (c_ld < rules::INF_COST && c_rr < rules::INF_COST) {
                    consider(st, Nt.ADDR, c_ld + c_rr, RuleId.R_ADDR_DISP_REG);
                }
                if (c_lb < rules::INF_COST && c_rd < rules::INF_COST) {
                    consider(st, Nt.ADDR, c_lb + c_rd, RuleId.R_ADDR_BASEIDX_DISP);
                }
                if (c_ld < rules::INF_COST && c_rb < rules::INF_COST) {
                    consider(st, Nt.ADDR, c_ld + c_rb, RuleId.R_ADDR_DISP_BASEIDX);
                }
                if (m.nodes[l].op == IROp.LOCAL_ADDR && m.nodes[l].ref_count == 1 && c_rd < rules::INF_COST) {
                    consider(st, Nt.ADDR, c_rd, RuleId.R_ADDR_LOCAL_DISP);
                }

                // Scaled index: base + SHL(idx, 1..3)
                if (m.nodes[r].op == IROp.SHL && m.nodes[r].ref_count == 1) {
                    int idx_n = m.nodes[r].left;
                    int sh_n = m.nodes[r].right;
                    uint c_idx = cost_of(ctx, idx_n, Nt.REG);
                    uint c_sh = cost_of(ctx, sh_n, Nt.SHIFT_IMM);
                    if (c_lr < rules::INF_COST && c_idx < rules::INF_COST && c_sh < rules::INF_COST) {
                        consider(st, Nt.BASE_IDX, c_lr + c_idx + c_sh, RuleId.R_BASEIDX_ADD_SHL);
                    }
                }
                if (m.nodes[l].op == IROp.SHL && m.nodes[l].ref_count == 1) {
                    int idx_n = m.nodes[l].left;
                    int sh_n = m.nodes[l].right;
                    uint c_idx = cost_of(ctx, idx_n, Nt.REG);
                    uint c_sh = cost_of(ctx, sh_n, Nt.SHIFT_IMM);
                    if (c_rr < rules::INF_COST && c_idx < rules::INF_COST && c_sh < rules::INF_COST) {
                        consider(st, Nt.BASE_IDX, c_rr + c_idx + c_sh, RuleId.R_BASEIDX_SHL_ADD);
                    }
                }
            }
        }
        case IROp.SUB: {
            uint c_lr = cost_of(ctx, l, Nt.REG);
            uint c_rr = cost_of(ctx, r, Nt.REG);
            uint c_ri = cost_of(ctx, r, Nt.IMM);
            uint c_rd = cost_of(ctx, r, Nt.DISP);
            uint c_rm = cost_of(ctx, r, Nt.MEM);
            if (c_lr < rules::INF_COST && c_rr < rules::INF_COST) {
                consider(st, Nt.REG, c_lr + c_rr + 1, RuleId.R_REG_SUB_RR);
            }
            if (c_lr < rules::INF_COST && c_ri < rules::INF_COST) {
                consider(st, Nt.REG, c_lr + c_ri + 1, RuleId.R_REG_SUB_RI);
            }
            if (c_lr < rules::INF_COST && c_rm < rules::INF_COST && m.nodes[r].ref_count == 1) {
                consider(st, Nt.REG, c_lr + c_rm + 3, RuleId.R_REG_SUB_RM);
            }
            if (!is_shared && c_lr < rules::INF_COST && c_rd < rules::INF_COST) {
                consider(st, Nt.ADDR, c_lr + c_rd, RuleId.R_ADDR_SUB_DISP);
            }
        }
        case IROp.MUL: {
            uint c_lr = cost_of(ctx, l, Nt.REG);
            uint c_rr = cost_of(ctx, r, Nt.REG);
            uint c_ri = cost_of(ctx, r, Nt.IMM);
            if (c_lr < rules::INF_COST && c_rr < rules::INF_COST) {
                consider(st, Nt.REG, c_lr + c_rr + 3, RuleId.R_REG_MUL_RR);
            }
            if (c_lr < rules::INF_COST && c_ri < rules::INF_COST) {
                consider(st, Nt.REG, c_lr + c_ri + 3, RuleId.R_REG_MUL_RI);
            }
        }
        case IROp.SHL: {
            uint c_lr = cost_of(ctx, l, Nt.REG);
            uint c_ri = cost_of(ctx, r, Nt.IMM);
            if (c_lr < rules::INF_COST && c_ri < rules::INF_COST) {
                consider(st, Nt.REG, c_lr + c_ri + 1, RuleId.R_REG_SHL_RI);
            }
        }
        case IROp.AND: {
            uint c_lr = cost_of(ctx, l, Nt.REG);
            uint c_rr = cost_of(ctx, r, Nt.REG);
            uint c_ri = cost_of(ctx, r, Nt.IMM);
            uint c_rm = cost_of(ctx, r, Nt.MEM);
            if (c_lr < rules::INF_COST && c_rr < rules::INF_COST) consider(st, Nt.REG, c_lr + c_rr + 1, RuleId.R_REG_AND_RR);
            if (c_lr < rules::INF_COST && c_ri < rules::INF_COST) consider(st, Nt.REG, c_lr + c_ri + 1, RuleId.R_REG_AND_RI);
            if (c_lr < rules::INF_COST && c_rm < rules::INF_COST && m.nodes[r].ref_count == 1) {
                consider(st, Nt.REG, c_lr + c_rm + 3, RuleId.R_REG_AND_RM);
            }
        }
        case IROp.OR: {
            uint c_lr = cost_of(ctx, l, Nt.REG);
            uint c_rr = cost_of(ctx, r, Nt.REG);
            uint c_ri = cost_of(ctx, r, Nt.IMM);
            uint c_rm = cost_of(ctx, r, Nt.MEM);
            if (c_lr < rules::INF_COST && c_rr < rules::INF_COST) consider(st, Nt.REG, c_lr + c_rr + 1, RuleId.R_REG_OR_RR);
            if (c_lr < rules::INF_COST && c_ri < rules::INF_COST) consider(st, Nt.REG, c_lr + c_ri + 1, RuleId.R_REG_OR_RI);
            if (c_lr < rules::INF_COST && c_rm < rules::INF_COST && m.nodes[r].ref_count == 1) {
                consider(st, Nt.REG, c_lr + c_rm + 3, RuleId.R_REG_OR_RM);
            }
        }
        case IROp.XOR: {
            uint c_lr = cost_of(ctx, l, Nt.REG);
            uint c_rr = cost_of(ctx, r, Nt.REG);
            uint c_ri = cost_of(ctx, r, Nt.IMM);
            uint c_rm = cost_of(ctx, r, Nt.MEM);
            if (c_lr < rules::INF_COST && c_rr < rules::INF_COST) consider(st, Nt.REG, c_lr + c_rr + 1, RuleId.R_REG_XOR_RR);
            if (c_lr < rules::INF_COST && c_ri < rules::INF_COST) consider(st, Nt.REG, c_lr + c_ri + 1, RuleId.R_REG_XOR_RI);
            if (c_lr < rules::INF_COST && c_rm < rules::INF_COST && m.nodes[r].ref_count == 1) {
                consider(st, Nt.REG, c_lr + c_rm + 3, RuleId.R_REG_XOR_RM);
            }
        }
        case IROp.LOAD: {
            uint c_la = cost_of(ctx, l, Nt.ADDR);
            if (c_la < rules::INF_COST) {
                if (!is_shared) consider(st, Nt.MEM, c_la, RuleId.R_MEM_LOAD);
                consider(st, Nt.REG, c_la + 3, RuleId.R_REG_LOAD_ADDR);
            }
        }
        case IROp.STORE: {
            uint c_la = cost_of(ctx, l, Nt.ADDR);
            uint c_rr = cost_of(ctx, r, Nt.REG);
            uint c_ri = cost_of(ctx, r, Nt.IMM);
            if (c_la < rules::INF_COST && c_rr < rules::INF_COST) {
                consider(st, Nt.STMT, c_la + c_rr + 3, RuleId.R_STMT_STORE_RR);
            }
            if (c_la < rules::INF_COST && c_ri < rules::INF_COST) {
                consider(st, Nt.STMT, c_la + c_ri + 3, RuleId.R_STMT_STORE_RI);
            }
        }
        case IROp.CMP_EQ: {
            uint c_lr = cost_of(ctx, l, Nt.REG);
            uint c_rr = cost_of(ctx, r, Nt.REG);
            uint c_ri = cost_of(ctx, r, Nt.IMM);
            if (c_lr < rules::INF_COST && c_rr < rules::INF_COST) consider(st, Nt.CC, c_lr + c_rr + 1, RuleId.R_CC_EQ_RR);
            if (c_lr < rules::INF_COST && c_ri < rules::INF_COST) consider(st, Nt.CC, c_lr + c_ri + 1, RuleId.R_CC_EQ_RI);
        }
        case IROp.CMP_LT: {
            uint c_lr = cost_of(ctx, l, Nt.REG);
            uint c_rr = cost_of(ctx, r, Nt.REG);
            uint c_ri = cost_of(ctx, r, Nt.IMM);
            if (c_lr < rules::INF_COST && c_rr < rules::INF_COST) consider(st, Nt.CC, c_lr + c_rr + 1, RuleId.R_CC_LT_RR);
            if (c_lr < rules::INF_COST && c_ri < rules::INF_COST) consider(st, Nt.CC, c_lr + c_ri + 1, RuleId.R_CC_LT_RI);
        }
        case IROp.SELECT: {
            uint c_cc = cost_of(ctx, t, Nt.CC);
            uint c_lr = cost_of(ctx, l, Nt.REG);
            uint c_rr = cost_of(ctx, r, Nt.REG);
            if (c_cc < rules::INF_COST && c_lr < rules::INF_COST && c_rr < rules::INF_COST) {
                consider(st, Nt.REG, c_cc + c_lr + c_rr + 2, RuleId.R_REG_SELECT);
            }
        }
    }

    close_chains(st, is_shared);
}

fn AddrMode reduce_base_idx(BursCtx* ctx, IRModule* m, MachineSeq* ms, int id) {
    RuleId r = ctx.dp[id].rule[(usz)Nt.BASE_IDX];
    IRNode* n = &m.nodes[id];
    AddrMode am = { .base_reg = -1, .idx_reg = -1, .scale = 1, .disp = 0 };
    if (r == RuleId.R_BASEIDX_ADD_SHL) {
        am.base_reg = reduce_reg(ctx, m, ms, n.left);
        int sh_node = n.right;
        am.idx_reg = reduce_reg(ctx, m, ms, m.nodes[sh_node].left);
        am.scale = 1u << (uint)m.nodes[m.nodes[sh_node].right].imm;
    } else if (r == RuleId.R_BASEIDX_SHL_ADD) {
        am.base_reg = reduce_reg(ctx, m, ms, n.right);
        int sh_node = n.left;
        am.idx_reg = reduce_reg(ctx, m, ms, m.nodes[sh_node].left);
        am.scale = 1u << (uint)m.nodes[m.nodes[sh_node].right].imm;
    }
    return am;
}

fn AddrMode reduce_addr(BursCtx* ctx, IRModule* m, MachineSeq* ms, int id) {
    RuleId r = ctx.dp[id].rule[(usz)Nt.ADDR];
    IRNode* n = &m.nodes[id];
    AddrMode am = { .base_reg = -1, .idx_reg = -1, .scale = 1, .disp = 0 };

    switch (r) {
        case RuleId.R_ADDR_LOCAL:
            am.disp = n.imm;
        case RuleId.R_ADDR_FROM_REG:
            am.base_reg = reduce_reg(ctx, m, ms, id);
        case RuleId.R_ADDR_FROM_BASE_IDX:
            am = reduce_base_idx(ctx, m, ms, id);
        case RuleId.R_ADDR_REG_DISP:
            am.base_reg = reduce_reg(ctx, m, ms, n.left);
            am.disp = m.nodes[n.right].imm;
        case RuleId.R_ADDR_DISP_REG:
            am.base_reg = reduce_reg(ctx, m, ms, n.right);
            am.disp = m.nodes[n.left].imm;
        case RuleId.R_ADDR_SUB_DISP:
            am.base_reg = reduce_reg(ctx, m, ms, n.left);
            am.disp = -m.nodes[n.right].imm;
        case RuleId.R_ADDR_BASEIDX_DISP:
            am = reduce_base_idx(ctx, m, ms, n.left);
            am.disp = m.nodes[n.right].imm;
        case RuleId.R_ADDR_DISP_BASEIDX:
            am = reduce_base_idx(ctx, m, ms, n.right);
            am.disp = m.nodes[n.left].imm;
        case RuleId.R_ADDR_LOCAL_DISP:
            am.disp = m.nodes[n.left].imm + m.nodes[n.right].imm;
        default:
            am.base_reg = reduce_reg(ctx, m, ms, id);
    }
    return am;
}

fn void reduce_cc(BursCtx* ctx, IRModule* m, MachineSeq* ms, int id) {
    RuleId r = ctx.dp[id].rule[(usz)Nt.CC];
    IRNode* n = &m.nodes[id];
    int lhs = reduce_reg(ctx, m, ms, n.left);
    switch (r) {
        case RuleId.R_CC_EQ_RR: {
            int rhs = reduce_reg(ctx, m, ms, n.right);
            machine::mseq_emit(ms, { .op = MOp.CMP_EQ_R, .src1 = lhs, .src2 = rhs });
        }
        case RuleId.R_CC_EQ_RI:
            machine::mseq_emit(ms, { .op = MOp.CMP_EQ_I, .src1 = lhs, .imm = m.nodes[n.right].imm });
        case RuleId.R_CC_LT_RR: {
            int rhs = reduce_reg(ctx, m, ms, n.right);
            machine::mseq_emit(ms, { .op = MOp.CMP_LT_R, .src1 = lhs, .src2 = rhs });
        }
        case RuleId.R_CC_LT_RI:
            machine::mseq_emit(ms, { .op = MOp.CMP_LT_I, .src1 = lhs, .imm = m.nodes[n.right].imm });
        default: {}
    }
}

fn int reduce_reg(BursCtx* ctx, IRModule* m, MachineSeq* ms, int id) {
    if (ctx.dp[id].materialized_reg >= 0) {
        return ctx.dp[id].materialized_reg;
    }

    RuleId r = ctx.dp[id].rule[(usz)Nt.REG];
    IRNode* n = &m.nodes[id];
    int dst = -1;

    switch (r) {
        case RuleId.R_REG_ARG:
            dst = (int)n.imm;
        case RuleId.R_REG_FROM_IMM: {
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.MOVI, .dst = dst, .imm = n.imm });
        }
        case RuleId.R_REG_FROM_ADDR: {
            AddrMode am = reduce_addr(ctx, m, ms, id);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.LEA, .dst = dst, .addr = am });
        }
        case RuleId.R_REG_FROM_MEM:
        case RuleId.R_REG_LOAD_ADDR: {
            AddrMode am = reduce_addr(ctx, m, ms, n.left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.LOAD, .dst = dst, .addr = am });
        }
        case RuleId.R_REG_ADD_RR: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            int s2 = reduce_reg(ctx, m, ms, n.right);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.ADD_R, .dst = dst, .src1 = s1, .src2 = s2 });
        }
        case RuleId.R_REG_ADD_RI: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.ADD_I, .dst = dst, .src1 = s1, .imm = m.nodes[n.right].imm });
        }
        case RuleId.R_REG_ADD_IR: {
            int s1 = reduce_reg(ctx, m, ms, n.right);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.ADD_I, .dst = dst, .src1 = s1, .imm = m.nodes[n.left].imm });
        }
        case RuleId.R_REG_ADD_RM: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            AddrMode am = reduce_addr(ctx, m, ms, m.nodes[n.right].left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.ADD_M, .dst = dst, .src1 = s1, .addr = am });
        }
        case RuleId.R_REG_ADD_MR: {
            int s1 = reduce_reg(ctx, m, ms, n.right);
            AddrMode am = reduce_addr(ctx, m, ms, m.nodes[n.left].left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.ADD_M, .dst = dst, .src1 = s1, .addr = am });
        }
        case RuleId.R_REG_SUB_RR: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            int s2 = reduce_reg(ctx, m, ms, n.right);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.SUB_R, .dst = dst, .src1 = s1, .src2 = s2 });
        }
        case RuleId.R_REG_SUB_RI: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.SUB_I, .dst = dst, .src1 = s1, .imm = m.nodes[n.right].imm });
        }
        case RuleId.R_REG_SUB_RM: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            AddrMode am = reduce_addr(ctx, m, ms, m.nodes[n.right].left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.SUB_M, .dst = dst, .src1 = s1, .addr = am });
        }
        case RuleId.R_REG_MUL_RR: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            int s2 = reduce_reg(ctx, m, ms, n.right);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.MUL_R, .dst = dst, .src1 = s1, .src2 = s2 });
        }
        case RuleId.R_REG_MUL_RI: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.MUL_I, .dst = dst, .src1 = s1, .imm = m.nodes[n.right].imm });
        }
        case RuleId.R_REG_SHL_RI: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.SHL_I, .dst = dst, .src1 = s1, .imm = m.nodes[n.right].imm });
        }
        case RuleId.R_REG_AND_RR: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            int s2 = reduce_reg(ctx, m, ms, n.right);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.AND_R, .dst = dst, .src1 = s1, .src2 = s2 });
        }
        case RuleId.R_REG_AND_RI: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.AND_I, .dst = dst, .src1 = s1, .imm = m.nodes[n.right].imm });
        }
        case RuleId.R_REG_AND_RM: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            AddrMode am = reduce_addr(ctx, m, ms, m.nodes[n.right].left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.AND_M, .dst = dst, .src1 = s1, .addr = am });
        }
        case RuleId.R_REG_OR_RR: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            int s2 = reduce_reg(ctx, m, ms, n.right);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.OR_R, .dst = dst, .src1 = s1, .src2 = s2 });
        }
        case RuleId.R_REG_OR_RI: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.OR_I, .dst = dst, .src1 = s1, .imm = m.nodes[n.right].imm });
        }
        case RuleId.R_REG_OR_RM: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            AddrMode am = reduce_addr(ctx, m, ms, m.nodes[n.right].left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.OR_M, .dst = dst, .src1 = s1, .addr = am });
        }
        case RuleId.R_REG_XOR_RR: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            int s2 = reduce_reg(ctx, m, ms, n.right);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.XOR_R, .dst = dst, .src1 = s1, .src2 = s2 });
        }
        case RuleId.R_REG_XOR_RI: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.XOR_I, .dst = dst, .src1 = s1, .imm = m.nodes[n.right].imm });
        }
        case RuleId.R_REG_XOR_RM: {
            int s1 = reduce_reg(ctx, m, ms, n.left);
            AddrMode am = reduce_addr(ctx, m, ms, m.nodes[n.right].left);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.XOR_M, .dst = dst, .src1 = s1, .addr = am });
        }
        case RuleId.R_REG_SELECT: {
            int vt = reduce_reg(ctx, m, ms, n.left);
            int vf = reduce_reg(ctx, m, ms, n.right);
            reduce_cc(ctx, m, ms, n.third);
            dst = machine::mseq_new_vreg(ms);
            machine::mseq_emit(ms, { .op = MOp.CMOV, .dst = dst, .src1 = vt, .src2 = vf });
        }
        default: {}
    }

    ctx.dp[id].materialized_reg = dst;
    return dst;
}

fn int reduce_stmt(BursCtx* ctx, IRModule* m, MachineSeq* ms, int id) {
    RuleId r = ctx.dp[id].rule[(usz)Nt.STMT];
    IRNode* n = &m.nodes[id];
    switch (r) {
        case RuleId.R_STMT_STORE_RR: {
            AddrMode am = reduce_addr(ctx, m, ms, n.left);
            int val_reg = reduce_reg(ctx, m, ms, n.right);
            machine::mseq_emit(ms, { .op = MOp.STORE_R, .src1 = val_reg, .addr = am });
            return val_reg;
        }
        case RuleId.R_STMT_STORE_RI: {
            AddrMode am = reduce_addr(ctx, m, ms, n.left);
            machine::mseq_emit(ms, { .op = MOp.STORE_I, .imm = m.nodes[n.right].imm, .addr = am });
            return -1;
        }
        case RuleId.R_STMT_FROM_REG:
            return reduce_reg(ctx, m, ms, id);
        default:
            return reduce_reg(ctx, m, ms, id);
    }
}

fn uint burs_select_stmt(BursCtx* ctx, IRModule* m, MachineSeq* ms, int root_id, int* out_vreg) {
    for (uint i = 0; i < m.count; i++) ctx.visited[i] = false;
    label_node(ctx, m, root_id);
    uint best_cost = ctx.dp[root_id].cost[(usz)Nt.STMT];
    *out_vreg = reduce_stmt(ctx, m, ms, root_id);
    return best_cost;
}
