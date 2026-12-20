module ir;

@nogc nothrow:

enum uint MAX_INSNS = 256;
enum uint NUM_REGS = 16;
enum uint MEM_WORDS = 128;
enum uint MAX_LABELS = 64;

enum Op : ubyte {
    NOP = 0,
    LABEL,
    MOV,
    ADD,
    SUB,
    MUL,
    UDIV,
    UREM,
    SHL,
    SHR,
    AND,
    OR,
    XOR,
    LOAD,
    STORE,
    CMP,
    JMP,
    JZ,
    JNZ,
    RET,
}

enum ArgKind : ubyte {
    NONE = 0,
    REG,
    IMM,
    MEM,
    LBL,
}

struct Operand {
    ArgKind kind;
    ubyte reg;
    int imm;
}

struct Insn {
    Op op;
    Operand dst;
    Operand src1;
    Operand src2;
}

struct Program {
    Insn[MAX_INSNS] insns;
    uint len;
}

Operand op_none() {
    return Operand(ArgKind.NONE, 0, 0);
}

Operand op_reg(ubyte r) {
    return Operand(ArgKind.REG, cast(ubyte)(r & 15), 0);
}

Operand op_imm(int v) {
    return Operand(ArgKind.IMM, 0, v);
}

Operand op_mem(ubyte base, int disp) {
    return Operand(ArgKind.MEM, cast(ubyte)(base & 15), disp);
}

Operand op_lbl(int id) {
    return Operand(ArgKind.LBL, 0, id);
}

bool operand_eq(const(Operand) a, const(Operand) b) {
    if (a.kind != b.kind) return false;
    final switch (a.kind) {
        case ArgKind.NONE: return true;
        case ArgKind.REG: return a.reg == b.reg;
        case ArgKind.IMM: return a.imm == b.imm;
        case ArgKind.MEM: return a.reg == b.reg && a.imm == b.imm;
        case ArgKind.LBL: return a.imm == b.imm;
    }
}

bool is_pure_alu(Op op) {
    return op == Op.MOV || op == Op.ADD || op == Op.SUB || op == Op.MUL ||
           op == Op.UDIV || op == Op.UREM || op == Op.SHL || op == Op.SHR ||
           op == Op.AND || op == Op.OR || op == Op.XOR;
}

bool insn_reads_reg(const(Insn)* insn, ubyte r) {
    if (insn.op == Op.NOP || insn.op == Op.LABEL) return false;
    if (insn.op == Op.STORE) {
        if (insn.dst.kind == ArgKind.MEM && insn.dst.reg == r) return true;
        if (insn.src1.kind == ArgKind.REG && insn.src1.reg == r) return true;
        return false;
    }
    if (insn.op == Op.LOAD) {
        return insn.src1.kind == ArgKind.MEM && insn.src1.reg == r;
    }
    if (insn.op == Op.CMP) {
        return (insn.src1.kind == ArgKind.REG && insn.src1.reg == r) ||
               (insn.src2.kind == ArgKind.REG && insn.src2.reg == r);
    }
    return (insn.src1.kind == ArgKind.REG && insn.src1.reg == r) ||
           (insn.src2.kind == ArgKind.REG && insn.src2.reg == r);
}

struct ExecState {
    uint[NUM_REGS] regs;
    uint[MEM_WORDS] mem;
    bool zero_flag;
    uint steps;
    uint ret_val;
}

private uint read_val(const(ExecState)* st, const(Operand)* op) {
    if (op.kind == ArgKind.REG) return st.regs[op.reg & 15];
    if (op.kind == ArgKind.IMM) return cast(uint)op.imm;
    return 0;
}

private uint mem_index(const(ExecState)* st, const(Operand)* op) {
    uint addr = st.regs[op.reg & 15] + cast(uint)op.imm;
    return addr & (MEM_WORDS - 1);
}

