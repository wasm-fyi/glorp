module main;
import ir;
import peephole;

@nogc nothrow:

extern(C) void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = c;
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

private ulong fnv1a_u64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private bool states_equal(const(ExecState)* a, const(ExecState)* b) {
    if (a.ret_val != b.ret_val) return false;
    for (uint i = 0; i < NUM_REGS; i++) {
        if (a.regs[i] != b.regs[i]) return false;
    }
    for (uint i = 0; i < MEM_WORDS; i++) {
        if (a.mem[i] != b.mem[i]) return false;
    }
    return true;
}

private bool verify_kat(Program* p, ExecState* st_before, ExecState* st_after) {
    p.len = 0;
    // KAT: x*1->x, x*8->x<<3, redundant load-after-store, jump-to-next
    p.insns[p.len++] = Insn(Op.MUL, op_reg(1), op_reg(2), op_imm(1));
    p.insns[p.len++] = Insn(Op.MUL, op_reg(3), op_reg(1), op_imm(8));
    p.insns[p.len++] = Insn(Op.STORE, op_mem(15, 4), op_reg(3), op_none());
    p.insns[p.len++] = Insn(Op.LOAD, op_reg(4), op_mem(15, 4), op_none());
    p.insns[p.len++] = Insn(Op.JMP, op_lbl(0), op_none(), op_none());
    p.insns[p.len++] = Insn(Op.LABEL, op_lbl(0), op_none(), op_none());
    p.insns[p.len++] = Insn(Op.ADD, op_reg(1), op_reg(4), op_imm(0));
    p.insns[p.len++] = Insn(Op.RET, op_none(), op_reg(1), op_none());

    execute_program(p, 42, st_before);
    OptStats st = optimize_peephole(p);
    execute_program(p, 42, st_after);

    if (!states_equal(st_before, st_after)) return false;
    if (st.insns_after >= st.insns_before) return false;
    // Verify x*8 became SHL by 3
    if (p.insns[1].op != Op.SHL || p.insns[1].src2.imm != 3) return false;
    return true;
}

private Program g_prog;
private ExecState g_st_before;
private ExecState g_st_after;

extern(C) ulong benchmark() {
    if (!verify_kat(&g_prog, &g_st_before, &g_st_after)) {
        return 0xDEAD0001UL;
    }

    ulong checksum = 14695981039346656037UL;
    for (uint trial = 0; trial < 32; trial++) {
        generate_program(&g_prog, 0x20260000UL + trial * 131UL);
        execute_program(&g_prog, 100 + trial * 17, &g_st_before);

        OptStats stats = optimize_peephole(&g_prog);
        execute_program(&g_prog, 100 + trial * 17, &g_st_after);

        if (!states_equal(&g_st_before, &g_st_after)) {
            return 0xDEAD0002UL + trial;
        }

        checksum = fnv1a_u64(checksum, stats.insns_before);
        checksum = fnv1a_u64(checksum, stats.insns_after);
        checksum = fnv1a_u64(checksum, stats.rules_applied);
        checksum = fnv1a_u64(checksum, g_st_after.ret_val);

        for (uint i = 0; i < g_prog.len; i++) {
            const(Insn)* ins = &g_prog.insns[i];
            ulong packed = (cast(ulong)ins.op << 24) |
                           (cast(ulong)ins.dst.kind << 16) |
                           (cast(ulong)ins.dst.reg << 8) |
                           cast(ulong)ins.src1.kind;
            checksum = fnv1a_u64(checksum, packed ^ cast(ulong)cast(uint)ins.src2.imm);
        }
    }
    return checksum;
}
