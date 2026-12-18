#include "corpus.hpp"

namespace ssa {

namespace {

struct IrBuilder {
    Function &fn;

    explicit IrBuilder(Function &f) : fn(f) {}

    int32_t var() { return static_cast<int32_t>(fn.num_vars++); }

    void param(uint32_t bb, int32_t dst, uint32_t idx) {
        Inst in; in.op = Op::Param; in.dst = dst; in.imm = idx;
        fn.emit(bb, in);
    }
    void iconst(uint32_t bb, int32_t dst, int64_t v) {
        Inst in; in.op = Op::Const; in.dst = dst; in.imm = v;
        fn.emit(bb, in);
    }
    void copy(uint32_t bb, int32_t dst, int32_t src) {
        Inst in; in.op = Op::Copy; in.dst = dst; in.lhs = src;
        fn.emit(bb, in);
    }
    void bin(uint32_t bb, Op op, int32_t dst, int32_t a, int32_t b) {
        Inst in; in.op = op; in.dst = dst; in.lhs = a; in.rhs = b;
        fn.emit(bb, in);
    }
    void load(uint32_t bb, int32_t dst, int32_t addr) {
        Inst in; in.op = Op::Load; in.dst = dst; in.lhs = addr;
        fn.emit(bb, in);
    }
    void store(uint32_t bb, int32_t addr, int32_t val) {
        Inst in; in.op = Op::Store; in.lhs = addr; in.rhs = val;
        fn.emit(bb, in);
    }
    void jmp(uint32_t bb, uint32_t target) {
        Inst in; in.op = Op::Jump; in.target_t = target;
        fn.emit(bb, in);
    }
    void br(uint32_t bb, int32_t cond, uint32_t t, uint32_t f) {
        Inst in; in.op = Op::Branch; in.lhs = cond; in.target_t = t; in.target_f = f;
        fn.emit(bb, in);
    }
    void ret(uint32_t bb, int32_t val) {
        Inst in; in.op = Op::Ret; in.lhs = val;
        fn.emit(bb, in);
    }
};

/* Case 0: Cascading Wegman-Zadeck SCCP dead-branch elimination + algebraic folding */
TestCase make_cascading_sccp(uint32_t id) {
    TestCase tc;
    tc.fn.id = id;
    tc.nparams = 2;
    tc.fn.num_params = 2;
    tc.inputs[0][0] = 10; tc.inputs[0][1] = 25;
    tc.inputs[1][0] = -7; tc.inputs[1][1] = 100;
    tc.inputs[2][0] = 42; tc.inputs[2][1] = 9;

    IrBuilder b(tc.fn);
    for (int i = 0; i < 9; i++) tc.fn.add_block();

    int32_t p0 = b.var(), p1 = b.var(), k = b.var(), flag = b.var();
    int32_t res = b.var(), dead_var = b.var(), tmp = b.var(), zero = b.var(), c1 = b.var();

    /* B0: entry sets k = 6, flag = (k * 3 == 18) -> always 1! */
    b.param(0, p0, 0);
    b.param(0, p1, 1);
    b.iconst(0, k, 6);
    b.iconst(0, c1, 3);
    b.bin(0, Op::Mul, tmp, k, c1);
    b.iconst(0, c1, 18);
    b.bin(0, Op::CmpEq, flag, tmp, c1);
    /* Algebraic dead zero: zero = (p0 ^ p0) */
    b.bin(0, Op::Xor, zero, p0, p0);
    b.iconst(0, dead_var, 999);
    b.br(0, flag, 1, 2);

    /* B1 (taken): sets k = 100, dead_var computed but never used */
    b.iconst(1, k, 100);
    b.bin(1, Op::Add, dead_var, p0, p1);
    b.bin(1, Op::Add, res, p0, k);
    b.jmp(1, 3);

    /* B2 (DEAD under SCCP!): sets k = 7777, stores to memory! Must be pruned! */
    b.iconst(2, k, 7777);
    b.store(2, k, p1);
    b.bin(2, Op::Sub, res, p1, k);
    b.jmp(2, 3);

    /* B3: join -> because B2 is unreachable, k is STILL constant 100! */
    int32_t c100 = b.var(), cond2 = b.var();
    b.iconst(3, c100, 100);
    b.bin(3, Op::CmpEq, cond2, k, c100);
    b.br(3, cond2, 4, 5);

    /* B4 (taken): branch on dynamic p0 < p1 */
    int32_t dcond = b.var();
    b.bin(4, Op::CmpLt, dcond, p0, p1);
    b.br(4, dcond, 6, 7);

    /* B5 (DEAD): */
    b.iconst(5, res, -99999);
    b.jmp(5, 8);

    /* B6: res += p1 * 2 + (p1 * zero) */
    int32_t t2 = b.var(), t3 = b.var(), two = b.var();
    b.iconst(6, two, 2);
    b.bin(6, Op::Mul, t2, p1, two);
    b.bin(6, Op::Mul, t3, p1, zero); /* folds to 0 via algebraic identity! */
    b.bin(6, Op::Add, res, res, t2);
    b.bin(6, Op::Add, res, res, t3);
    b.store(6, p0, res);
    b.jmp(6, 8);

    /* B7: res ^= (p1 + k) */
    int32_t t4 = b.var();
    b.bin(7, Op::Add, t4, p1, k);
    b.bin(7, Op::Xor, res, res, t4);
    b.jmp(7, 8);

    /* B8: exit */
    b.ret(8, res);
    tc.fn.rebuild_cfg_edges();
    return tc;
}

/* Case 1: 3-way parallel rotation swap-cycle loop (tests cycle-breaking SSA deconstruction!) */
TestCase make_swap_cycle_loop(uint32_t id) {
    TestCase tc;
    tc.fn.id = id;
    tc.nparams = 3;
    tc.fn.num_params = 3;
    tc.inputs[0][0] = 15; tc.inputs[0][1] = 3;  tc.inputs[0][2] = 7;
    tc.inputs[1][0] = 24; tc.inputs[1][1] = 11; tc.inputs[1][2] = 5;
    tc.inputs[2][0] = 1;  tc.inputs[2][1] = 9;  tc.inputs[2][2] = 13;

    IrBuilder b(tc.fn);
    for (int i = 0; i < 6; i++) tc.fn.add_block();

    int32_t n = b.var(), x = b.var(), y = b.var(), z = b.var();
    int32_t i = b.var(), one = b.var(), cond = b.var(), odd = b.var(), t = b.var();
    int32_t dead1 = b.var(), dead2 = b.var();

    /* B0: entry */
    b.param(0, n, 0);
    b.param(0, x, 1);
    b.param(0, y, 2);
    b.bin(0, Op::Add, z, x, y);
    b.iconst(0, i, 0);
    b.iconst(0, one, 1);
    b.jmp(0, 1);

    /* B1: header */
    b.bin(1, Op::CmpLt, cond, i, n);
    b.br(1, cond, 2, 5);

    /* B2: branch on (i & 1) */
    b.bin(2, Op::And, odd, i, one);
    /* Dead computation inside loop for DCE */
    b.bin(2, Op::Mul, dead1, x, z);
    b.bin(2, Op::Xor, dead2, dead1, y);
    b.br(2, odd, 3, 4);

    /* B3: pure 2-cycle swap (x, y) = (y, x) + z = z + x */
    b.copy(3, t, x);
    b.copy(3, x, y);
    b.copy(3, y, t);
    b.bin(3, Op::Add, z, z, x);
    b.bin(3, Op::Add, i, i, one);
    b.jmp(3, 1); /* critical/back-edge straight to header! */

    /* B4: pure 3-cycle rotation (x, y, z) = (y, z, x) + store */
    b.copy(4, t, x);
    b.copy(4, x, y);
    b.copy(4, y, z);
    b.copy(4, z, t);
    b.store(4, i, z);
    b.bin(4, Op::Add, i, i, one);
    b.jmp(4, 1);

    /* B5: exit */
    int32_t r1 = b.var(), r2 = b.var();
    b.bin(5, Op::Mul, r1, x, y);
    b.bin(5, Op::Xor, r2, r1, z);
    b.ret(5, r2);
    tc.fn.rebuild_cfg_edges();
    return tc;
}

/* Case 2: Nested loops with memory loads/stores, loop-invariant constants & critical edges */
TestCase make_nested_mem_loop(uint32_t id) {
    TestCase tc;
    tc.fn.id = id;
    tc.nparams = 2;
    tc.fn.num_params = 2;
    tc.inputs[0][0] = 6; tc.inputs[0][1] = 5;
    tc.inputs[1][0] = 8; tc.inputs[1][1] = 4;
    tc.inputs[2][0] = 3; tc.inputs[2][1] = 7;

    IrBuilder b(tc.fn);
    for (int i = 0; i < 8; i++) tc.fn.add_block();

    int32_t n = b.var(), m = b.var(), i = b.var(), j = b.var(), acc = b.var();
    int32_t one = b.var(), stride = b.var(), cond = b.var(), val = b.var(), addr = b.var();
    int32_t c_const = b.var(), dead_acc = b.var();

    b.param(0, n, 0);
    b.param(0, m, 1);
    b.iconst(0, i, 0);
    b.iconst(0, acc, 17);
    b.iconst(0, one, 1);
    b.iconst(0, stride, 4);
    b.iconst(0, c_const, 12);
    b.iconst(0, dead_acc, 0);
    b.jmp(0, 1);

    /* B1: outer header */
    b.bin(1, Op::CmpLt, cond, i, n);
    b.br(1, cond, 2, 7);

    /* B2: outer pre-inner */
    b.iconst(2, j, 0);
    b.jmp(2, 3);

    /* B3: inner header */
    b.bin(3, Op::CmpLt, cond, j, m);
    b.br(3, cond, 4, 6);

    /* B4: inner body with constant guard (always true) + memory update */
    int32_t inv_cmp = b.var(), six = b.var(), t1 = b.var();
    b.iconst(4, six, 6);
    b.bin(4, Op::CmpLt, inv_cmp, six, c_const); /* 6 < 12 -> always 1 */
    b.br(4, inv_cmp, 5, 6);

    /* B5: inner compute */
    b.bin(5, Op::Mul, addr, i, stride);
    b.bin(5, Op::Add, addr, addr, j);
    b.load(5, val, addr);
    b.bin(5, Op::Add, t1, val, c_const);
    b.bin(5, Op::Xor, acc, acc, t1);
    b.store(5, addr, acc);
    b.bin(5, Op::Add, dead_acc, dead_acc, t1); /* dead loop-carried accumulation! */
    b.bin(5, Op::Add, j, j, one);
    b.jmp(5, 3);

    /* B6: outer latch */
    b.bin(6, Op::Add, i, i, one);
    b.jmp(6, 1);

    /* B7: exit */
    b.ret(7, acc);
    tc.fn.rebuild_cfg_edges();
    return tc;
}

/* Case 3: Multi-level diamond mesh with dead variables (stresses pruned SSA + DF+ cascades) */
TestCase make_diamond_mesh(uint32_t id) {
    TestCase tc;
    tc.fn.id = id;
    tc.nparams = 3;
    tc.fn.num_params = 3;
    tc.inputs[0][0] = 5;  tc.inputs[0][1] = 12; tc.inputs[0][2] = 3;
    tc.inputs[1][0] = 20; tc.inputs[1][1] = 7;  tc.inputs[1][2] = 19;
    tc.inputs[2][0] = 11; tc.inputs[2][1] = 11; tc.inputs[2][2] = 11;

    IrBuilder b(tc.fn);
    /* 4 stacked diamonds: 0 -> (1,2) -> 3 -> (4,5) -> 6 -> (7,8) -> 9 -> (10,11) -> 12 */
    for (int i = 0; i < 13; i++) tc.fn.add_block();

    int32_t a = b.var(), c = b.var(), d = b.var(), acc = b.var();
    int32_t ghost1 = b.var(), ghost2 = b.var(), cond = b.var(), k = b.var();

    b.param(0, a, 0);
    b.param(0, c, 1);
    b.param(0, d, 2);
    b.iconst(0, acc, 1);
    b.iconst(0, ghost1, 10);
    b.iconst(0, ghost2, 20);
    b.bin(0, Op::CmpLt, cond, a, c);
    b.br(0, cond, 1, 2);

    /* Stage 1 */
    b.bin(1, Op::Add, acc, a, c);
    b.bin(1, Op::Mul, ghost1, a, d);
    b.jmp(1, 3);

    b.bin(2, Op::Sub, acc, a, c);
    b.bin(2, Op::Xor, ghost1, c, d);
    b.jmp(2, 3);

    /* Join 3 -> Stage 2 */
    b.bin(3, Op::CmpLe, cond, c, d);
    b.br(3, cond, 4, 5);

    b.iconst(4, k, 7);
    b.bin(4, Op::Mul, acc, acc, k);
    b.bin(4, Op::Add, ghost2, ghost1, k);
    b.jmp(4, 6);

    b.iconst(5, k, 13);
    b.bin(5, Op::Add, acc, acc, k);
    b.bin(5, Op::Sub, ghost2, ghost1, k);
    b.jmp(5, 6);

    /* Join 6 -> Stage 3 (constant algebraic branch: (a - a) == 0 -> always true!) */
    int32_t z = b.var(), zero = b.var();
    b.bin(6, Op::Sub, z, a, a);
    b.iconst(6, zero, 0);
    b.bin(6, Op::CmpEq, cond, z, zero);
    b.br(6, cond, 7, 8);

    b.bin(7, Op::Xor, acc, acc, d);
    b.jmp(7, 9);

    b.bin(8, Op::Mul, acc, acc, d); /* dead arm */
    b.store(8, d, acc);
    b.jmp(8, 9);

    /* Join 9 -> Stage 4 */
    b.bin(9, Op::CmpNe, cond, a, d);
    b.br(9, cond, 10, 11);

    b.bin(10, Op::Add, acc, acc, a);
    b.store(10, c, acc);
    b.jmp(10, 12);

    b.bin(11, Op::Sub, acc, acc, c);
    b.jmp(11, 12);

    b.ret(12, acc);
    tc.fn.rebuild_cfg_edges();
    return tc;
}

/* Case 4: Multi-exit state machine (10 blocks) with cross-edges, back-edges, and loads/stores */
TestCase make_state_machine(uint32_t id) {
    TestCase tc;
    tc.fn.id = id;
    tc.nparams = 2;
    tc.fn.num_params = 2;
    tc.inputs[0][0] = 18; tc.inputs[0][1] = 5;
    tc.inputs[1][0] = 30; tc.inputs[1][1] = 11;
    tc.inputs[2][0] = 7;  tc.inputs[2][1] = 2;

    IrBuilder b(tc.fn);
    for (int i = 0; i < 10; i++) tc.fn.add_block();

    int32_t steps = b.var(), state = b.var(), acc = b.var(), prev = b.var();
    int32_t c0 = b.var(), c1 = b.var(), c2 = b.var(), c3 = b.var(), cond = b.var(), tmp = b.var();

    /* B0: entry */
    b.param(0, steps, 0);
    b.param(0, acc, 1);
    b.iconst(0, state, 0);
    b.iconst(0, prev, 1);
    b.iconst(0, c0, 0);
    b.iconst(0, c1, 1);
    b.iconst(0, c2, 2);
    b.iconst(0, c3, 3);
    b.jmp(0, 1);

    /* B1: loop header */
    b.bin(1, Op::CmpLe, cond, steps, c0);
    b.br(1, cond, 9, 2);

    /* B2: dispatch state == 0? */
    b.bin(2, Op::CmpEq, cond, state, c0);
    b.br(2, cond, 3, 4);

    /* B3: state 0 -> advance acc, transition to 1 or 2 */
    b.bin(3, Op::Add, tmp, acc, prev);
    b.copy(3, prev, acc);
    b.copy(3, acc, tmp);
    b.bin(3, Op::And, cond, acc, c1);
    b.br(3, cond, 5, 6);

    /* B4: dispatch state == 1? */
    b.bin(4, Op::CmpEq, cond, state, c1);
    b.br(4, cond, 7, 8);

    /* B5: set state = 1 */
    b.copy(5, state, c1);
    b.bin(5, Op::Sub, steps, steps, c1);
    b.jmp(5, 1);

    /* B6: set state = 2 */
    b.copy(6, state, c2);
    b.bin(6, Op::Sub, steps, steps, c1);
    b.jmp(6, 1);

    /* B7: state 1 -> load from mem, mix into acc, state = 2 */
    b.load(7, tmp, acc);
    b.bin(7, Op::Xor, acc, acc, tmp);
    b.copy(7, state, c2);
    b.bin(7, Op::Sub, steps, steps, c1);
    b.jmp(7, 1);

    /* B8: state 2 -> store to mem, swap acc/prev, state = 0 */
    b.store(8, steps, acc);
    b.copy(8, tmp, acc);
    b.bin(8, Op::Add, acc, prev, c3);
    b.copy(8, prev, tmp);
    b.copy(8, state, c0);
    b.bin(8, Op::Sub, steps, steps, c1);
    b.jmp(8, 1);

    /* B9: exit */
    b.bin(9, Op::Xor, tmp, acc, prev);
    b.ret(9, tmp);
    tc.fn.rebuild_cfg_edges();
    return tc;
}

/* Procedural generator for rich reducible CFGs with loops, diamonds, constants & dead ops */
TestCase make_procedural_cfg(uint32_t id, uint64_t seed, uint32_t num_stages) {
    TestCase tc;
    tc.fn.id = id;
    tc.nparams = 3;
    tc.fn.num_params = 3;

    uint64_t rng = seed;
    auto next_u64 = [&]() -> uint64_t { return glorp_splitmix64(&rng); };
    auto next_u32 = [&](uint32_t bound) -> uint32_t { return static_cast<uint32_t>(next_u64() % bound); };

    for (int t = 0; t < 3; t++) {
        tc.inputs[t][0] = static_cast<int64_t>(4 + next_u32(12));
        tc.inputs[t][1] = static_cast<int64_t>(1 + next_u32(40));
        tc.inputs[t][2] = static_cast<int64_t>(1 + next_u32(40));
    }

    IrBuilder b(tc.fn);
    uint32_t entry = tc.fn.add_block();

    int32_t p0 = b.var(), p1 = b.var(), p2 = b.var();
    b.param(entry, p0, 0);
    b.param(entry, p1, 1);
    b.param(entry, p2, 2);

    /* 6 live working registers + 2 constant registers + 2 dead/junk registers */
    int32_t v[6];
    for (int k = 0; k < 6; k++) v[k] = b.var();
    b.copy(entry, v[0], p1);
    b.copy(entry, v[1], p2);
    b.bin(entry, Op::Add, v[2], p1, p2);
    b.bin(entry, Op::Xor, v[3], p1, p2);
    b.iconst(entry, v[4], static_cast<int64_t>(5 + next_u32(20)));
    b.iconst(entry, v[5], static_cast<int64_t>(7 + next_u32(20)));

    int32_t c_const = b.var(), dead_v = b.var(), one = b.var();
    b.iconst(entry, c_const, static_cast<int64_t>(10 + next_u32(30)));
    b.iconst(entry, dead_v, 12345);
    b.iconst(entry, one, 1);

    auto pick_op = [&]() -> Op {
        static const Op ops[] = { Op::Add, Op::Sub, Op::Xor, Op::And, Op::Or };
        return ops[next_u32(5)];
    };

    uint32_t cur = entry;

    for (uint32_t st = 0; st < num_stages; st++) {
        uint32_t kind = next_u32(3);
        if (kind == 0) {
            /* Dynamic diamond with cross-register updates & dead defs */
            uint32_t left = tc.fn.add_block();
            uint32_t right = tc.fn.add_block();
            uint32_t join = tc.fn.add_block();
            int32_t cond = b.var();
            b.bin(cur, Op::CmpLt, cond, v[next_u32(4)], v[next_u32(4)]);
            b.br(cur, cond, left, right);

            for (int r = 0; r < 3; r++) {
                int32_t dst = v[next_u32(4)];
                b.bin(left, pick_op(), dst, v[next_u32(6)], v[next_u32(6)]);
                b.bin(right, pick_op(), dst, v[next_u32(6)], c_const);
            }
            /* Dead computations */
            b.bin(left, Op::Mul, dead_v, v[0], v[1]);
            b.bin(right, Op::Sub, dead_v, v[2], v[3]);
            if (next_u32(2) == 0) b.store(left, v[0], v[1]);

            b.jmp(left, join);
            b.jmp(right, join);
            cur = join;
        } else if (kind == 1) {
            /* Constant-folded SCCP guard (one arm is provably dead!) */
            uint32_t t_arm = tc.fn.add_block();
            uint32_t f_arm = tc.fn.add_block();
            uint32_t join = tc.fn.add_block();
            int32_t cond = b.var(), cmp_k = b.var();
            b.iconst(cur, cmp_k, 100);
            b.bin(cur, Op::CmpLt, cond, c_const, cmp_k); /* always true! */
            b.br(cur, cond, t_arm, f_arm);

            int32_t idx = static_cast<int32_t>(next_u32(4));
            b.bin(t_arm, Op::Add, v[idx], v[idx], c_const);
            b.jmp(t_arm, join);

            /* Dead arm that would clobber state & memory if SCCP failed! */
            b.iconst(f_arm, v[idx], -777777);
            b.store(f_arm, c_const, v[idx]);
            b.jmp(f_arm, join);
            cur = join;
        } else {
            /* Counted loop with parallel rotation + memory load/store */
            uint32_t hdr = tc.fn.add_block();
            uint32_t body = tc.fn.add_block();
            uint32_t exit_l = tc.fn.add_block();
            int32_t cnt = b.var(), cond = b.var(), tmp = b.var(), ld = b.var();

            b.copy(cur, cnt, p0);
            b.jmp(cur, hdr);

            int32_t zero = b.var();
            b.iconst(hdr, zero, 0);
            b.bin(hdr, Op::CmpLt, cond, zero, cnt);
            b.br(hdr, cond, body, exit_l);

            /* Rotate v[0] <-> v[1] (triggers cycle break!) + update v[2] from memory */
            b.copy(body, tmp, v[0]);
            b.copy(body, v[0], v[1]);
            b.bin(body, Op::Add, v[1], tmp, one);
            b.load(body, ld, v[0]);
            b.bin(body, Op::Xor, v[2], v[2], ld);
            b.store(body, cnt, v[2]);
            b.bin(body, Op::Sub, cnt, cnt, one);
            b.jmp(body, hdr);

            cur = exit_l;
        }
    }

    int32_t acc = b.var();
    b.copy(cur, acc, v[0]);
    for (int k = 1; k < 6; k++) {
        b.bin(cur, (k & 1) ? Op::Xor : Op::Add, acc, acc, v[k]);
    }
    b.ret(cur, acc);
    tc.fn.rebuild_cfg_edges();
    return tc;
}

} // namespace

Vec<TestCase> build_ssa_corpus() {
    Vec<TestCase> cases;
    cases.push(make_cascading_sccp(0));
    cases.push(make_swap_cycle_loop(1));
    cases.push(make_nested_mem_loop(2));
    cases.push(make_diamond_mesh(3));
    cases.push(make_state_machine(4));

    for (uint32_t i = 0; i < 7; i++) {
        uint64_t seed = 0x55A0C17000002026ULL ^ (static_cast<uint64_t>(i + 1) * 0x9E3779B97F4A7C15ULL);
        cases.push(make_procedural_cfg(5 + i, seed, 5 + (i % 4)));
    }
    return cases;
}

} // namespace ssa