void execute_program(const(Program)* prog, uint seed, ExecState* out_st) {
    for (uint i = 0; i < NUM_REGS; i++) {
        out_st.regs[i] = (i == 0) ? 0 : ((seed * (i + 3) + 0x9e3779b9U) & 0x0000FFFFU);
    }
    // r15 acts as base stack/frame pointer aligned to 0
    out_st.regs[15] = 0;
    for (uint i = 0; i < MEM_WORDS; i++) {
        out_st.mem[i] = (seed ^ (i * 0x45d9f3bU)) & 0x00FFFFFFU;
    }
    out_st.zero_flag = false;
    out_st.steps = 0;
    out_st.ret_val = 0;

    int[MAX_LABELS] label_pc;
    for (uint i = 0; i < MAX_LABELS; i++) label_pc[i] = -1;
    for (uint pc = 0; pc < prog.len; pc++) {
        if (prog.insns[pc].op == Op.LABEL) {
            int id = prog.insns[pc].dst.imm;
            if (id >= 0 && id < cast(int)MAX_LABELS) {
                label_pc[id] = cast(int)pc;
            }
        }
    }

    uint pc = 0;
    while (pc < prog.len && out_st.steps < 2048) {
        out_st.steps++;
        const(Insn)* ins = &prog.insns[pc];
        final switch (ins.op) {
            case Op.NOP:
            case Op.LABEL:
                pc++;
                break;
            case Op.MOV:
                if (ins.dst.kind == ArgKind.REG) {
                    out_st.regs[ins.dst.reg & 15] = read_val(out_st, &ins.src1);
                }
                pc++;
                break;
            case Op.ADD:
                out_st.regs[ins.dst.reg & 15] = read_val(out_st, &ins.src1) + read_val(out_st, &ins.src2);
                pc++;
                break;
            case Op.SUB:
                out_st.regs[ins.dst.reg & 15] = read_val(out_st, &ins.src1) - read_val(out_st, &ins.src2);
                pc++;
                break;
            case Op.MUL:
                out_st.regs[ins.dst.reg & 15] = read_val(out_st, &ins.src1) * read_val(out_st, &ins.src2);
                pc++;
                break;
            case Op.UDIV: {
                uint d = read_val(out_st, &ins.src2);
                out_st.regs[ins.dst.reg & 15] = (d != 0) ? (read_val(out_st, &ins.src1) / d) : 0;
                pc++;
                break;
            }
            case Op.UREM: {
                uint d = read_val(out_st, &ins.src2);
                out_st.regs[ins.dst.reg & 15] = (d != 0) ? (read_val(out_st, &ins.src1) % d) : 0;
                pc++;
                break;
            }
            case Op.SHL:
                out_st.regs[ins.dst.reg & 15] = read_val(out_st, &ins.src1) << (read_val(out_st, &ins.src2) & 31);
                pc++;
                break;
            case Op.SHR:
                out_st.regs[ins.dst.reg & 15] = read_val(out_st, &ins.src1) >> (read_val(out_st, &ins.src2) & 31);
                pc++;
                break;
            case Op.AND:
                out_st.regs[ins.dst.reg & 15] = read_val(out_st, &ins.src1) & read_val(out_st, &ins.src2);
                pc++;
                break;
            case Op.OR:
                out_st.regs[ins.dst.reg & 15] = read_val(out_st, &ins.src1) | read_val(out_st, &ins.src2);
                pc++;
                break;
            case Op.XOR:
                out_st.regs[ins.dst.reg & 15] = read_val(out_st, &ins.src1) ^ read_val(out_st, &ins.src2);
                pc++;
                break;
            case Op.LOAD:
                out_st.regs[ins.dst.reg & 15] = out_st.mem[mem_index(out_st, &ins.src1)];
                pc++;
                break;
            case Op.STORE:
                out_st.mem[mem_index(out_st, &ins.dst)] = read_val(out_st, &ins.src1);
                pc++;
                break;
            case Op.CMP: {
                uint a = read_val(out_st, &ins.src1);
                uint b = read_val(out_st, &ins.src2);
                out_st.zero_flag = (a == b);
                pc++;
                break;
            }
            case Op.JMP: {
                int id = ins.dst.imm;
                if (id >= 0 && id < cast(int)MAX_LABELS && label_pc[id] >= 0) {
                    pc = cast(uint)label_pc[id];
                } else {
                    pc++;
                }
                break;
            }
            case Op.JZ: {
                int id = ins.dst.imm;
                if (out_st.zero_flag && id >= 0 && id < cast(int)MAX_LABELS && label_pc[id] >= 0) {
                    pc = cast(uint)label_pc[id];
                } else {
                    pc++;
                }
                break;
            }
            case Op.JNZ: {
                int id = ins.dst.imm;
                if (!out_st.zero_flag && id >= 0 && id < cast(int)MAX_LABELS && label_pc[id] >= 0) {
                    pc = cast(uint)label_pc[id];
                } else {
                    pc++;
                }
                break;
            }
            case Op.RET:
                out_st.ret_val = read_val(out_st, &ins.src1);
                return;
        }
    }
    out_st.ret_val = out_st.regs[1];
}

