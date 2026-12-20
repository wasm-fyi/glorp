module ir;

const uint MAX_BLKS = 32;
const uint MAX_INSTS = 256;
const uint MAX_BLK_INSTS = 48;
const uint MAX_VALS = 256;

enum Op : char {
    NOP,
    CONST_I,
    CONST_F,
    ADD,
    SUB,
    MUL,
    XOR,
    FADD,
    FMUL,
    FPTOSI_SAT,
    CMP_LT,
    COPY,
    PHI,
    JMP,
    BR,
    RET,
}

struct Inst {
    Op op;
    short dst;
    short a0;
    short a1;
    int imm;
    float f_imm;
    short t0;
    short t1;
    short[4] phi_blk;
    short[4] phi_val;
    char phi_cnt;
    bool dead;
}

struct Block {
    short[MAX_BLK_INSTS] insts;
    ushort num_insts;
    short[4] preds;
    char num_preds;
    short succ0;
    short succ1;
    short idom;
    bool reachable;
}

struct Function {
    Block[MAX_BLKS] blks;
    ushort num_blks;
    Inst[MAX_INSTS] insts;
    ushort num_insts;
    ushort num_vals;
    short[MAX_VALS] val_def_blk;
    short[MAX_VALS] val_def_inst;
    short[2] entry_args;
}

fn void reset_function(Function* f) {
    f.num_blks = 0;
    f.num_insts = 0;
    f.num_vals = 0;
    f.entry_args[0] = -1;
    f.entry_args[1] = -1;
    for (uint b = 0; b < MAX_BLKS; b++) {
        f.blks[b].num_insts = 0;
        f.blks[b].num_preds = 0;
        f.blks[b].succ0 = -1;
        f.blks[b].succ1 = -1;
        f.blks[b].idom = -1;
        f.blks[b].reachable = false;
    }
    for (uint v = 0; v < MAX_VALS; v++) {
        f.val_def_blk[v] = -1;
        f.val_def_inst[v] = -1;
    }
}

fn short new_block(Function* f) {
    short b = (short)f.num_blks;
    f.num_blks++;
    return b;
}

fn short alloc_val(Function* f, short blk, short inst_idx) {
    short v = (short)f.num_vals;
    f.num_vals++;
    f.val_def_blk[v] = blk;
    f.val_def_inst[v] = inst_idx;
    return v;
}

fn short add_inst(Function* f, short blk, Op op, short a0, short a1, int imm, float f_imm) {
    short idx = (short)f.num_insts;
    f.num_insts++;
    Inst* ins = &f.insts[idx];
    ins.op = op;
    ins.a0 = a0;
    ins.a1 = a1;
    ins.imm = imm;
    ins.f_imm = f_imm;
    ins.t0 = -1;
    ins.t1 = -1;
    ins.phi_cnt = 0;
    ins.dead = false;

    if (op != Op.JMP && op != Op.BR && op != Op.RET && op != Op.NOP) {
        ins.dst = alloc_val(f, blk, idx);
    } else {
        ins.dst = -1;
    }

    Block* b = &f.blks[blk];
    b.insts[b.num_insts++] = idx;
    return ins.dst;
}

fn short add_phi(Function* f, short blk, short b0, short v0, short b1, short v1) {
    short idx = (short)f.num_insts;
    f.num_insts++;
    Inst* ins = &f.insts[idx];
    ins.op = Op.PHI;
    ins.a0 = -1;
    ins.a1 = -1;
    ins.imm = 0;
    ins.f_imm = 0.0f;
    ins.t0 = -1;
    ins.t1 = -1;
    ins.phi_blk[0] = b0;
    ins.phi_val[0] = v0;
    ins.phi_blk[1] = b1;
    ins.phi_val[1] = v1;
    ins.phi_cnt = 2;
    ins.dead = false;
    ins.dst = alloc_val(f, blk, idx);

    // Insert PHI at front of block (before non-PHI instructions)
    Block* b = &f.blks[blk];
    for (int k = (int)b.num_insts; k > 0; k--) {
        b.insts[k] = b.insts[k - 1];
    }
    b.insts[0] = idx;
    b.num_insts++;
    return ins.dst;
}

fn void emit_jmp(Function* f, short blk, short target) {
    short idx = (short)f.num_insts;
    f.num_insts++;
    Inst* ins = &f.insts[idx];
    ins.op = Op.JMP;
    ins.dst = -1;
    ins.a0 = -1;
    ins.a1 = -1;
    ins.t0 = target;
    ins.t1 = -1;
    ins.phi_cnt = 0;
    ins.dead = false;
    Block* b = &f.blks[blk];
    b.insts[b.num_insts++] = idx;
}

fn void emit_br(Function* f, short blk, short cond, short t_true, short t_false) {
    short idx = (short)f.num_insts;
    f.num_insts++;
    Inst* ins = &f.insts[idx];
    ins.op = Op.BR;
    ins.dst = -1;
    ins.a0 = cond;
    ins.a1 = -1;
    ins.t0 = t_true;
    ins.t1 = t_false;
    ins.phi_cnt = 0;
    ins.dead = false;
    Block* b = &f.blks[blk];
    b.insts[b.num_insts++] = idx;
}

