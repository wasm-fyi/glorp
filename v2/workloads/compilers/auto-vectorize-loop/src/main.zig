const ir = @import("ir.zig");
const dep = @import("dependence.zig");
const vec = @import("vectorizer.zig");

var mem_scalar: vec.MemoryState = undefined;
var mem_vec: vec.MemoryState = undefined;

inline fn fnv1a64(h_in: u64, val: u64) u64 {
    var h = h_in;
    var s: u6 = 0;
    while (true) {
        h ^= (val >> s) & 0xFF;
        h *%= 1099511628211;
        if (s == 56) break;
        s += 8;
    }
    return h;
}

fn makeEmptyLoop(lo: i32, hi: i32) ir.LoopIR {
    return .{
        .lo = lo,
        .hi = hi,
        .refs = undefined,
        .num_refs = 0,
        .ops = undefined,
        .num_ops = 0,
        .has_reduction = false,
    };
}

/// Build a corpus of 12 realistic loop kernels testing GCD, Banerjee, distance vectors, and simd128 lowering.
fn buildCorpus() [12]ir.LoopIR {
    var loops: [12]ir.LoopIR = undefined;

    // 0: Unit-stride SAXPY + saturating float-to-int quantization (vectorizable width 4, epilogue = 3 iters)
    {
        var l = makeEmptyLoop(0, 195);
        l.refs[0] = .{ .array_id = 0, .kind = .read, .elem_ty = .f32_ty, .stride = 1, .offset = 0 };
        l.refs[1] = .{ .array_id = 1, .kind = .read, .elem_ty = .f32_ty, .stride = 1, .offset = 0 };
        l.refs[2] = .{ .array_id = 2, .kind = .write, .elem_ty = .i32_ty, .stride = 1, .offset = 0 };
        l.num_refs = 3;
        l.ops[0] = .{ .op = .load_a, .dst = 0, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[1] = .{ .op = .load_b, .dst = 1, .src0 = 1, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[2] = .{ .op = .const_f, .dst = 2, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 2.75 };
        l.ops[3] = .{ .op = .fma_f, .dst = 3, .src0 = 0, .src1 = 2, .src2 = 1, .imm_i = 0, .imm_f = 0 };
        l.ops[4] = .{ .op = .clamp_f, .dst = 4, .src0 = 3, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[5] = .{ .op = .fptosi_sat, .dst = 5, .src0 = 4, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[6] = .{ .op = .store, .dst = 0, .src0 = 2, .src1 = 5, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.num_ops = 7;
        loops[0] = l;
    }

    // 1: Carried RAW distance=1 on same array A[i] = A[i-1] * 2 + 1 -> MUST NOT vectorize (width=1)
    {
        var l = makeEmptyLoop(1, 200);
        l.refs[0] = .{ .array_id = 0, .kind = .read, .elem_ty = .i32_ty, .stride = 1, .offset = -1 };
        l.refs[1] = .{ .array_id = 0, .kind = .write, .elem_ty = .i32_ty, .stride = 1, .offset = 0 };
        l.num_refs = 2;
        l.ops[0] = .{ .op = .load_a, .dst = 0, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[1] = .{ .op = .const_i, .dst = 1, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 3, .imm_f = 0 };
        l.ops[2] = .{ .op = .mul_i, .dst = 2, .src0 = 0, .src1 = 1, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[3] = .{ .op = .const_i, .dst = 3, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 7, .imm_f = 0 };
        l.ops[4] = .{ .op = .add_i, .dst = 4, .src0 = 2, .src1 = 3, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[5] = .{ .op = .store, .dst = 0, .src0 = 1, .src1 = 4, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.num_ops = 6;
        loops[1] = l;
    }

    // 2: Safe carried distance=6 on same array A[i+6] = A[i] + B[i] -> distance 6 >= 4 -> vectorizable width 4!
    {
        var l = makeEmptyLoop(0, 180);
        l.refs[0] = .{ .array_id = 0, .kind = .read, .elem_ty = .i32_ty, .stride = 1, .offset = 0 };
        l.refs[1] = .{ .array_id = 1, .kind = .read, .elem_ty = .i32_ty, .stride = 1, .offset = 0 };
        l.refs[2] = .{ .array_id = 0, .kind = .write, .elem_ty = .i32_ty, .stride = 1, .offset = 6 };
        l.num_refs = 3;
        l.ops[0] = .{ .op = .load_a, .dst = 0, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[1] = .{ .op = .load_b, .dst = 1, .src0 = 1, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[2] = .{ .op = .add_i, .dst = 2, .src0 = 0, .src1 = 1, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[3] = .{ .op = .store, .dst = 0, .src0 = 2, .src1 = 2, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.num_ops = 4;
        loops[2] = l;
    }

    // 3: GCD-disproved interleaved stride: A[2*i + 1] = A[2*i] + 5 (non-unit stride -> scalar, GCD=2 does not divide 1)
    {
        var l = makeEmptyLoop(0, 100);
        l.refs[0] = .{ .array_id = 0, .kind = .read, .elem_ty = .i32_ty, .stride = 2, .offset = 0 };
        l.refs[1] = .{ .array_id = 0, .kind = .write, .elem_ty = .i32_ty, .stride = 2, .offset = 1 };
        l.num_refs = 2;
        l.ops[0] = .{ .op = .load_a, .dst = 0, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[1] = .{ .op = .const_i, .dst = 1, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 5, .imm_f = 0 };
        l.ops[2] = .{ .op = .add_i, .dst = 2, .src0 = 0, .src1 = 1, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[3] = .{ .op = .store, .dst = 0, .src0 = 1, .src1 = 2, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.num_ops = 4;
        loops[3] = l;
    }

    // 4: Banerjee-disproved shifted window: A[i + 100] = A[i] * 0.5 (bounds [0, 80) -> distance 100 > 79)
    {
        var l = makeEmptyLoop(0, 80);
        l.refs[0] = .{ .array_id = 0, .kind = .read, .elem_ty = .f32_ty, .stride = 1, .offset = 0 };
        l.refs[1] = .{ .array_id = 0, .kind = .write, .elem_ty = .f32_ty, .stride = 1, .offset = 100 };
        l.num_refs = 2;
        l.ops[0] = .{ .op = .load_a, .dst = 0, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[1] = .{ .op = .const_f, .dst = 1, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0.5 };
        l.ops[2] = .{ .op = .mul_f, .dst = 2, .src0 = 0, .src1 = 1, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.ops[3] = .{ .op = .store, .dst = 0, .src0 = 1, .src1 = 2, .src2 = 0, .imm_i = 0, .imm_f = 0 };
        l.num_ops = 4;
        loops[4] = l;
    }

    // Remaining 7 kernels cover WAR forward-safe unit stride, mixed i32->f32->i32, carried dist=2 (unsafe), etc.
    var k: usize = 5;
    while (k < 12) : (k += 1) {
        const is_war = (k % 3 == 0);
        const is_dist2 = (k == 7);
        var l = makeEmptyLoop(2, @as(i32, @intCast(150 + k * 7)));
        if (is_war) {
            // A[i] = A[i+1] + B[i] (WAR: read i+1 before write i -> safe for forward vectorization!)
            l.refs[0] = .{ .array_id = 0, .kind = .read, .elem_ty = .f32_ty, .stride = 1, .offset = 1 };
            l.refs[1] = .{ .array_id = 1, .kind = .read, .elem_ty = .f32_ty, .stride = 1, .offset = 0 };
            l.refs[2] = .{ .array_id = 0, .kind = .write, .elem_ty = .f32_ty, .stride = 1, .offset = 0 };
            l.num_refs = 3;
            l.ops[0] = .{ .op = .load_a, .dst = 0, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
            l.ops[1] = .{ .op = .load_b, .dst = 1, .src0 = 1, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
            l.ops[2] = .{ .op = .sub_f, .dst = 2, .src0 = 0, .src1 = 1, .src2 = 0, .imm_i = 0, .imm_f = 0 };
            l.ops[3] = .{ .op = .store, .dst = 0, .src0 = 2, .src1 = 2, .src2 = 0, .imm_i = 0, .imm_f = 0 };
            l.num_ops = 4;
        } else if (is_dist2) {
            // A[i] = A[i-2] + B[i] -> carried RAW dist 2 -> unsafe for width 4
            l.refs[0] = .{ .array_id = 0, .kind = .read, .elem_ty = .i32_ty, .stride = 1, .offset = -2 };
            l.refs[1] = .{ .array_id = 1, .kind = .read, .elem_ty = .i32_ty, .stride = 1, .offset = 0 };
            l.refs[2] = .{ .array_id = 0, .kind = .write, .elem_ty = .i32_ty, .stride = 1, .offset = 0 };
            l.num_refs = 3;
            l.ops[0] = .{ .op = .load_a, .dst = 0, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
            l.ops[1] = .{ .op = .load_b, .dst = 1, .src0 = 1, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
            l.ops[2] = .{ .op = .add_i, .dst = 2, .src0 = 0, .src1 = 1, .src2 = 0, .imm_i = 0, .imm_f = 0 };
            l.ops[3] = .{ .op = .store, .dst = 0, .src0 = 2, .src1 = 2, .src2 = 0, .imm_i = 0, .imm_f = 0 };
            l.num_ops = 4;
        } else {
            // Disjoint int->float->scale->saturating int pipeline
            const dst_arr: u8 = @intCast(3 + (k % 3));
            l.refs[0] = .{ .array_id = 0, .kind = .read, .elem_ty = .i32_ty, .stride = 1, .offset = 0 };
            l.refs[1] = .{ .array_id = 1, .kind = .read, .elem_ty = .f32_ty, .stride = 1, .offset = 0 };
            l.refs[2] = .{ .array_id = dst_arr, .kind = .write, .elem_ty = .i32_ty, .stride = 1, .offset = 0 };
            l.num_refs = 3;
            l.ops[0] = .{ .op = .load_a, .dst = 0, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
            l.ops[1] = .{ .op = .sitofp, .dst = 1, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
            l.ops[2] = .{ .op = .load_b, .dst = 2, .src0 = 1, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
            l.ops[3] = .{ .op = .const_f, .dst = 3, .src0 = 0, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = @as(f32, @floatFromInt(k)) * 0.25 };
            l.ops[4] = .{ .op = .fma_f, .dst = 4, .src0 = 1, .src1 = 3, .src2 = 2, .imm_i = 0, .imm_f = 0 };
            l.ops[5] = .{ .op = .fptosi_sat, .dst = 5, .src0 = 4, .src1 = 0, .src2 = 0, .imm_i = 0, .imm_f = 0 };
            l.ops[6] = .{ .op = .store, .dst = 0, .src0 = 2, .src1 = 5, .src2 = 0, .imm_i = 0, .imm_f = 0 };
            l.num_ops = 7;
        }
        loops[k] = l;
    }

    return loops;
}

fn verifyMemoryMatch() bool {
    var a: usize = 0;
    while (a < ir.MAX_ARRAYS) : (a += 1) {
        var i: usize = 0;
        while (i < ir.ARR_LEN) : (i += 1) {
            if (mem_scalar.i_arrays[a][i] != mem_vec.i_arrays[a][i]) return false;
            const d = mem_scalar.f_arrays[a][i] - mem_vec.f_arrays[a][i];
            if (d > 1e-4 or d < -1e-4) return false;
        }
    }
    return true;
}

export fn benchmark() u64 {
    const loops = buildCorpus();

    // Known-answer verification on key dependence tests
    const d_gcd = dep.testAffineDependence(loops[3].refs[0], loops[3].refs[1], 0, 1, loops[3].lo, loops[3].hi);
    if (d_gcd.has_dep or !d_gcd.disproved_gcd) return 0xDEAD0001;

    const d_ban = dep.testAffineDependence(loops[4].refs[0], loops[4].refs[1], 0, 1, loops[4].lo, loops[4].hi);
    if (d_ban.has_dep or !d_ban.disproved_banerjee) return 0xDEAD0002;

    var h: u64 = 14695981039346656037;

    var pass: u32 = 0;
    while (pass < 4) : (pass += 1) {
        vec.initMemory(&mem_scalar, 0x12345678 + pass * 97);
        vec.initMemory(&mem_vec, 0x12345678 + pass * 97);

        var idx: usize = 0;
        while (idx < loops.len) : (idx += 1) {
            const plan = vec.buildVectorPlan(&loops[idx]);

            // Check expected vectorization decisions on KAT cases
            if (idx == 0 and plan.vector_width != 4) return 0xDEAD0010;
            if (idx == 1 and plan.vector_width != 1) return 0xDEAD0011;
            if (idx == 2 and plan.vector_width != 4) return 0xDEAD0012;
            if (idx == 4 and plan.vector_width != 4) return 0xDEAD0013;
            if (idx == 7 and plan.vector_width != 1) return 0xDEAD0014;

            vec.execScalar(&loops[idx], &mem_scalar);
            vec.execVectorized(&loops[idx], &plan, &mem_vec);

            if (!verifyMemoryMatch()) return 0xDEAD0020 + @as(u64, idx);

            h = fnv1a64(h, plan.vector_width);
            h = fnv1a64(h, @as(u32, @bitCast(plan.vec_end)));
            h = fnv1a64(h, @as(u32, @bitCast(plan.min_positive_dist)));
            h = fnv1a64(h, @intFromBool(plan.disproved_by_gcd));
            h = fnv1a64(h, @intFromBool(plan.disproved_by_banerjee));
            h = fnv1a64(h, plan.num_vec_ops);
        }

        // Hash final output arrays
        var a: usize = 0;
        while (a < ir.MAX_ARRAYS) : (a += 1) {
            var i: usize = 0;
            while (i < ir.ARR_LEN) : (i += 1) {
                h = fnv1a64(h, @as(u32, @bitCast(mem_vec.i_arrays[a][i])));
                const qf: i32 = @intFromFloat(mem_vec.f_arrays[a][i] * 256.0);
                h = fnv1a64(h, @as(u32, @bitCast(qf)));
            }
        }
    }

    return h;
}
