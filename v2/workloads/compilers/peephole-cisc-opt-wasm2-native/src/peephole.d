module peephole;
import ir;

@nogc nothrow:

private bool is_pow2(int v, int* shift_out) {
    if (v <= 0) return false;
    uint uv = cast(uint)v;
    if ((uv & (uv - 1)) != 0) return false;
    int s = 0;
    while ((uv & 1) == 0) {
        uv >>= 1;
        s++;
    }
    *shift_out = s;
    return true;
}

private bool fold_const(Op op, int a, int b, int* res) {
    final switch (op) {
        case Op.ADD: *res = a + b; return true;
        case Op.SUB: *res = a - b; return true;
        case Op.MUL: *res = a * b; return true;
        case Op.UDIV:
            *res = (b != 0) ? cast(int)(cast(uint)a / cast(uint)b) : 0;
            return true;
        case Op.UREM:
            *res = (b != 0) ? cast(int)(cast(uint)a % cast(uint)b) : 0;
            return true;
        case Op.SHL: *res = cast(int)(cast(uint)a << (cast(uint)b & 31)); return true;
        case Op.SHR: *res = cast(int)(cast(uint)a >> (cast(uint)b & 31)); return true;
        case Op.AND: *res = a & b; return true;
        case Op.OR:  *res = a | b; return true;
        case Op.XOR: *res = a ^ b; return true;
        case Op.NOP:
        case Op.LABEL:
        case Op.MOV:
        case Op.LOAD:
        case Op.STORE:
        case Op.CMP:
        case Op.JMP:
        case Op.JZ:
        case Op.JNZ:
        case Op.RET:
            return false;
    }
}

private bool simplify_single(Insn* ins) {
    // Self-move: mov r, r -> nop
    if (ins.op == Op.MOV && operand_eq(ins.dst, ins.src1)) {
        ins.op = Op.NOP;
        ins.dst = op_none();
        ins.src1 = op_none();
        ins.src2 = op_none();
        return true;
    }

    // Constant folding when both sources are IMM
    if (ins.src1.kind == ArgKind.IMM && ins.src2.kind == ArgKind.IMM) {
        int folded = 0;
        if (fold_const(ins.op, ins.src1.imm, ins.src2.imm, &folded)) {
            ins.op = Op.MOV;
            ins.src1 = op_imm(folded);
            ins.src2 = op_none();
            return true;
        }
    }

    // Self-operand identities: x - x -> 0, x ^ x -> 0, x & x -> x, x | x -> x
    if (ins.src1.kind == ArgKind.REG && operand_eq(ins.src1, ins.src2)) {
        if (ins.op == Op.SUB || ins.op == Op.XOR) {
            ins.op = Op.MOV;
            ins.src1 = op_imm(0);
            ins.src2 = op_none();
            return true;
        }
        if (ins.op == Op.AND || ins.op == Op.OR) {
            ins.op = Op.MOV;
            ins.src2 = op_none();
            return true;
        }
    }

    // Algebraic identities and strength reduction with IMM rhs
    if (ins.src2.kind == ArgKind.IMM) {
        int c = ins.src2.imm;
        int sh = 0;
        switch (ins.op) {
            case Op.ADD:
            case Op.SUB:
            case Op.OR:
            case Op.XOR:
            case Op.SHL:
            case Op.SHR:
                if (c == 0) {
                    ins.op = Op.MOV;
                    ins.src2 = op_none();
                    return true;
                }
                break;
            case Op.MUL:
                if (c == 0) {
                    ins.op = Op.MOV;
                    ins.src1 = op_imm(0);
                    ins.src2 = op_none();
                    return true;
                }
                if (c == 1) {
                    ins.op = Op.MOV;
                    ins.src2 = op_none();
                    return true;
                }
                if (is_pow2(c, &sh)) {
                    ins.op = Op.SHL;
                    ins.src2 = op_imm(sh);
                    return true;
                }
                break;
            case Op.UDIV:
                if (c == 1) {
                    ins.op = Op.MOV;
                    ins.src2 = op_none();
                    return true;
                }
                if (is_pow2(c, &sh)) {
                    ins.op = Op.SHR;
                    ins.src2 = op_imm(sh);
                    return true;
                }
                break;
            case Op.UREM:
                if (c == 1) {
                    ins.op = Op.MOV;
                    ins.src1 = op_imm(0);
                    ins.src2 = op_none();
                    return true;
                }
                if (is_pow2(c, &sh)) {
                    ins.op = Op.AND;
                    ins.src2 = op_imm(c - 1);
                    return true;
                }
                break;
            case Op.AND:
                if (c == 0) {
                    ins.op = Op.MOV;
                    ins.src1 = op_imm(0);
                    ins.src2 = op_none();
                    return true;
                }
                if (c == -1) {
                    ins.op = Op.MOV;
                    ins.src2 = op_none();
                    return true;
                }
                break;
            default:
                break;
        }
    }

    // Commutative left-hand IMM identities (0 + x, 1 * x, 0 * x, 0 | x, 0 ^ x, -1 & x, 0 & x)
    if (ins.src1.kind == ArgKind.IMM && ins.src2.kind == ArgKind.REG) {
        int c = ins.src1.imm;
        if ((ins.op == Op.ADD || ins.op == Op.OR || ins.op == Op.XOR) && c == 0) {
            ins.op = Op.MOV;
            ins.src1 = ins.src2;
            ins.src2 = op_none();
            return true;
        }
        if (ins.op == Op.MUL && c == 1) {
            ins.op = Op.MOV;
            ins.src1 = ins.src2;
            ins.src2 = op_none();
            return true;
        }
        if ((ins.op == Op.MUL || ins.op == Op.AND) && c == 0) {
            ins.op = Op.MOV;
            ins.src1 = op_imm(0);
            ins.src2 = op_none();
            return true;
        }
        if (ins.op == Op.AND && c == -1) {
            ins.op = Op.MOV;
            ins.src1 = ins.src2;
            ins.src2 = op_none();
            return true;
        }
    }

    return false;
}

