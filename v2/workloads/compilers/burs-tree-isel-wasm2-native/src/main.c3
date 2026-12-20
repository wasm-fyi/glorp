module main;

import ir;
import rules;
import machine;
import burs;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xff;
        h *= 1099511628211;
    }
    return h;
}

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

IRModule g_mod;
BursCtx g_ctx;
MachineSeq g_ms;
EvalState g_eval_st;
long[ir::MAX_SIM_MEM] g_mach_mem;

fn bool verify_golden_burs_patterns(ulong* checksum) {
    // 1. Sibling + disp addressing: LOAD(ADD(ADD(arg0, SHL(arg1, 2)), 16)) -> 1 M_LOAD, cost 3!
    ir::ir_reset(&g_mod);
    int a0 = ir::ir_arg(&g_mod, 0);
    int a1 = ir::ir_arg(&g_mod, 1);
    int c2 = ir::ir_const(&g_mod, 2);
    int c16 = ir::ir_const(&g_mod, 16);
    int sh = ir::ir_bin(&g_mod, IROp.SHL, a1, c2);
    int bi = ir::ir_bin(&g_mod, IROp.ADD, a0, sh);
    int addr = ir::ir_bin(&g_mod, IROp.ADD, bi, c16);
    int ld = ir::ir_load(&g_mod, addr);

    machine::mseq_reset(&g_ms, ir::MAX_ARGS);
    int vreg = -1;
    uint cost1 = burs::burs_select_stmt(&g_ctx, &g_mod, &g_ms, ld, &vreg);
    if (cost1 != 3 || g_ms.count != 1 || g_ms.insns[0].op != MOp.LOAD || g_ms.insns[0].addr.scale != 4 || g_ms.insns[0].addr.disp != 16) {
        return false;
    }

    // 2. LEA folding: ADD(ADD(arg0, SHL(arg1, 3)), 64) -> 1 M_LEA, cost 1!
    ir::ir_reset(&g_mod);
    a0 = ir::ir_arg(&g_mod, 0);
    a1 = ir::ir_arg(&g_mod, 1);
    int c3 = ir::ir_const(&g_mod, 3);
    int c64 = ir::ir_const(&g_mod, 64);
    int lea_expr = ir::ir_bin(&g_mod, IROp.ADD, ir::ir_bin(&g_mod, IROp.ADD, a0, ir::ir_bin(&g_mod, IROp.SHL, a1, c3)), c64);

    machine::mseq_reset(&g_ms, ir::MAX_ARGS);
    uint cost2 = burs::burs_select_stmt(&g_ctx, &g_mod, &g_ms, lea_expr, &vreg);
    if (cost2 != 1 || g_ms.count != 1 || g_ms.insns[0].op != MOp.LEA || g_ms.insns[0].addr.scale != 8 || g_ms.insns[0].addr.disp != 64) {
        return false;
    }

    // 3. Shared DAG node (CSE) must be evaluated once & reused across both uses
    ir::ir_reset(&g_mod);
    a0 = ir::ir_arg(&g_mod, 0);
    a1 = ir::ir_arg(&g_mod, 1);
    int shared = ir::ir_bin(&g_mod, IROp.MUL, a0, a1);
    int root = ir::ir_bin(&g_mod, IROp.ADD, ir::ir_bin(&g_mod, IROp.SHL, shared, ir::ir_const(&g_mod, 1)), shared);

    machine::mseq_reset(&g_ms, ir::MAX_ARGS);
    uint cost3 = burs::burs_select_stmt(&g_ctx, &g_mod, &g_ms, root, &vreg);
    uint mul_count = 0;
    for (uint i = 0; i < g_ms.count; i++) {
        if (g_ms.insns[i].op == MOp.MUL_R) mul_count += 1;
    }
    if (mul_count != 1) return false;

    *checksum = fnv1a64_u64(*checksum, (ulong)cost1 + ((ulong)cost2 << 16) + ((ulong)cost3 << 32));
    return true;
}