private uint rng_next(ulong* s) {
    ulong z = (*s += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return cast(uint)((z ^ (z >> 31)) >> 16);
}

private void emit_insn(Program* prog, Insn ins) {
    if (prog.len < MAX_INSNS - 4) {
        prog.insns[prog.len++] = ins;
    }
}

void generate_program(Program* prog, ulong seed) {
    ulong rng = seed ^ 0x517cc1b727220a95UL;
    prog.len = 0;
    int next_label = 0;

    // Emit 28 basic-block/expression sequences rich in realistic peephole patterns
    for (uint blk = 0; blk < 28 && prog.len < MAX_INSNS - 12; blk++) {
        uint kind = rng_next(&rng) % 7;
        ubyte r0 = cast(ubyte)(1 + (rng_next(&rng) % 10));
        ubyte r1 = cast(ubyte)(1 + (rng_next(&rng) % 10));
        ubyte r2 = cast(ubyte)(1 + (rng_next(&rng) % 10));
        ubyte r3 = cast(ubyte)(1 + (rng_next(&rng) % 10));
        int slot = cast(int)(rng_next(&rng) % 32);

        if (kind == 0) {
            // Algebraic identities + self-ops
            emit_insn(prog, Insn(Op.ADD, op_reg(r0), op_reg(r1), op_imm(0)));
            emit_insn(prog, Insn(Op.MUL, op_reg(r0), op_reg(r0), op_imm(1)));
            emit_insn(prog, Insn(Op.XOR, op_reg(r2), op_reg(r2), op_reg(r2)));
            emit_insn(prog, Insn(Op.OR, op_reg(r0), op_reg(r0), op_reg(r2)));
        } else if (kind == 1) {
            // Strength reduction (power-of-two mul/div/rem)
            int shift = 1 + cast(int)(rng_next(&rng) % 4);
            int p2 = 1 << shift;
            emit_insn(prog, Insn(Op.MUL, op_reg(r0), op_reg(r1), op_imm(p2)));
            emit_insn(prog, Insn(Op.UDIV, op_reg(r2), op_reg(r0), op_imm(p2)));
            emit_insn(prog, Insn(Op.UREM, op_reg(r3), op_reg(r1), op_imm(p2)));
            emit_insn(prog, Insn(Op.ADD, op_reg(r0), op_reg(r2), op_reg(r3)));
        } else if (kind == 2) {
            // Redundant load-after-store + dead store
            emit_insn(prog, Insn(Op.STORE, op_mem(15, slot), op_reg(r0), op_none()));
            emit_insn(prog, Insn(Op.STORE, op_mem(15, slot), op_reg(r1), op_none()));
            emit_insn(prog, Insn(Op.LOAD, op_reg(r2), op_mem(15, slot), op_none()));
            emit_insn(prog, Insn(Op.ADD, op_reg(r3), op_reg(r2), op_imm(7)));
        } else if (kind == 3) {
            // Copy propagation + dead write before mov
            int imm_val = cast(int)(rng_next(&rng) & 0xFF);
            emit_insn(prog, Insn(Op.ADD, op_reg(r0), op_reg(r1), op_imm(5)));
            emit_insn(prog, Insn(Op.MOV, op_reg(r0), op_imm(imm_val), op_none()));
            emit_insn(prog, Insn(Op.MOV, op_reg(r2), op_reg(r0), op_none()));
            emit_insn(prog, Insn(Op.SUB, op_reg(r3), op_reg(r2), op_imm(0)));
        } else if (kind == 4) {
            // Jump-over-jump & jump-to-next (forward only, acyclic)
            int l1 = next_label++;
            int l2 = next_label++;
            if (l2 < cast(int)MAX_LABELS) {
                emit_insn(prog, Insn(Op.AND, op_reg(r0), op_reg(r1), op_imm(3)));
                emit_insn(prog, Insn(Op.CMP, op_none(), op_reg(r0), op_imm(0)));
                emit_insn(prog, Insn(Op.JZ, op_lbl(l1), op_none(), op_none()));
                emit_insn(prog, Insn(Op.JMP, op_lbl(l2), op_none(), op_none()));
                emit_insn(prog, Insn(Op.LABEL, op_lbl(l1), op_none(), op_none()));
                emit_insn(prog, Insn(Op.ADD, op_reg(r2), op_reg(r2), op_imm(11)));
                emit_insn(prog, Insn(Op.JMP, op_lbl(l2), op_none(), op_none()));
                emit_insn(prog, Insn(Op.LABEL, op_lbl(l2), op_none(), op_none()));
            }
        } else if (kind == 5) {
            // Constant folding chain
            int c1 = cast(int)(rng_next(&rng) & 63) + 1;
            int c2 = cast(int)(rng_next(&rng) & 31) + 1;
            emit_insn(prog, Insn(Op.MOV, op_reg(r0), op_imm(c1), op_none()));
            emit_insn(prog, Insn(Op.ADD, op_reg(r0), op_imm(c1), op_imm(c2)));
            emit_insn(prog, Insn(Op.MUL, op_reg(r1), op_imm(c2), op_imm(4)));
            emit_insn(prog, Insn(Op.XOR, op_reg(r2), op_reg(r0), op_reg(r1)));
        } else {
            // Multiply by 0 / AND -1 / SHL 0 / self-sub
            emit_insn(prog, Insn(Op.MUL, op_reg(r0), op_reg(r1), op_imm(0)));
            emit_insn(prog, Insn(Op.AND, op_reg(r2), op_reg(r3), op_imm(-1)));
            emit_insn(prog, Insn(Op.SHL, op_reg(r2), op_reg(r2), op_imm(0)));
            emit_insn(prog, Insn(Op.SUB, op_reg(r1), op_reg(r1), op_reg(r1)));
        }
    }

    emit_insn(prog, Insn(Op.ADD, op_reg(1), op_reg(1), op_reg(2)));
    emit_insn(prog, Insn(Op.ADD, op_reg(1), op_reg(1), op_reg(3)));
    emit_insn(prog, Insn(Op.RET, op_none(), op_reg(1), op_none()));
}