private uint compact_nops(Program* prog) {
    uint w = 0;
    uint removed = 0;
    for (uint i = 0; i < prog.len; i++) {
        if (prog.insns[i].op == Op.NOP) {
            removed++;
        } else {
            prog.insns[w++] = prog.insns[i];
        }
    }
    prog.len = w;
    return removed;
}

struct OptStats {
    uint passes;
    uint rules_applied;
    uint insns_before;
    uint insns_after;
}

OptStats optimize_peephole(Program* prog) {
    OptStats stats;
    stats.passes = 0;
    stats.rules_applied = 0;
    stats.insns_before = prog.len;

    for (uint pass = 0; pass < 10; pass++) {
        bool changed = false;
        stats.passes++;

        // 4-instruction sliding window matcher across the linear instruction stream
        for (uint i = 0; i < prog.len; i++) {
            Insn* w0 = &prog.insns[i];
            if (simplify_single(w0)) {
                stats.rules_applied++;
                changed = true;
            }
            if (i + 1 >= prog.len) continue;
            Insn* w1 = &prog.insns[i + 1];

            // Rule W2.1: Jump-to-next-label (jmp L; label L -> nop; label L)
            if (w0.op == Op.JMP && w1.op == Op.LABEL && w0.dst.imm == w1.dst.imm) {
                w0.op = Op.NOP;
                w0.dst = op_none();
                stats.rules_applied++;
                changed = true;
            }

            // Rule W2.2: Redundant store-then-store to exact same [base+disp] (dead store)
            if (w0.op == Op.STORE && w1.op == Op.STORE && operand_eq(w0.dst, w1.dst)) {
                w0.op = Op.NOP;
                w0.dst = op_none();
                w0.src1 = op_none();
                stats.rules_applied++;
                changed = true;
            }

            // Rule W2.3: Redundant load-after-store: store [m], src; load dst, [m] -> store [m], src; mov dst, src
            if (w0.op == Op.STORE && w1.op == Op.LOAD && operand_eq(w0.dst, w1.src1)) {
                w1.op = Op.MOV;
                w1.src1 = w0.src1;
                w1.src2 = op_none();
                stats.rules_applied++;
                changed = true;
            }

            // Rule W2.4: Dead ALU def immediately overwritten by MOV not reading dst
            if (is_pure_alu(w0.op) && w1.op == Op.MOV &&
                w0.dst.kind == ArgKind.REG && operand_eq(w0.dst, w1.dst) &&
                !insn_reads_reg(w1, w0.dst.reg)) {
                w0.op = Op.NOP;
                w0.dst = op_none();
                w0.src1 = op_none();
                w0.src2 = op_none();
                stats.rules_applied++;
                changed = true;
            }

            // Rule W2.5: Local copy propagation across 2..4 instruction window
            if (w0.op == Op.MOV && w0.dst.kind == ArgKind.REG &&
                (w0.src1.kind == ArgKind.REG || w0.src1.kind == ArgKind.IMM)) {
                ubyte tmp_reg = w0.dst.reg;
                // Propagate into w1 (and optionally w2/w3 if tmp_reg isn't clobbered)
                for (uint k = 1; k <= 3 && i + k < prog.len; k++) {
                    Insn* wk = &prog.insns[i + k];
                    if (wk.op == Op.LABEL || wk.op == Op.JMP || wk.op == Op.JZ || wk.op == Op.JNZ || wk.op == Op.RET) {
                        break;
                    }
                    // Only propagate register copy if original src1 wasn't clobbered either
                    bool clobbers_src = (w0.src1.kind == ArgKind.REG) &&
                                        (wk.dst.kind == ArgKind.REG && wk.dst.reg == w0.src1.reg) &&
                                        wk.op != Op.STORE;
                    if (wk.op != Op.STORE && wk.op != Op.LOAD) {
                        if (wk.src1.kind == ArgKind.REG && wk.src1.reg == tmp_reg) {
                            wk.src1 = w0.src1;
                            stats.rules_applied++;
                            changed = true;
                        }
                        if (wk.src2.kind == ArgKind.REG && wk.src2.reg == tmp_reg) {
                            wk.src2 = w0.src1;
                            stats.rules_applied++;
                            changed = true;
                        }
                    } else if (wk.op == Op.STORE && wk.src1.kind == ArgKind.REG && wk.src1.reg == tmp_reg) {
                        wk.src1 = w0.src1;
                        stats.rules_applied++;
                        changed = true;
                    }
                    // Stop if tmp_reg or src1 is redefined
                    if ((wk.dst.kind == ArgKind.REG && wk.dst.reg == tmp_reg && wk.op != Op.STORE) || clobbers_src) {
                        break;
                    }
                }
            }

            // 3-instruction window: Jump-over-jump inversion
            // jz L1; jmp L2; label L1 -> jnz L2; nop; label L1
            if (i + 2 < prog.len) {
                Insn* w2 = &prog.insns[i + 2];
                if ((w0.op == Op.JZ || w0.op == Op.JNZ) &&
                    w1.op == Op.JMP && w2.op == Op.LABEL &&
                    w0.dst.imm == w2.dst.imm) {
                    w0.op = (w0.op == Op.JZ) ? Op.JNZ : Op.JZ;
                    w0.dst = w1.dst;
                    w1.op = Op.NOP;
                    w1.dst = op_none();
                    stats.rules_applied++;
                    changed = true;
                }
            }
        }

        uint removed = compact_nops(prog);
        if (removed > 0) changed = true;
        if (!changed) break;
    }

    stats.insns_after = prog.len;
    return stats;
}