fn void emit_ret(Function* f, short blk, short val) {
    short idx = (short)f.num_insts;
    f.num_insts++;
    Inst* ins = &f.insts[idx];
    ins.op = Op.RET;
    ins.dst = -1;
    ins.a0 = val;
    ins.a1 = -1;
    ins.t0 = -1;
    ins.t1 = -1;
    ins.phi_cnt = 0;
    ins.dead = false;
    Block* b = &f.blks[blk];
    b.insts[b.num_insts++] = idx;
}

fn void rebuild_cfg_edges(Function* f) {
    for (uint b = 0; b < f.num_blks; b++) {
        f.blks[b].num_preds = 0;
        f.blks[b].succ0 = -1;
        f.blks[b].succ1 = -1;
    }
    for (uint b = 0; b < f.num_blks; b++) {
        Block* blk = &f.blks[b];
        if (blk.num_insts == 0) continue;
        Inst* last = &f.insts[blk.insts[blk.num_insts - 1]];
        if (last.op == Op.JMP) {
            blk.succ0 = last.t0;
        } else if (last.op == Op.BR) {
            blk.succ0 = last.t0;
            blk.succ1 = last.t1;
        }
        if (blk.succ0 >= 0) {
            Block* s0 = &f.blks[blk.succ0];
            if (s0.num_preds < 4) s0.preds[s0.num_preds++] = (short)b;
        }
        if (blk.succ1 >= 0 && blk.succ1 != blk.succ0) {
            Block* s1 = &f.blks[blk.succ1];
            if (s1.num_preds < 4) s1.preds[s1.num_preds++] = (short)b;
        }
    }
}

fn int trunc_sat_f32(float x) {
    if (x >= 2147483520.0f) return 2147483647;
    if (x <= -2147483648.0f) return -2147483648;
    return (int)x;
}

fn int eval_ir(Function* f, int arg0, int arg1, bool* ok) {
    int[MAX_VALS] ivals;
    float[MAX_VALS] fvals;
    for (uint i = 0; i < MAX_VALS; i++) {
        ivals[i] = 0;
        fvals[i] = 0.0f;
    }
    if (f.entry_args[0] >= 0) ivals[f.entry_args[0]] = arg0;
    if (f.entry_args[1] >= 0) ivals[f.entry_args[1]] = arg1;

    short cur_blk = 0;
    short prev_blk = -1;
    uint steps = 0;

    while (cur_blk >= 0 && steps < 1024) {
        steps++;
        Block* b = &f.blks[cur_blk];

        // Parallel PHI evaluation
        short[16] p_dst;
        int[16] p_iv;
        float[16] p_fv;
        uint p_cnt = 0;
        for (uint k = 0; k < b.num_insts; k++) {
            Inst* ins = &f.insts[b.insts[k]];
            if (ins.dead || ins.op != Op.PHI) continue;
            for (char m = 0; m < ins.phi_cnt; m++) {
                if (ins.phi_blk[m] == prev_blk && p_cnt < 16) {
                    short sv = ins.phi_val[m];
                    p_dst[p_cnt] = ins.dst;
                    p_iv[p_cnt] = ivals[sv];
                    p_fv[p_cnt] = fvals[sv];
                    p_cnt++;
                    break;
                }
            }
        }
        for (uint p = 0; p < p_cnt; p++) {
            ivals[p_dst[p]] = p_iv[p];
            fvals[p_dst[p]] = p_fv[p];
        }

        short next_blk = -1;
        for (uint k = 0; k < b.num_insts; k++) {
            Inst* ins = &f.insts[b.insts[k]];
            if (ins.dead || ins.op == Op.PHI || ins.op == Op.NOP) continue;
            switch (ins.op) {
                case Op.CONST_I:
                    ivals[ins.dst] = ins.imm;
                    break;
                case Op.CONST_F:
                    fvals[ins.dst] = ins.f_imm;
                    break;
                case Op.ADD:
                    ivals[ins.dst] = ivals[ins.a0] + ivals[ins.a1];
                    break;
                case Op.SUB:
                    ivals[ins.dst] = ivals[ins.a0] - ivals[ins.a1];
                    break;
                case Op.MUL:
                    ivals[ins.dst] = ivals[ins.a0] * ivals[ins.a1];
                    break;
                case Op.XOR:
                    ivals[ins.dst] = ivals[ins.a0] ^ ivals[ins.a1];
                    break;
                case Op.FADD:
                    fvals[ins.dst] = fvals[ins.a0] + fvals[ins.a1];
                    break;
                case Op.FMUL:
                    fvals[ins.dst] = fvals[ins.a0] * fvals[ins.a1];
                    break;
                case Op.FPTOSI_SAT:
                    ivals[ins.dst] = trunc_sat_f32(fvals[ins.a0]);
                    break;
                case Op.CMP_LT:
                    ivals[ins.dst] = (ivals[ins.a0] < ivals[ins.a1]) ? 1 : 0;
                    break;
                case Op.COPY:
                    ivals[ins.dst] = ivals[ins.a0];
                    fvals[ins.dst] = fvals[ins.a0];
                    break;
                case Op.JMP:
                    next_blk = ins.t0;
                    break;
                case Op.BR:
                    next_blk = (ivals[ins.a0] != 0) ? ins.t0 : ins.t1;
                    break;
                case Op.RET:
                    *ok = true;
                    return ivals[ins.a0];
                default:
                    break;
            }
            if (ins.op == Op.JMP || ins.op == Op.BR) break;
        }
        prev_blk = cur_blk;
        cur_blk = next_blk;
    }

    *ok = false;
    return 0;
}
