const ir = @import("ir.zig");

fn splitmix(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

pub fn buildTestCfg(func: *ir.Function, stages: usize, seed: u64) void {
    func.reset();
    var rng = seed;

    const entry = func.addBlock();
    var live: [32]i32 = undefined;
    var live_cnt: usize = 0;

    // Initial constants (with deliberate duplicates for cross-block constant GVN)
    const c_zero = func.insts[func.emit(entry, .const_i, -1, -1, 0, true)].dst;
    const c_one = func.insts[func.emit(entry, .const_i, -1, -1, 1, true)].dst;
    const c_a = func.insts[func.emit(entry, .const_i, -1, -1, @intCast((splitmix(&rng) & 0x3f) + 3), true)].dst;
    const c_b = func.insts[func.emit(entry, .const_i, -1, -1, @intCast((splitmix(&rng) & 0x3f) + 5), true)].dst;
    live[0] = c_a;
    live[1] = c_b;
    live_cnt = 2;

    // Shared subexpressions in entry block
    const sum_ab = func.insts[func.emit(entry, .add, c_a, c_b, 0, true)].dst;
    const prod_ab = func.insts[func.emit(entry, .mul, c_a, c_b, 0, true)].dst;
    live[live_cnt] = sum_ab;
    live_cnt += 1;
    live[live_cnt] = prod_ab;
    live_cnt += 1;

    var cur = entry;
    for (0..stages) |st| {
        const mode = splitmix(&rng) % 3;
        if (mode == 0) {
            // Diamond with redundant expressions across entry/then/else and phi merges
            const b_then = func.addBlock();
            const b_else = func.addBlock();
            const b_join = func.addBlock();

            const cmp = func.insts[func.emit(cur, .cmp_eq, live[0], live[1], 0, true)].dst;
            _ = func.emit(cur, .br_cond, cmp, -1, 0, false);
            func.addEdge(cur, b_then);
            func.addEdge(cur, b_else);

            // In then: recompute b + a (commutative match with sum_ab in entry!) + identity x + 0
            const dup_sum = func.insts[func.emit(b_then, .add, c_b, c_a, 0, true)].dst;
            const c0_dup = func.insts[func.emit(b_then, .const_i, -1, -1, 0, true)].dst;
            const id_add = func.insts[func.emit(b_then, .add, dup_sum, c0_dup, 0, true)].dst;
            const t_val = func.insts[func.emit(b_then, .xor_op, id_add, live[live_cnt - 1], 0, true)].dst;
            _ = func.emit(b_then, .jmp, -1, -1, 0, false);
            func.addEdge(b_then, b_join);

            // In else: recompute b * a + x ^ x + y * 1
            const dup_mul = func.insts[func.emit(b_else, .mul, c_b, c_a, 0, true)].dst;
            const self_xor = func.insts[func.emit(b_else, .xor_op, dup_mul, dup_mul, 0, true)].dst;
            const c1_dup = func.insts[func.emit(b_else, .const_i, -1, -1, 1, true)].dst;
            const id_mul = func.insts[func.emit(b_else, .mul, dup_sum_or(dup_mul, sum_ab), c1_dup, 0, true)].dst;
            const e_val = func.insts[func.emit(b_else, .add, id_mul, self_xor, 0, true)].dst;
            _ = func.emit(b_else, .jmp, -1, -1, 0, false);
            func.addEdge(b_else, b_join);

            // Uniform phi (both incoming values equal sum_ab + c_zero if selected, plus real phi)
            const p_uni = func.emitPhi(b_join);
            func.addPhiArg(p_uni, dup_sum, b_then);
            func.addPhiArg(p_uni, sum_ab, b_else);

            const p_real = func.emitPhi(b_join);
            func.addPhiArg(p_real, t_val, b_then);
            func.addPhiArg(p_real, e_val, b_else);

            const real_dst = func.insts[p_real].dst;
            const uni_dst = func.insts[p_uni].dst;
            const comb = func.insts[func.emit(b_join, .add, real_dst, uni_dst, 0, true)].dst;
            _ = func.emit(b_join, .store, comb, c_one, @intCast(st), false);
            if (live_cnt < 32) {
                live[live_cnt] = comb;
                live_cnt += 1;
            }
            cur = b_join;
        } else if (mode == 1) {
            // Natural loop with invariant expressions inside body congruent to preheader
            const hdr = func.addBlock();
            const body = func.addBlock();
            const after = func.addBlock();

            _ = func.emit(cur, .jmp, -1, -1, 0, false);
            func.addEdge(cur, hdr);

            const p_acc = func.emitPhi(hdr);
            const acc = func.insts[p_acc].dst;
            func.addPhiArg(p_acc, live[live_cnt - 1], cur);

            const cmp = func.insts[func.emit(hdr, .cmp_eq, acc, c_zero, 0, true)].dst;
            _ = func.emit(hdr, .br_cond, cmp, -1, 0, false);
            func.addEdge(hdr, body);
            func.addEdge(hdr, after);

            const inv1 = func.insts[func.emit(body, .add, c_a, c_b, 0, true)].dst;
            const inv2 = func.insts[func.emit(body, .sub, inv1, inv1, 0, true)].dst;
            const next_acc = func.insts[func.emit(body, .xor_op, acc, inv2, 0, true)].dst;
            const step = func.insts[func.emit(body, .add, next_acc, prod_ab, 0, true)].dst;
            func.addPhiArg(p_acc, step, body);
            _ = func.emit(body, .jmp, -1, -1, 0, false);
            func.addEdge(body, hdr);

            _ = func.emit(after, .store, acc, c_a, @intCast(st), false);
            cur = after;
        } else {
            // Straight-line constant folding + redundant algebraic chains
            const k1 = func.insts[func.emit(cur, .const_i, -1, -1, @intCast((st * 7 + 3) & 63), true)].dst;
            const k2 = func.insts[func.emit(cur, .const_i, -1, -1, @intCast((st * 11 + 5) & 63), true)].dst;
            const fold1 = func.insts[func.emit(cur, .add, k1, k2, 0, true)].dst;
            const fold2 = func.insts[func.emit(cur, .mul, fold1, c_one, 0, true)].dst;
            const dup_f1 = func.insts[func.emit(cur, .add, k2, k1, 0, true)].dst;
            const comb = func.insts[func.emit(cur, .and_op, fold2, dup_f1, 0, true)].dst;
            _ = func.emit(cur, .store, comb, c_b, @intCast(st), false);
            if (live_cnt < 32) {
                live[live_cnt] = comb;
                live_cnt += 1;
            }
        }
    }

    _ = func.emit(cur, .ret, live[live_cnt - 1], -1, 0, false);
}

fn dup_sum_or(a: i32, b: i32) i32 {
    _ = a;
    return b;
}