fn int build_procedural_dag(IRModule* m, ulong* rng, uint depth) {
    ir::ir_reset(m);
    int[8] pool;
    for (int i = 0; i < 4; i++) pool[i] = ir::ir_arg(m, i);
    pool[4] = ir::ir_local(m, 32);
    pool[5] = ir::ir_const(m, 8);
    pool[6] = ir::ir_const(m, 16);
    pool[7] = ir::ir_const(m, 0xFF);
    int pool_cnt = 8;

    for (uint step = 0; step < depth; step++) {
        ulong r = splitmix64(rng);
        int lhs = pool[(usz)(r & 7)];
        int rhs = pool[(usz)((r >> 8) & 7)];
        int node = -1;

        uint kind = (uint)((r >> 16) % 10);
        if (kind == 0) {
            // Scaled-index load: LOAD(ADD(ADD(arg0, SHL(arg1, 1..3)), disp))
            int base = ir::ir_arg(m, (long)(r & 3));
            int idx = ir::ir_arg(m, (long)((r >> 2) & 3));
            int sc = ir::ir_const(m, (long)(1 + ((r >> 4) % 3)));
            int disp = ir::ir_const(m, (long)(((r >> 20) & 0x3F) * 8));
            int addr = ir::ir_bin(m, IROp.ADD, ir::ir_bin(m, IROp.ADD, base, ir::ir_bin(m, IROp.SHL, idx, sc)), disp);
            node = ir::ir_load(m, addr);
        } else if (kind == 1) {
            // Fused mem-op: ADD(lhs, LOAD(ADD(arg2, disp)))
            int base = ir::ir_arg(m, 2);
            int disp = ir::ir_const(m, (long)(((r >> 20) & 0x1F) * 8));
            int ld = ir::ir_load(m, ir::ir_bin(m, IROp.ADD, base, disp));
            node = ir::ir_bin(m, IROp.ADD, lhs, ld);
        } else if (kind == 2) {
            // Select / CMOV over CMP_LT
            int cc = ir::ir_bin(m, IROp.CMP_LT, lhs, rhs);
            node = ir::ir_select(m, cc, lhs, rhs);
        } else if (kind == 3) {
            int imm = ir::ir_const(m, (long)((r >> 24) & 0x7F));
            node = ir::ir_bin(m, IROp.XOR, lhs, imm);
        } else if (kind == 4) {
            int imm = ir::ir_const(m, (long)(1 + ((r >> 24) & 3)));
            node = ir::ir_bin(m, IROp.SHL, lhs, imm);
        } else if (kind == 5) {
            node = ir::ir_bin(m, IROp.SUB, lhs, rhs);
        } else if (kind == 6) {
            node = ir::ir_bin(m, IROp.MUL, lhs, ir::ir_const(m, 3 + (long)((r >> 24) & 7)));
        } else if (kind == 7) {
            node = ir::ir_bin(m, IROp.AND, lhs, rhs);
        } else if (kind == 8) {
            node = ir::ir_bin(m, IROp.OR, lhs, rhs);
        } else {
            node = ir::ir_bin(m, IROp.ADD, lhs, rhs);
        }

        pool[(usz)(step & 7)] = node;
        if (pool_cnt < 8) pool_cnt += 1;
    }

    // Combine final pool slots into single root expression
    int acc = pool[0];
    for (int i = 1; i < 4; i++) {
        acc = ir::ir_bin(m, IROp.ADD, acc, pool[i]);
    }
    return acc;
}

fn uint benchmark() @export("benchmark") {
    ulong checksum = 14695981039346656037;
    if (!verify_golden_burs_patterns(&checksum)) {
        return 0xDEAD0001;
    }

    ulong rng = 0x425552534953454C;
    for (uint round = 0; round < 24; round++) {
        int root = build_procedural_dag(&g_mod, &rng, 22 + (round % 12));

        machine::mseq_reset(&g_ms, ir::MAX_ARGS);
        int out_vreg = -1;
        uint opt_cost = burs::burs_select_stmt(&g_ctx, &g_mod, &g_ms, root, &out_vreg);

        // Initialize deterministic arguments & memory for semantic equivalence check
        for (usz i = 0; i < ir::MAX_ARGS; i++) {
            g_eval_st.args[i] = (long)((i + 1) * 16 + round * 3);
        }
        for (usz i = 0; i < ir::MAX_SIM_MEM; i++) {
            long mv = (long)splitmix64(&rng);
            g_eval_st.mem[i] = mv;
            g_mach_mem[i] = mv;
        }
        for (usz i = 0; i < ir::MAX_IR_NODES; i++) {
            g_eval_st.has_cache[i] = false;
        }

        long ir_val = ir::ir_eval_node(&g_mod, &g_eval_st, root);
        long mach_val = machine::machine_exec(&g_ms, &g_eval_st.args[0], &g_mach_mem[0], out_vreg);
        if (ir_val != mach_val) {
            return 0xDEAD0002 ^ round;
        }

        checksum = fnv1a64_u64(checksum, (ulong)mach_val);
        checksum = fnv1a64_u64(checksum, (ulong)opt_cost);
        checksum = fnv1a64_u64(checksum, (ulong)g_ms.count);
        for (uint i = 0; i < g_ms.count; i++) {
            ulong packed = ((ulong)g_ms.insns[i].op << 48) ^ ((ulong)g_ms.insns[i].dst << 32) ^
                           ((ulong)g_ms.insns[i].src1 << 16) ^ (ulong)g_ms.insns[i].addr.scale;
            checksum = fnv1a64_u64(checksum, packed);
        }
    }

    return (uint)(checksum ^ (checksum >> 32));
}
